defmodule CozyCheckout.Correspondence.Conversations do
  @moduledoc "One bounded aggregate query per conversation page; bodies stay on demand."
  import Ecto.Query
  alias CozyCheckout.Repo
  alias CozyCheckout.Correspondence.{Assignment, Message}

  def scope(nil), do: "unassigned"
  def scope(:all), do: "all"
  def scope(id), do: id

  def list(
        booking_id,
        page \\ 1,
        search \\ "",
        unread \\ false,
        work_filter \\ "all",
        show_done \\ true
      ) do
    result =
      Repo.query!(
        """
        WITH visible AS (
          SELECT m.*, a.booking_id FROM correspondence_messages m
          LEFT JOIN correspondence_assignments a ON a.message_id = m.id
          WHERE NOT COALESCE(a.irrelevant, false) AND m.conversation_id IS NOT NULL
        ), duplicates AS (
          SELECT normalized_message_id FROM correspondence_messages
          WHERE normalized_message_id IS NOT NULL GROUP BY normalized_message_id HAVING count(*) > 1
        ), summaries AS (
          SELECT m.conversation_id, count(*) AS total,
            count(*) FILTER (WHERE m.booking_id IS NULL) AS unassigned,
            count(*) FILTER (WHERE m.unread AND m.direction = 'incoming') AS unread,
            max(m.sent_at) AS last_at,
            (array_agg(m.subject ORDER BY m.sent_at DESC, m.id DESC))[1] AS subject,
            (array_agg(left(coalesce(m.display_text, m.text_body, ''), 2000) ORDER BY m.sent_at DESC, m.id DESC))[1] AS preview,
            coalesce(array_agg(DISTINCT m.booking_id::text) FILTER (WHERE m.booking_id IS NOT NULL), '{}') AS booking_ids,
            bool_or(d.normalized_message_id IS NOT NULL) AS ambiguous,
        count(*) FILTER (WHERE NOT m.thread_headers_loaded) AS pending_headers,
        count(*) FILTER (WHERE m.thread_headers_error IS NOT NULL) AS header_errors
          FROM visible m LEFT JOIN duplicates d USING (normalized_message_id)
          GROUP BY m.conversation_id
          HAVING bool_or(
            ($1 = 'all' OR ($1 = 'unassigned' AND m.booking_id IS NULL) OR m.booking_id::text = $1)
            AND (NOT $3 OR (m.unread AND m.direction = 'incoming'))
            AND ($2 = '%%' OR m.subject ILIKE $2 OR m.sender::text ILIKE $2 OR m.recipients::text ILIKE $2
              OR to_char(timezone('Europe/Prague', m.sent_at AT TIME ZONE 'UTC'), 'YYYY-MM-DD') ILIKE $2)
          )
        ), page AS (
          SELECT s.*, c.work_state, c.remind_at, c.work_changed_at, c.work_source
          FROM summaries s JOIN correspondence_conversations c ON c.id = s.conversation_id
          WHERE ($6 OR c.work_state != 'done') AND ($5 = 'all'
            OR ($5 IN ('needs_reply', 'waiting_guest', 'done') AND c.work_state = $5 AND (c.remind_at IS NULL OR c.remind_at <= timezone('UTC', now())))
            OR ($5 = 'snoozed' AND c.remind_at > timezone('UTC', now()))
            OR ($5 = 'due' AND c.remind_at <= timezone('UTC', now())))
          ORDER BY last_at DESC, conversation_id DESC LIMIT 21 OFFSET $4
        ), participants AS (
          SELECT m.conversation_id, (array_agg(DISTINCT person->>'address'))[1:30] AS addresses,
            (array_agg(DISTINCT person))[1:30] AS people
          FROM visible m JOIN page p USING (conversation_id)
          CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN m.direction = 'incoming' THEN jsonb_build_array(m.sender) ELSE to_jsonb(m.recipients) END) person
          GROUP BY m.conversation_id
        ), linked_bookings AS (
          SELECT DISTINCT m.conversation_id, b.id, g.name, b.check_in_date, b.check_out_date
          FROM visible m JOIN page p USING (conversation_id)
          JOIN bookings b ON b.id = m.booking_id
          JOIN guests g ON g.id = b.guest_id
        ), booking_summaries AS (
          SELECT conversation_id,
            jsonb_agg(jsonb_build_object(
              'id', id::text, 'name', name,
              'check_in_date', check_in_date, 'check_out_date', check_out_date
            ) ORDER BY check_in_date, id) AS bookings
          FROM linked_bookings GROUP BY conversation_id
        )
        SELECT p.conversation_id::text, p.total, p.unread,
          timezone('Europe/Prague', p.last_at AT TIME ZONE 'UTC'), p.subject, p.preview,
          p.booking_ids, p.ambiguous, coalesce(participants.addresses, '{}'), p.pending_headers, p.header_errors, p.work_state, p.remind_at, p.work_changed_at, p.work_source,
          timezone('Europe/Prague', p.remind_at AT TIME ZONE 'UTC'),
          timezone('Europe/Prague', p.work_changed_at AT TIME ZONE 'UTC'),
          coalesce(booking_summaries.bookings, '[]'::jsonb), p.unassigned, coalesce(participants.people, '{}'),
          EXISTS (SELECT 1 FROM correspondence_drafts draft
            JOIN visible dm ON dm.id = draft.message_id
            WHERE dm.conversation_id = p.conversation_id
              AND ($1 = 'all' OR ($1 = 'unassigned' AND dm.booking_id IS NULL) OR dm.booking_id::text = $1)
              AND NOT EXISTS (SELECT 1 FROM correspondence_outbox o WHERE o.draft_id = draft.id))
        FROM page p LEFT JOIN participants USING (conversation_id)
        LEFT JOIN booking_summaries USING (conversation_id)
        ORDER BY p.last_at DESC, p.conversation_id DESC
        """,
        [
          scope(booking_id),
          "%#{String.trim(search)}%",
          unread,
          (max(page, 1) - 1) * 20,
          work_filter,
          show_done
        ]
      )

    entries =
      Enum.map(result.rows, fn [
                                 id,
                                 total,
                                 unread,
                                 last_at,
                                 subject,
                                 preview,
                                 booking_ids,
                                 ambiguous,
                                 participants,
                                 pending_headers,
                                 header_errors,
                                 state,
                                 reminder,
                                 changed_at,
                                 source,
                                 reminder_local,
                                 changed_local,
                                 bookings,
                                 unassigned,
                                 people,
                                 has_draft
                               ] ->
        %{
          id: id,
          total: total,
          unassigned: unassigned,
          has_draft: has_draft,
          unread: unread,
          last_at: last_at,
          subject: subject,
          preview: CozyCheckout.Correspondence.Preview.snippet(preview, 180),
          booking_ids: booking_ids,
          bookings: bookings,
          ambiguous: ambiguous,
          participants: participants,
          people: people,
          pending_headers: pending_headers,
          header_errors: header_errors,
          work_state: state,
          remind_at: utc(reminder),
          work_changed_at: utc(changed_at),
          remind_local: reminder_local,
          changed_local: changed_local,
          work_source: source
        }
      end)

    %{entries: Enum.take(entries, 20), has_more: length(entries) > 20}
  end

  defp utc(nil), do: nil
  defp utc(value), do: DateTime.from_naive!(value, "Etc/UTC")

  def first_unread_page(conversation, booking_id) do
    %{rows: [[page]]} =
      Repo.query!(
        """
        SELECT coalesce(((min(position) FILTER (WHERE unread AND direction = 'incoming') - 1) / 20)::integer + 1, 1)
        FROM (
          SELECT m.unread, m.direction, row_number() OVER (ORDER BY m.sent_at, m.id) AS position
          FROM correspondence_messages m LEFT JOIN correspondence_assignments a ON a.message_id = m.id
          WHERE m.conversation_id::text = $1 AND NOT coalesce(a.irrelevant, false)
            AND ($2 = 'all' OR ($2 = 'unassigned' AND a.booking_id IS NULL) OR a.booking_id::text = $2)
        ) ordered
        """,
        [conversation, scope(booking_id)]
      )

    page
  end

  def mark_read(conversation, booking_id) do
    Repo.transact(fn ->
      CozyCheckout.Correspondence.Threading.lock!()

      query =
        from m in Message,
          left_join: a in Assignment,
          on: a.message_id == m.id,
          where:
            m.conversation_id == ^conversation and m.direction == "incoming" and
              (is_nil(a.id) or not a.irrelevant),
          select: m.id

      query =
        case booking_id do
          :all -> query
          nil -> where(query, [m, a], is_nil(a.booking_id))
          id -> where(query, [m, a], a.booking_id == ^id)
        end

      Repo.update_all(from(m in Message, where: m.id in subquery(query)),
        set: [unread: false, updated_at: DateTime.utc_now()]
      )

      {:ok, :read}
    end)
  end
end
