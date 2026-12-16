defmodule CozyCheckout.Correspondence.Drafts do
  @moduledoc "Shared, durable reply drafts. Never sends mail or changes correspondence state."
  import Ecto.Query
  alias CozyCheckout.Repo
  alias CozyCheckout.Correspondence.{Assignment, Draft, Message, Threading}

  @doc false
  def source_query(id, _scope) when id in [nil, "new"], do: from(m in Message, where: false)

  def source_query(message_id, scope) do
    query =
      from m in Message,
        left_join: a in Assignment,
        on: a.message_id == m.id,
        where: m.id == ^message_id and (is_nil(a.id) or not a.irrelevant),
        select:
          struct(m, [
            :id,
            :direction,
            :sender,
            :recipients,
            :reply_to,
            :to_recipients,
            :cc_recipients,
            :subject,
            :normalized_message_id,
            :reference_ids
          ])

    case scope do
      :all -> query
      nil -> where(query, [m, a], is_nil(a.booking_id))
      id -> where(query, [m, a], a.booking_id == ^id)
    end
  end

  def latest(conversation_id, scope) do
    visible_query = visible_for_scope(scope)

    Repo.one(
      from m in visible_query,
        left_join: d in Draft,
        on: d.message_id == m.id,
        left_join: o in CozyCheckout.Correspondence.Outgoing,
        on: o.draft_id == d.id,
        where: m.conversation_id == ^conversation_id,
        order_by: [
          desc: fragment("? IS NOT NULL AND ? IS NULL", d.id, o.id),
          desc: m.sent_at,
          desc: m.id
        ],
        limit: 1,
        select: m.id
    )
  end

  @doc "The selected reply source, including its body, checked against the current scope."
  def preview(id, _scope) when id in [nil, "new"], do: nil

  def preview(id, scope) do
    source_query(id, scope)
    |> exclude(:select)
    |> select([m], %{
      id: m.id,
      sender: m.sender,
      recipients: m.recipients,
      subject: m.subject,
      local_time: fragment("timezone('Europe/Prague', ? AT TIME ZONE 'UTC')", m.sent_at),
      text: coalesce(m.display_text, m.text_body),
      html: m.html_body,
      has_attachments: m.has_attachments
    })
    |> Repo.one()
  end

  defp visible_for_scope(scope) do
    query =
      from m in Message,
        left_join: a in Assignment,
        on: a.message_id == m.id,
        where: is_nil(a.id) or not a.irrelevant

    case scope do
      :all -> query
      nil -> where(query, [m, a], is_nil(a.booking_id))
      id -> where(query, [m, a], a.booking_id == ^id)
    end
  end

  def compose_scope(scope) when scope in [nil, :all], do: nil
  def compose_scope(scope), do: scope

  def compose_available?(scope) when scope in [nil, :all], do: true

  def compose_available?(scope) do
    Repo.exists?(
      from b in CozyCheckout.Bookings.Booking,
        join: g in assoc(b, :guest),
        where: b.id == ^scope and is_nil(b.deleted_at) and is_nil(g.deleted_at)
    )
  end

  def accessible?(%Draft{message_id: nil, booking_id: booking_id}, scope),
    do: booking_id == compose_scope(scope) and compose_available?(scope)

  def accessible?(%Draft{message_id: id}, scope), do: Repo.exists?(source_query(id, scope))

  def open("new", scope) do
    Repo.transact(fn ->
      Threading.lock!()
      booking_id = compose_scope(scope)

      if compose_available?(scope) do
        query = from d in Draft, where: is_nil(d.message_id)

        query =
          if booking_id,
            do: where(query, [d], d.booking_id == ^booking_id),
            else: where(query, [d], is_nil(d.booking_id))

        case Repo.one(query) do
          nil ->
            recipient =
              if booking_id,
                do:
                  Repo.one(
                    from b in CozyCheckout.Bookings.Booking,
                      join: g in assoc(b, :guest),
                      where: b.id == ^booking_id,
                      select: g.email
                  )

            %Draft{booking_id: booking_id, to: recipient || ""}
            |> struct(CozyCheckout.Correspondence.Settings.snapshot())
            |> Repo.insert()

          draft ->
            {:ok, draft}
        end
      else
        {:error, :unavailable}
      end
    end)
  end

  def open(message_id, scope) do
    Repo.transact(fn ->
      Threading.lock!()

      case Repo.one(source_query(message_id, scope)) do
        nil ->
          {:error, :unavailable}

        message ->
          draft = Repo.get_by(Draft, message_id: message.id)

          if draft do
            {:ok, draft}
          else
            %Draft{
              message_id: message.id,
              to: recipients(message, false).to,
              subject: reply_subject(message.subject)
            }
            |> struct(CozyCheckout.Correspondence.Settings.snapshot())
            |> Repo.insert()
          end
      end
    end)
  end

  def save(%Draft{} = draft, scope, attrs) do
    Repo.transact(fn ->
      Threading.lock!()

      cond do
        not accessible?(draft, scope) ->
          {:error, :unavailable}

        CozyCheckout.Correspondence.Outbox.frozen?(draft.id) ->
          {:error, :frozen}

        true ->
          draft
          |> Draft.changeset(attrs)
          |> Ecto.Changeset.optimistic_lock(:lock_version)
          |> Repo.update(
            stale_error_field: :base,
            stale_error_message: "Koncept byl změněn v jiném okně. Znovu jej otevřete."
          )
      end
    end)
  end

  def discard(%Draft{} = draft, scope) do
    Repo.transact(fn ->
      Threading.lock!()

      cond do
        not accessible?(draft, scope) ->
          {:error, :unavailable}

        CozyCheckout.Correspondence.Outbox.pending?(draft.id) ->
          {:error, :pending_reply}

        true ->
          attachment_objects = CozyCheckout.Correspondence.Attachments.list_draft(draft.id)

          case draft
               |> Ecto.Changeset.change()
               |> Ecto.Changeset.optimistic_lock(:lock_version)
               |> Repo.delete(stale_error_field: :base) do
            {:ok, deleted} ->
              CozyCheckout.Correspondence.Attachments.retire_objects!(
                Enum.map(attachment_objects, & &1.imap_object_id)
              )

              attachment_ids = Enum.map(attachment_objects, & &1.id)

              Repo.delete_all(
                from a in CozyCheckout.Correspondence.Attachment, where: a.id in ^attachment_ids
              )

              {:ok, deleted}

            error ->
              error
          end
      end
    end)
  end

  def reply_recipients(message_id, scope, all?) do
    case Repo.one(source_query(message_id, scope)) do
      nil -> {:error, :unavailable}
      message -> {:ok, recipients(message, all?)}
    end
  end

  defp recipients(message, all?) do
    own =
      [
        Application.get_env(:cozy_checkout, :email_from_address),
        Application.get_env(:cozy_checkout, :mailbox_sync, [])[:username],
        Application.get_env(:cozy_checkout, :mailbox_smtp, [])[:from],
        Application.get_env(:cozy_checkout, :mailbox_smtp, [])[:username]
      ]
      |> Enum.filter(&is_binary/1)
      |> Enum.map(&String.downcase/1)

    own =
      if message.direction == "outgoing",
        do: [String.downcase(message.sender["address"]) | own],
        else: own

    primary =
      if message.direction == "incoming",
        do:
          valid_addresses(message.reply_to || [])
          |> then(fn addresses -> if addresses == [], do: [message.sender], else: addresses end),
        else: message.to_recipients || message.recipients

    to = clean(primary, own)

    cc =
      if all?,
        do: clean((message.to_recipients || []) ++ (message.cc_recipients || []), own ++ to),
        else: []

    %{
      to: Enum.join(to, ", "),
      cc: Enum.join(cc, ", "),
      headers_available: not is_nil(message.to_recipients) and not is_nil(message.reply_to)
    }
  end

  defp valid_addresses(addresses),
    do:
      Enum.filter(addresses, fn value ->
        is_map(value) and is_binary(value["address"]) and
          Regex.match?(~r/\A[^\s<>@,;]+@[^\s<>@,;]+\.[^\s<>@,;]+\z/u, value["address"])
      end)

  defp clean(addresses, excluded) do
    addresses
    |> valid_addresses()
    |> Enum.map(&String.downcase(&1["address"]))
    |> Enum.reject(&(&1 in excluded))
    |> Enum.uniq()
  end

  defp reply_subject(subject) do
    subject = String.replace(subject || "", ~r/[\r\n\x00]/, " ")

    if Regex.match?(~r/^re:/i, subject),
      do: String.slice(subject, 0, 512),
      else: String.slice("Re: " <> subject, 0, 512)
  end

  def templates do
    [
      {"arrival", "Potvrzení příjezdu",
       "Dobrý den,\n\npotvrzujeme příjezd dne {{check_in_date}}.\n\nČas příjezdu: {{arrival_time}}."},
      {"counts", "Počty hostů",
       "Dobrý den,\n\nprosíme o upřesnění počtu dětí a dospělých pro váš pobyt od {{check_in_date}}."},
      {"meals", "Stravování",
       "Dobrý den,\n\nprosíme o upřesnění požadovaného stravování a dietních omezení pro váš pobyt od {{check_in_date}}."},
      {"contact", "Doplnění kontaktu",
       "Dobrý den,\n\nprosíme o jméno a telefon kontaktní osoby, která bude doprovázet vaši skupinu."}
    ]
  end

  def template(id, message_id, scope) do
    with true <- Repo.exists?(source_query(message_id, scope)),
         {_, _, body} <- Enum.find(templates(), &(elem(&1, 0) == id)) do
      # The source message's explicit assignment is the only booking authority.
      booking =
        Repo.one(
          from a in Assignment,
            join: b in CozyCheckout.Bookings.Booking,
            on: b.id == a.booking_id,
            where: a.message_id == ^message_id and is_nil(b.deleted_at),
            select: b.check_in_date
        )

      body =
        if booking,
          do: String.replace(body, "{{check_in_date}}", Calendar.strftime(booking, "%d.%m. %Y")),
          else: body

      {:ok, body}
    else
      _ -> {:error, :unavailable}
    end
  end
end
