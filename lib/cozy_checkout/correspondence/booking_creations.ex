defmodule CozyCheckout.Correspondence.BookingCreations do
  @moduledoc "Explicit booking creation and selected mail assignment in one idempotent transaction."
  import Ecto.Query
  alias CozyCheckout.{Bookings, Guests, Repo}
  alias CozyCheckout.Bookings.Booking
  alias CozyCheckout.Correspondence.{Assignment, BookingCreation, Message, Threading}
  @salt "mail-booking-creation-v1"
  @page_size 20
  @max_selected 200

  def token(kind, id, scope) when kind in ["message", "conversation"] do
    Phoenix.Token.sign(CozyCheckoutWeb.Endpoint, @salt, %{
      request_id: Ecto.UUID.generate(),
      kind: kind,
      id: id,
      scope: scope
    })
  end

  def open(token) do
    with {:ok, origin} <-
           Phoenix.Token.verify(CozyCheckoutWeb.Endpoint, @salt, token, max_age: 30 * 24 * 3600),
         %{kind: kind, id: id, request_id: request_id} <- origin,
         true <- kind in ["message", "conversation"],
         {:ok, _} <- Ecto.UUID.cast(id),
         {:ok, _} <- Ecto.UUID.cast(request_id) do
      {:ok, origin}
    else
      _ -> {:error, :unavailable}
    end
  end

  def completed(origin) do
    Repo.one(
      from c in BookingCreation,
        join: b in Booking,
        on: b.id == c.booking_id,
        where: c.id == ^origin.request_id,
        select: b
    )
  end

  def page(origin, page \\ 1) do
    page = max(page, 1)

    entries =
      Repo.all(
        from [m, a] in sources(origin),
          order_by: [desc: m.sent_at, desc: m.id],
          limit: ^(@page_size + 1),
          offset: ^((page - 1) * @page_size),
          select: %{
            id: m.id,
            subject: m.subject,
            sent_at: m.sent_at,
            direction: m.direction,
            local_time: fragment("timezone('Europe/Prague', ? AT TIME ZONE 'UTC')", m.sent_at),
            sender: m.sender,
            recipients: m.recipients,
            text: fragment("left(?, 4000)", m.text_body),
            booking_id: a.booking_id,
            irrelevant: a.irrelevant
          }
      )

    %{entries: Enum.take(entries, @page_size), has_more: length(entries) > @page_size, page: page}
  end

  def source(id) do
    with {:ok, id} <- Ecto.UUID.cast(id) do
      Repo.one(
        from m in Message,
          where: m.id == ^id,
          select: %{
            message: m,
            local_time: fragment("timezone('Europe/Prague', ? AT TIME ZONE 'UTC')", m.sent_at)
          }
      )
    else
      _ -> nil
    end
  end

  def default_selection(origin) do
    Repo.all(
      from [m, a] in sources(origin),
        where: is_nil(a.booking_id) and (is_nil(a.id) or not a.irrelevant),
        order_by: [desc: m.sent_at, desc: m.id],
        limit: 8,
        select: m.id
    )
  end

  def contact(entries) do
    row = Enum.find(entries, &(&1.direction == "incoming")) || List.first(entries)

    cond do
      is_nil(row) -> %{}
      row.direction == "incoming" -> row.sender
      true -> List.first(row.recipients) || %{}
    end
  end

  @doc "Loads an explicit selection in one query, rejecting unavailable or assigned sources."
  def selected_sources(origin, ids) do
    with {:ok, ids} <- selected_ids(ids) do
      rows =
        Repo.all(
          from [m, a] in sources(origin),
            where: m.id in ^ids and is_nil(a.booking_id) and (is_nil(a.id) or not a.irrelevant),
            order_by: [asc: m.sent_at, asc: m.id],
            select: %{
              id: m.id,
              direction: m.direction,
              sent_at: m.sent_at,
              updated_at: m.updated_at,
              sender: m.sender,
              recipients: m.recipients,
              subject: fragment("left(?, 200)", m.subject),
              text: fragment("left(?, 4000)", m.text_body)
            }
        )

      if length(rows) == length(ids),
        do: {:ok, rows},
        else: {:error, :source_conflict}
    end
  end

  def contact_guests(person) do
    email = person["address"] |> to_string() |> String.trim() |> String.downcase()

    if email == "" do
      []
    else
      Repo.all(
        from g in Guests.Guest,
          left_join: c in CozyCheckout.Correspondence.Contact,
          on: c.guest_id == g.id,
          where:
            is_nil(g.deleted_at) and
              (fragment("lower(btrim(?))", g.email) == ^email or c.email == ^email),
          distinct: true,
          order_by: g.name,
          limit: 10,
          select: struct(g, [:id, :name, :email, :phone])
      )
    end
  end

  def provenance(booking_id) do
    Repo.all(
      from c in BookingCreation,
        join: m in Message,
        on: m.id in c.message_ids,
        where: c.booking_id == ^booking_id,
        order_by: [asc: m.sent_at, asc: m.id],
        limit: 200,
        select: %{id: m.id, subject: m.subject}
    )
  end

  def possible_bookings(nil), do: []

  def possible_bookings(guest_id) do
    case Ecto.UUID.cast(guest_id) do
      {:ok, id} -> bookings_for_guest(id)
      :error -> []
    end
  end

  defp bookings_for_guest(guest_id) do
    Repo.all(
      from b in Booking,
        where: b.guest_id == ^guest_id and is_nil(b.deleted_at),
        order_by: [desc: b.check_in_date, desc: b.id],
        limit: 10,
        select: map(b, [:id, :check_in_date, :check_out_date, :status])
    )
  end

  def create(origin, attrs, room_ids, selected_ids, new_guest \\ nil) do
    Repo.transact(fn ->
      Threading.lock!()

      case completed(origin) do
        %Booking{} = booking -> {:ok, booking}
        nil -> create_locked(origin, attrs, room_ids, selected_ids, new_guest)
      end
    end)
  end

  defp create_locked(origin, attrs, room_ids, ids, new_guest) do
    with {:ok, ids} <- selected_ids(ids),
         # Lock the logical messages before reading assignments, just like manual assignment.
         locked <-
           Repo.all(
             from m in Message,
               where: m.id in ^ids,
               order_by: m.id,
               lock: "FOR UPDATE",
               select: m.id
           ),
         true <- length(locked) == length(ids),
         rows <-
           Repo.all(
             from [m, a] in sources(origin),
               where: m.id in ^ids,
               select: %{id: m.id, booking_id: a.booking_id, irrelevant: a.irrelevant}
           ),
         true <- length(rows) == length(ids),
         true <- Enum.all?(rows, &(is_nil(&1.booking_id) and &1.irrelevant != true)),
         {:ok, guest} <- guest(attrs["guest_id"], new_guest),
         {:ok, booking} <-
           Bookings.save_booking_with_rooms(
             %Booking{},
             Map.put(attrs, "guest_id", guest.id),
             room_ids
           ) do
      now = DateTime.utc_now()

      assignments =
        Enum.map(ids, fn id ->
          %{
            id: Ecto.UUID.generate(),
            message_id: id,
            booking_id: booking.id,
            irrelevant: false,
            source: "manual",
            reason: "Výslovně vybráno při založení rezervace z pošty",
            inserted_at: now,
            updated_at: now
          }
        end)

      Repo.insert_all(Assignment, assignments,
        on_conflict: {:replace, [:booking_id, :irrelevant, :source, :reason, :updated_at]},
        conflict_target: [:message_id]
      )

      Repo.insert!(%BookingCreation{
        id: origin.request_id,
        booking_id: booking.id,
        origin_kind: origin.kind,
        origin_id: origin.id,
        message_ids: ids
      })

      {:ok, booking}
    else
      false -> {:error, :source_conflict}
      {:error, reason} -> {:error, reason}
    end
  end

  defp selected_ids(ids) when is_list(ids) and length(ids) > 0 and length(ids) <= @max_selected do
    cast = Enum.map(ids, &Ecto.UUID.cast/1)

    if Enum.all?(cast, &match?({:ok, _}, &1)),
      do: {:ok, cast |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort()},
      else: {:error, :invalid_selection}
  end

  defp selected_ids(_), do: {:error, :invalid_selection}

  defp guest(id, nil) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %Guests.Guest{} = guest <-
           Repo.one(
             from g in Guests.Guest,
               where: g.id == ^id and is_nil(g.deleted_at),
               lock: "FOR SHARE"
           ) do
      {:ok, guest}
    else
      _ -> {:error, :guest_required}
    end
  end

  defp guest(_id, attrs) when is_map(attrs) do
    email = attrs["email"] |> to_string() |> String.trim() |> String.downcase()

    exists =
      email != "" and
        Repo.exists?(
          from g in Guests.Guest,
            left_join: c in CozyCheckout.Correspondence.Contact,
            on: c.guest_id == g.id,
            where:
              is_nil(g.deleted_at) and
                (fragment("lower(btrim(?))", g.email) == ^email or c.email == ^email)
        )

    if exists,
      do: {:error, :guest_exists},
      else: Guests.create_guest(Map.put(attrs, "email", email))
  end

  defp sources(origin) do
    query = from m in Message, left_join: a in Assignment, on: a.message_id == m.id

    query =
      if origin.kind == "message",
        do: where(query, [m], m.id == ^origin.id),
        else: where(query, [m], m.conversation_id == ^origin.id)

    case origin.scope do
      :all -> query
      nil -> where(query, [m, a], is_nil(a.booking_id))
      id -> where(query, [m, a], a.booking_id == ^id)
    end
  end
end
