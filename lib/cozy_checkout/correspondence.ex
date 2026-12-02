defmodule CozyCheckout.Correspondence do
  @moduledoc "Local correspondence and explicit manual booking decisions. No mailbox access."
  import Ecto.Query
  alias CozyCheckout.Repo
  alias CozyCheckout.Bookings.Booking
  alias CozyCheckout.Correspondence.{Assignment, Message}

  @page_size 20

  def create_message(attrs), do: %Message{} |> Message.changeset(attrs) |> Repo.insert()

  # Only metadata is projected. There are no per-row association queries or body loads.
  def list_messages(booking_id, page \\ 1, search \\ "") do
    pattern = "%#{String.trim(search)}%"

    query =
      from m in Message,
        left_join: a in Assignment,
        on: a.message_id == m.id,
        order_by: [desc: m.sent_at, desc: m.id],
        limit: ^(@page_size + 1),
        offset: ^((max(page, 1) - 1) * @page_size),
        select: %{
          id: m.id,
          manual_decision: not is_nil(a.id),
          direction: m.direction,
          sent_at: m.sent_at,
          sender: m.sender,
          recipients: m.recipients,
          subject: m.subject,
          has_attachments: m.has_attachments,
          encoding_repaired: m.encoding_repaired,
          local_time: fragment("timezone('Europe/Prague', ? AT TIME ZONE 'UTC')", m.sent_at)
        }

    query =
      if booking_id,
        do: where(query, [m, a], a.booking_id == ^booking_id),
        else: where(query, [m, a], is_nil(a.booking_id) and (is_nil(a.id) or not a.irrelevant))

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

    rows = Repo.all(query)
    %{entries: Enum.take(rows, @page_size), has_more: length(rows) > @page_size}
  end

  def get_body!(message_id, booking_id) do
    query =
      from m in Message,
        left_join: a in Assignment,
        on: a.message_id == m.id,
        where: m.id == ^message_id,
        select: m.text_body

    query =
      if booking_id,
        do: where(query, [m, a], a.booking_id == ^booking_id),
        else: where(query, [m, a], is_nil(a.booking_id) and (is_nil(a.id) or not a.irrelevant))

    Repo.one!(query)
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
