defmodule CozyCheckout.Correspondence.Drafts do
  @moduledoc "Shared, durable reply drafts. Never sends mail or changes correspondence state."
  import Ecto.Query
  alias CozyCheckout.Repo
  alias CozyCheckout.Correspondence.{Assignment, Draft, Message, Threading}

  @doc false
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
        where: m.conversation_id == ^conversation_id,
        order_by: [desc: m.sent_at, desc: m.id],
        limit: 1,
        select: m.id
    )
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
            |> Repo.insert()
          end
      end
    end)
  end

  def save(%Draft{} = draft, scope, attrs) do
    Repo.transact(fn ->
      Threading.lock!()

      cond do
        not Repo.exists?(source_query(draft.message_id, scope)) ->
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
        not Repo.exists?(source_query(draft.message_id, scope)) ->
          {:error, :unavailable}

        CozyCheckout.Correspondence.Outbox.pending?(draft.id) ->
          {:error, :pending_reply}

        true ->
          draft
          |> Ecto.Changeset.change()
          |> Ecto.Changeset.optimistic_lock(:lock_version)
          |> Repo.delete(stale_error_field: :base)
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
