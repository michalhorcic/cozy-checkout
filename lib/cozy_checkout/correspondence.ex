defmodule CozyCheckout.Correspondence do
  @moduledoc "Local correspondence and explicit manual booking decisions. No mailbox access."
  import Ecto.Query
  alias CozyCheckout.Repo
  alias CozyCheckout.Bookings.Booking
  alias CozyCheckout.Correspondence.{Assignment, Message}

  @page_size 20

  def create_message(attrs) do
    Repo.transact(fn ->
      CozyCheckout.Correspondence.Threading.lock!()

      case %Message{} |> Message.changeset(attrs) |> Repo.insert() do
        {:ok, message} ->
          {:ok,
           CozyCheckout.Correspondence.Threading.attach!(message.id, Map.from_struct(message))}

        error ->
          error
      end
    end)
  end

  # Only metadata and a bounded plain-text preview are projected, with no per-row queries.
  def list_messages(
        booking_id,
        page \\ 1,
        search \\ "",
        unread_only \\ false,
        conversation_id \\ nil
      ) do
    pattern = "%#{String.trim(search)}%"

    query =
      from m in Message,
        as: :message,
        left_join: a in Assignment,
        on: a.message_id == m.id,
        order_by: [desc: m.sent_at, desc: m.id],
        limit: ^(@page_size + 1),
        offset: ^((max(page, 1) - 1) * @page_size),
        select: %{
          id: m.id,
          conversation_id: m.conversation_id,
          unread: m.unread,
          booking_id: a.booking_id,
          manual_decision: not is_nil(a.id),
          direction: m.direction,
          sent_at: m.sent_at,
          sender: m.sender,
          recipients: m.recipients,
          subject: m.subject,
          preview:
            fragment(
              "left(coalesce(?, ''), 2000)",
              coalesce(m.display_text, m.text_body)
            ),
          has_draft:
            exists(
              from d in CozyCheckout.Correspondence.Draft,
                as: :draft,
                where:
                  d.message_id == parent_as(:message).id and
                    not exists(
                      from o in CozyCheckout.Correspondence.Outgoing,
                        where: o.draft_id == parent_as(:draft).id
                    )
            ),
          has_attachments: m.has_attachments,
          encoding_repaired: m.encoding_repaired,
          local_time: fragment("timezone('Europe/Prague', ? AT TIME ZONE 'UTC')", m.sent_at)
        }

    query =
      scoped_message(query, booking_id)

    query =
      if String.trim(search) == "",
        do: query,
        else:
          where(
            query,
            [m],
            ilike(m.subject, ^pattern) or
              ilike(fragment("?::text", m.sender), ^pattern) or
              ilike(fragment("?::text", m.recipients), ^pattern) or
              ilike(
                fragment(
                  "to_char(timezone('Europe/Prague', ? AT TIME ZONE 'UTC'), 'YYYY-MM-DD')",
                  m.sent_at
                ),
                ^pattern
              )
          )

    query =
      if unread_only, do: where(query, [m], m.unread and m.direction == "incoming"), else: query

    query =
      if conversation_id do
        query
        |> where([m], m.conversation_id == ^conversation_id)
        |> exclude(:order_by)
        |> order_by([m], asc: m.sent_at, asc: m.id)
      else
        query
      end

    rows = Repo.all(query)

    entries =
      rows
      |> Enum.take(@page_size)
      |> Enum.map(fn row ->
        %{row | preview: CozyCheckout.Correspondence.Preview.snippet(row.preview)}
      end)

    %{entries: entries, has_more: length(rows) > @page_size}
  end

  defp scoped_message(query, scope) do
    case scope do
      :all -> where(query, [m, a], is_nil(a.id) or not a.irrelevant)
      nil -> where(query, [m, a], is_nil(a.booking_id) and (is_nil(a.id) or not a.irrelevant))
      id -> where(query, [m, a], a.booking_id == ^id)
    end
  end

  defp message_scope(message_id, scope) do
    from(m in Message,
      left_join: a in Assignment,
      on: a.message_id == m.id,
      where: m.id == ^message_id
    )
    |> scoped_message(scope)
  end

  def get_content!(message_id, scope) do
    message_scope(message_id, scope)
    |> select([m], %{text: coalesce(m.display_text, m.text_body), html: m.html_body})
    |> Repo.one!()
  end

  def get_body!(message_id, scope) do
    message_scope(message_id, scope) |> select([m], m.text_body) |> Repo.one!()
  end

  def unread_counts(booking_ids) do
    Repo.all(
      from m in Message,
        join: a in Assignment,
        on: a.message_id == m.id,
        where:
          a.booking_id in ^booking_ids and not a.irrelevant and m.unread and
            m.direction == "incoming",
        group_by: a.booking_id,
        select: {a.booking_id, count(m.id)}
    )
    |> Map.new()
  end

  def mail_counts do
    %{rows: [row]} =
      Repo.query!("""
      WITH visible AS (
        SELECT m.conversation_id, m.unread, m.direction, a.booking_id
        FROM correspondence_messages m LEFT JOIN correspondence_assignments a ON a.message_id = m.id
        WHERE NOT coalesce(a.irrelevant, false)
      ), work AS (
        SELECT c.* FROM correspondence_conversations c
        WHERE EXISTS (SELECT 1 FROM visible v WHERE v.conversation_id = c.id)
      )
      SELECT
        (SELECT count(*) FROM visible WHERE unread AND direction = 'incoming'),
        (SELECT count(*) FROM visible WHERE booking_id IS NULL),
        count(*) FILTER (WHERE work_state = 'needs_reply' AND (remind_at IS NULL OR remind_at <= timezone('UTC', now()))),
        count(*) FILTER (WHERE work_state = 'waiting_guest' AND (remind_at IS NULL OR remind_at <= timezone('UTC', now()))),
        count(*) FILTER (WHERE remind_at > timezone('UTC', now())),
        count(*) FILTER (WHERE remind_at <= timezone('UTC', now()))
      FROM work
      """)

    Enum.zip([:unread, :unassigned, :needs_reply, :waiting_guest, :snoozed, :due], row)
    |> Map.new()
  end

  def set_unread(message_id, scope, unread) when is_boolean(unread) do
    # Recheck the scope under the same row lock used by manual assignment.
    Repo.transact(fn ->
      message =
        Repo.one!(
          from m in Message,
            where: m.id == ^message_id,
            select: struct(m, [:id, :direction, :unread]),
            lock: "FOR UPDATE"
        )

      message_scope(message_id, scope) |> select([m], m.id) |> Repo.one!()

      message
      |> Ecto.Changeset.change(unread: unread and message.direction == "incoming")
      |> Repo.update()
    end)
  end

  defp eligible_bookings do
    from b in Booking,
      join: g in assoc(b, :guest),
      where: is_nil(b.deleted_at) and is_nil(g.deleted_at) and b.status in ["upcoming", "active"]
  end

  def search_bookings(search) do
    pattern = "%#{String.trim(search)}%"

    eligible_bookings()
    |> where(
      [b, g],
      ilike(g.name, ^pattern) or
        ilike(g.email, ^pattern) or
        ilike(fragment("?::text", b.check_in_date), ^pattern) or
        ilike(fragment("?::text", b.check_out_date), ^pattern)
    )
    |> order_by([b], asc: b.check_in_date, asc: b.id)
    |> limit(30)
    |> select([b, g], %{
      id: b.id,
      name: g.name,
      check_in_date: b.check_in_date,
      check_out_date: b.check_out_date
    })
    |> Repo.all()
  end

  @doc "Explicitly assigns all unassigned, relevant messages in a visible conversation in one write."
  def assign_conversation(conversation_id, scope, booking_id, mode \\ :manual)
      when mode in [:manual, :suggestion] and is_binary(booking_id) do
    Repo.transact(fn ->
      CozyCheckout.Correspondence.Threading.lock!()

      Repo.all(
        from m in Message,
          where: m.conversation_id == ^conversation_id,
          order_by: m.id,
          select: m.id,
          lock: "FOR UPDATE"
      )

      visible =
        from(m in Message,
          left_join: a in Assignment,
          on: a.message_id == m.id,
          where: m.conversation_id == ^conversation_id
        )
        |> scoped_message(scope)

      statuses =
        if mode == :suggestion,
          do: ["upcoming", "active", "completed"],
          else: ["upcoming", "active"]

      booking =
        Repo.one(
          from b in Booking,
            join: g in assoc(b, :guest),
            where:
              b.id == ^booking_id and is_nil(b.deleted_at) and is_nil(g.deleted_at) and
                b.status in ^statuses,
            lock: "FOR SHARE",
            select: b.id
        )

      cond do
        not Repo.exists?(visible) ->
          {:error, :unavailable_conversation}

        is_nil(booking) ->
          {:error, :unavailable_booking}

        mode == :suggestion and
            not Enum.any?(
              CozyCheckout.Correspondence.Suggestions.conversation(conversation_id),
              &(&1.id == booking_id)
            ) ->
          {:error, :stale_suggestion}

        true ->
          now = DateTime.utc_now()

          reason =
            if mode == :suggestion,
              do: "Potvrzený návrh přiřazení vlákna",
              else: "Ruční přiřazení nepřiřazených zpráv vlákna"

          rows =
            from m in Message,
              left_join: a in Assignment,
              on: a.message_id == m.id,
              where:
                m.conversation_id == ^conversation_id and is_nil(a.booking_id) and
                  (is_nil(a.id) or not a.irrelevant),
              select: %{
                id: fragment("gen_random_uuid()"),
                message_id: m.id,
                booking_id: type(^booking_id, :binary_id),
                source: ^"manual",
                reason: ^reason,
                irrelevant: false,
                inserted_at: type(^now, :utc_datetime_usec),
                updated_at: type(^now, :utc_datetime_usec)
              }

          {count, _} =
            Repo.insert_all(Assignment, rows,
              conflict_target: [:message_id],
              on_conflict: {:replace, [:booking_id, :source, :reason, :irrelevant, :updated_at]}
            )

          {:ok, count}
      end
    end)
  end

  @doc "Persistently hides an unassigned message from reservation correspondence without deleting it."
  def mark_irrelevant(message_id) do
    Repo.transact(fn ->
      Repo.one!(from m in Message, where: m.id == ^message_id, select: m.id, lock: "FOR UPDATE")
      assignment = Repo.get_by(Assignment, message_id: message_id) || %Assignment{}

      if assignment.booking_id do
        {:error, :already_assigned}
      else
        assignment
        |> Assignment.changeset(%{
          message_id: message_id,
          booking_id: nil,
          source: "manual",
          reason: "Ručně označeno jako irelevantní pro rezervace",
          irrelevant: true
        })
        |> Repo.insert_or_update()
      end
    end)
  end

  @doc "Serializes manual corrections; a detached row preserves manual precedence for future import."
  def assign_message(message_id, booking_id, reason \\ "Ruční oprava v administraci") do
    Repo.transact(fn ->
      Repo.one!(from m in Message, where: m.id == ^message_id, select: m.id, lock: "FOR UPDATE")

      booking =
        if booking_id,
          do:
            Repo.one(from b in eligible_bookings(), where: b.id == ^booking_id, lock: "FOR SHARE")

      if booking_id && is_nil(booking) do
        {:error, :unavailable_booking}
      else
        assignment = Repo.get_by(Assignment, message_id: message_id) || %Assignment{}

        assignment
        |> Assignment.changeset(%{
          message_id: message_id,
          booking_id: booking_id,
          source: "manual",
          irrelevant: false,
          reason: reason
        })
        |> Repo.insert_or_update()
      end
    end)
  end
end
