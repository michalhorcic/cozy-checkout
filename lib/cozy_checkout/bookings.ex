defmodule CozyCheckout.Bookings do
  @moduledoc """
  The Bookings context.
  """

  import Ecto.Query, warn: false
  alias CozyCheckout.Repo

  alias CozyCheckout.Bookings.Booking
  alias CozyCheckout.Bookings.BookingGuest
  alias CozyCheckout.Bookings.BookingRoom
  alias CozyCheckout.Bookings.BookingInvoice
  alias CozyCheckout.Bookings.BookingInvoiceItem
  alias CozyCheckout.Sales.InvoiceCounter
  alias CozyCheckout.Rooms
  alias CozyCheckout.Billing.BookingSummary

  @cottage_capacity 45

  @doc """
  Returns the list of bookings.
  """
  def list_bookings do
    Booking
    |> where([b], is_nil(b.deleted_at))
    |> preload(:guest)
    |> order_by([b], asc: b.check_in_date)
    |> Repo.all()
  end

  @doc """
  Lists bookings for the admin email composer, defaulting to future arrivals.
  """
  def list_bookings_for_email(period \\ :upcoming, search \\ "") do
    today = Date.utc_today()
    search_pattern = "%#{String.trim(search)}%"
    period_filter = email_period_filter(period, today)
    search_filter = email_search_filter(search_pattern, search)

    Booking
    |> join(:inner, [b], g in assoc(b, :guest))
    |> where([b, g], is_nil(b.deleted_at) and is_nil(g.deleted_at))
    |> where([b], b.status != "cancelled")
    |> where(^period_filter)
    |> where(^search_filter)
    |> preload([_b, g], guest: g)
    |> order_by([b, g], asc: b.check_in_date, asc: g.name)
    |> Repo.all()
  end

  defp email_period_filter(:upcoming, today), do: dynamic([b], b.check_in_date >= ^today)

  defp email_period_filter(:past, today) do
    dynamic(
      [b],
      b.status == "completed" or
        (not is_nil(b.check_out_date) and b.check_out_date < ^today)
    )
  end

  defp email_period_filter(:all, _today), do: dynamic(true)

  defp email_search_filter(_search_pattern, ""), do: dynamic(true)

  defp email_search_filter(search_pattern, search) do
    if String.trim(search) == "" do
      dynamic(true)
    else
      dynamic([_b, g], ilike(g.name, ^search_pattern) or ilike(g.email, ^search_pattern))
    end
  end

  @doc """
  Returns booking data needed by the private iCalendar feed.
  """
  def list_bookings_for_calendar do
    Booking
    |> where([b], is_nil(b.deleted_at))
    |> join(:inner, [b], g in assoc(b, :guest))
    |> order_by([b], asc: b.check_in_date)
    |> select([b, g], %{
      id: b.id,
      guest_name: g.name,
      check_in_date: b.check_in_date,
      check_out_date: b.check_out_date,
      status: b.status,
      person_count: b.adults + b.infants + b.children + b.unclassified_guests,
      updated_at: b.updated_at
    })
    |> Repo.all()
  end

  @doc """
  Serializes booking data as an RFC 5545 compatible iCalendar document.
  """
  def to_ical(bookings) do
    timestamp = Calendar.strftime(DateTime.utc_now(), "%Y%m%dT%H%M%SZ")

    events = Enum.map_join(bookings, "", &booking_to_ical(&1, timestamp))

    "BEGIN:VCALENDAR\r\n" <>
      "VERSION:2.0\r\n" <>
      "PRODID:-//Moruska s.r.o.//Cozy Checkout//CS\r\n" <>
      "CALSCALE:GREGORIAN\r\n" <>
      "METHOD:PUBLISH\r\n" <>
      "X-WR-CALNAME:Jindrichuv dum - rezervace\r\n" <>
      events <> "END:VCALENDAR\r\n"
  end

  defp booking_to_ical(booking, timestamp) do
    check_out_date = booking.check_out_date || Date.add(booking.check_in_date, 1)
    status = calendar_status(booking.status)

    "BEGIN:VEVENT\r\n" <>
      "UID:booking-#{booking.id}@cozy-checkout\r\n" <>
      "DTSTAMP:#{timestamp}\r\n" <>
      "LAST-MODIFIED:#{Calendar.strftime(booking.updated_at, "%Y%m%dT%H%M%SZ")}\r\n" <>
      "DTSTART;VALUE=DATE:#{Calendar.strftime(booking.check_in_date, "%Y%m%d")}\r\n" <>
      "DTEND;VALUE=DATE:#{Calendar.strftime(check_out_date, "%Y%m%d")}\r\n" <>
      "SUMMARY:#{escape_ical("Jindrichuv dum: #{booking.guest_name} (#{status_label(booking.status)})")}\r\n" <>
      "DESCRIPTION:#{escape_ical("Stav: #{status_label(booking.status)}\\nPocet hostu: #{booking.person_count}")}\r\n" <>
      "STATUS:#{status}\r\n" <>
      "END:VEVENT\r\n"
  end

  defp calendar_status("cancelled"), do: "CANCELLED"
  defp calendar_status(_status), do: "CONFIRMED"

  defp status_label("upcoming"), do: "Nadchazejici"
  defp status_label("active"), do: "Aktivni"
  defp status_label("completed"), do: "Dokoncena"
  defp status_label("cancelled"), do: "Zrusena"
  defp status_label(_status), do: "Neznamy"

  defp escape_ical(value) do
    value
    |> to_string()
    |> String.replace("\\", "\\\\")
    |> String.replace(";", "\\;")
    |> String.replace(",", "\\,")
    |> String.replace("\n", "\\n")
  end

  @doc """
  Returns paginated, filtered, and sorted bookings with Flop.
  Supports custom filters for invoice state and guest name/email.
  """
  def list_bookings_with_flop(params \\ %{}) do
    base_query = booking_list_query()

    query = apply_custom_filters(base_query, params)
    Flop.validate_and_run(query, params, for: Booking)
  end

  defp booking_list_query do
    Booking
    |> where([b], is_nil(b.deleted_at))
    |> join(:left, [b], g in assoc(b, :guest), as: :guest)
    |> join(:inner, [b], s in subquery(BookingSummary.query()),
      on: s.booking_id == b.id,
      as: :billing
    )
    |> preload([guest: g], guest: g)
  end

  @doc "Counts issued advance coverage across non-personal filtered stays, before pagination."
  def advance_coverage(params) do
    advances =
      from(d in CozyCheckout.Billing.Document,
        join: a in CozyCheckout.Billing.Account,
        on: a.id == d.billing_account_id,
        where: d.kind == "advance" and is_nil(a.deleted_at),
        distinct: true,
        select: %{booking_id: d.booking_id}
      )

    flop = Flop.validate!(params, for: Booking)

    counts =
      booking_list_query()
      |> where([billing: s], s.state != "personal")
      |> apply_custom_filters(params)
      |> Flop.filter(flop, for: Booking)
      |> exclude(:preload)
      |> join(:left, [b], a in subquery(advances), on: a.booking_id == b.id, as: :advance)
      |> select([b, advance: a], %{total: count(b.id), issued: count(a.booking_id)})
      |> Repo.one!()

    percent =
      if counts.total == 0,
        do: nil,
        else: Decimal.div(Decimal.mult(Decimal.new(counts.issued), 100), counts.total)

    Map.put(counts, :percent, percent)
  end

  # Apply custom filters that aren't supported by Flop directly
  defp apply_custom_filters(query, params) do
    query
    |> apply_current_and_future_filter(params)
    |> apply_invoice_state_filter(params)
    |> apply_guest_search_filter(params)
  end

  # Filter to show only current and future bookings (check_out_date >= today or null)
  defp apply_current_and_future_filter(query, %{"show_current_and_future" => "true"}) do
    today = Date.utc_today()

    where(
      query,
      [b],
      is_nil(b.check_out_date) or b.check_out_date >= ^today
    )
  end

  defp apply_current_and_future_filter(query, _params), do: query

  # The same derived state drives both the displayed summary and filtering before pagination.
  defp apply_invoice_state_filter(query, params) do
    BookingSummary.apply_filter(query, params["invoice_state"])
  end

  # Filter by guest name or email (partial match, case-insensitive)
  defp apply_guest_search_filter(query, %{"guest_search" => search})
       when is_binary(search) and search != "" do
    search_pattern = "%#{search}%"

    where(
      query,
      [b, guest: g],
      ilike(g.name, ^search_pattern) or ilike(g.email, ^search_pattern)
    )
  end

  defp apply_guest_search_filter(query, _params), do: query

  @doc """
  Returns the list of active bookings (currently checked in).
  """
  def list_active_bookings do
    today = Date.utc_today()

    Booking
    |> where([b], is_nil(b.deleted_at))
    |> where([b], b.status == "active")
    |> where([b], b.check_in_date <= ^today)
    |> where([b], is_nil(b.check_out_date) or b.check_out_date >= ^today)
    |> preload(:guest)
    |> order_by([b], [b.check_in_date, b.room_number])
    |> Repo.all()
  end

  @doc """
  Returns the list of bookings for a specific guest.
  """
  def list_bookings_for_guest(guest_id) do
    Booking
    |> where([b], is_nil(b.deleted_at))
    |> where([b], b.guest_id == ^guest_id)
    |> order_by([b], asc: b.check_in_date)
    |> Repo.all()
  end

  @doc """
  Gets a single booking.
  """
  def get_booking!(id) do
    Booking
    |> where([b], is_nil(b.deleted_at))
    |> preload([:guest, :orders])
    |> Repo.get!(id)
  end

  @doc """
  Creates a booking.
  Automatically creates a booking_guest record for the primary guest.
  """
  def create_booking(attrs \\ %{}) do
    Repo.transaction(fn ->
      CozyCheckout.RoomOccupancy.lock!()

      case %Booking{}
           |> Booking.changeset(attrs)
           |> CozyCheckout.RoomOccupancy.validate()
           |> Ecto.Changeset.put_change(
             :allocation_completed_at,
             DateTime.utc_now() |> DateTime.truncate(:second)
           )
           |> Repo.insert() do
        {:ok, booking} ->
          # Create primary booking_guest record
          %BookingGuest{}
          |> BookingGuest.changeset(%{
            booking_id: booking.id,
            guest_id: booking.guest_id,
            is_primary: true
          })
          |> Repo.insert!()

          Repo.insert!(%CozyCheckout.Billing.Account{
            booking_id: booking.id,
            default: true,
            name: Repo.get!(CozyCheckout.Guests.Guest, booking.guest_id).name,
            adults: booking.adults,
            infants: booking.infants,
            children: booking.children
          })

          booking

        {:error, changeset} ->
          Repo.rollback(changeset)
      end
    end)
  end

  @doc """
  Updates a booking.
  """
  def update_booking(%Booking{} = booking, attrs) do
    Repo.transaction(fn ->
      CozyCheckout.RoomOccupancy.lock!()
      fresh = Repo.get!(Booking, booking.id)

      case fresh
           |> Booking.changeset(attrs)
           |> CozyCheckout.RoomOccupancy.validate()
           |> Repo.update() do
        {:ok, saved} -> saved
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @doc """
  Deletes a booking (soft delete).
  """
  def delete_booking(%Booking{} = booking) do
    booking
    |> Ecto.Changeset.change(deleted_at: DateTime.utc_now() |> DateTime.truncate(:second))
    |> Repo.update()
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking booking changes.
  """
  def change_booking(%Booking{} = booking, attrs \\ %{}) do
    Booking.changeset(booking, attrs)
  end

  @doc """
  Updates booking status based on check-in/check-out dates.
  Should be called periodically or when dates change.
  """
  def update_booking_status(%Booking{} = booking) do
    today = Date.utc_today()

    new_status =
      cond do
        booking.status == "cancelled" ->
          "cancelled"

        Date.compare(booking.check_in_date, today) == :gt ->
          "upcoming"

        booking.check_out_date && Date.compare(booking.check_out_date, today) == :lt ->
          "completed"

        true ->
          "active"
      end

    if new_status != booking.status do
      update_booking(booking, %{status: new_status})
    else
      {:ok, booking}
    end
  end

  @doc """
  Returns bookings for a specific month.
  Useful for calendar views.
  """
  def list_bookings_for_month(year, month) do
    start_date = Date.new!(year, month, 1)
    end_date = Date.end_of_month(start_date)

    Booking
    |> where([b], is_nil(b.deleted_at))
    |> where(
      [b],
      (b.check_in_date >= ^start_date and b.check_in_date <= ^end_date) or
        (b.check_out_date >= ^start_date and b.check_out_date <= ^end_date) or
        (b.check_in_date < ^start_date and
           (is_nil(b.check_out_date) or b.check_out_date > ^end_date))
    )
    |> preload(:guest)
    |> order_by([b], [b.check_in_date, b.guest_id])
    |> Repo.all()
  end

  @doc """
  Returns bookings for a specific date range.
  """
  def list_bookings_for_date_range(start_date, end_date) do
    Booking
    |> where([b], is_nil(b.deleted_at))
    |> where(
      [b],
      (b.check_in_date >= ^start_date and b.check_in_date <= ^end_date) or
        (b.check_out_date >= ^start_date and b.check_out_date <= ^end_date) or
        (b.check_in_date < ^start_date and
           (is_nil(b.check_out_date) or b.check_out_date > ^end_date))
    )
    |> preload(:guest)
    |> order_by([b], [b.check_in_date, b.guest_id])
    |> Repo.all()
  end

  # Booking Guests Management

  @doc """
  Lists all guests for a booking (including primary).
  """
  def list_booking_guests(booking_id) do
    BookingGuest
    |> where([bg], bg.booking_id == ^booking_id)
    |> preload(:guest)
    |> order_by([bg], desc: bg.is_primary, asc: bg.inserted_at)
    |> Repo.all()
  end

  @doc """
  Adds a guest to a booking.
  """
  def add_guest_to_booking(booking_id, guest_id) do
    %BookingGuest{}
    |> BookingGuest.changeset(%{
      booking_id: booking_id,
      guest_id: guest_id,
      is_primary: false
    })
    |> Repo.insert()
  end

  @doc """
  Removes a non-primary guest from a booking.
  Cannot remove the primary guest.
  """
  def remove_guest_from_booking(booking_guest_id) do
    booking_guest = Repo.get!(BookingGuest, booking_guest_id)

    if booking_guest.is_primary do
      {:error, :cannot_remove_primary_guest}
    else
      Repo.delete(booking_guest)
    end
  end

  @doc """
  Gets a booking guest.
  """
  def get_booking_guest!(id) do
    BookingGuest
    |> preload(:guest)
    |> Repo.get!(id)
  end

  # Booking Rooms Management

  @doc """
  Lists all rooms for a booking.
  """
  def list_booking_rooms(booking_id) do
    Rooms.get_booking_rooms(booking_id)
  end

  @doc """
  Adds a room to a booking with validation to prevent double-booking.
  """
  def add_room_to_booking(booking_id, room_id) do
    Repo.transaction(fn ->
      CozyCheckout.RoomOccupancy.lock!()
      booking = get_booking!(booking_id)
      if booking.whole_property, do: Repo.rollback(:room_not_available)

      ids =
        Repo.all(from br in BookingRoom, where: br.booking_id == ^booking_id, select: br.room_id)

      cs =
        booking
        |> Booking.changeset(%{whole_property: false})
        |> CozyCheckout.RoomOccupancy.validate(Enum.uniq([room_id | ids]))

      if not cs.valid?, do: Repo.rollback(:room_not_available)

      case %BookingRoom{}
           |> BookingRoom.changeset(%{booking_id: booking_id, room_id: room_id})
           |> Repo.insert() do
        {:ok, row} -> row
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @doc """
  Removes a room from a booking.
  """
  def remove_room_from_booking(booking_id, room_id) do
    Repo.transaction(fn ->
      CozyCheckout.RoomOccupancy.lock!()

      case Repo.get_by(BookingRoom, booking_id: booking_id, room_id: room_id) do
        nil ->
          Repo.rollback(:not_found)

        row ->
          from(b in Booking, where: b.id == ^booking_id)
          |> Repo.update_all(set: [room_assignment_complete: false])

          Repo.delete!(row)
      end
    end)
  end

  @doc """
  Sets rooms for a booking (replaces existing rooms).
  Validates that all rooms are available for the booking dates.
  """
  def set_booking_rooms(booking_id, room_ids) do
    Repo.transaction(fn ->
      CozyCheckout.RoomOccupancy.lock!()
      booking = get_booking!(booking_id)
      ids = if booking.whole_property, do: [], else: Enum.uniq(room_ids)
      cs = booking |> Booking.changeset(%{}) |> CozyCheckout.RoomOccupancy.validate(ids)
      if not cs.valid?, do: Repo.rollback({:rooms_not_available, ids})
      from(br in BookingRoom, where: br.booking_id == ^booking_id) |> Repo.delete_all()

      Enum.each(ids, fn id ->
        Repo.insert!(
          BookingRoom.changeset(%BookingRoom{}, %{booking_id: booking_id, room_id: id})
        )
      end)

      :ok
    end)
  end

  def save_booking_with_rooms(booking, attrs, room_ids) do
    Repo.transaction(fn ->
      CozyCheckout.RoomOccupancy.lock!()

      if booking.id do
        from(br in BookingRoom, where: br.booking_id == ^booking.id) |> Repo.delete_all()
      end

      # Serialise assignment and date edits for selected rooms in a stable order.
      selected_rooms =
        Repo.all(
          from r in CozyCheckout.Rooms.Room,
            where: r.id in ^room_ids and is_nil(r.deleted_at),
            order_by: r.id,
            lock: "FOR UPDATE"
        )

      if length(selected_rooms) != length(Enum.uniq(room_ids)),
        do: Repo.rollback({:rooms_not_available, room_ids})

      result = if booking.id, do: update_booking(booking, attrs), else: create_booking(attrs)

      saved =
        case result do
          {:ok, saved} -> saved
          {:error, reason} -> Repo.rollback(reason)
        end

      case set_booking_rooms(saved.id, Enum.uniq(room_ids)) do
        {:ok, _} -> saved
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  # Booking Invoice Management

  @doc """
  Gets the invoice for a booking with preloaded items.
  """
  def get_invoice_by_booking_id(booking_id) do
    items_query = from(i in BookingInvoiceItem, order_by: i.position)

    BookingInvoice
    |> join(:inner, [i], a in CozyCheckout.Billing.Account, on: a.id == i.billing_account_id)
    |> where([i, a], a.booking_id == ^booking_id and a.default and is_nil(a.deleted_at))
    |> preload(items: ^items_query)
    |> Repo.one()
  end

  @doc """
  Gets a booking invoice by ID with preloaded items.
  """
  def get_booking_invoice!(id) do
    items_query = from(i in BookingInvoiceItem, order_by: i.position)

    BookingInvoice
    |> preload(items: ^items_query)
    |> Repo.get!(id)
  end

  @doc """
  Gets the total number of people from invoice items (where item_type == "person").
  Returns 0 if invoice has no items or no person items.
  """
  def get_invoice_people_count(invoice_id) do
    from(i in BookingInvoiceItem,
      where: i.booking_invoice_id == ^invoice_id,
      where: i.item_type == "person",
      select: sum(i.quantity)
    )
    |> Repo.one()
    |> case do
      nil -> 0
      count -> count
    end
  end

  @doc """
  Creates a default invoice for a booking with default line items.
  """
  def create_default_invoice(%Booking{} = booking) do
    CozyCheckout.Billing.create_calculation(booking.id)
  end

  @doc """
  Updates a booking invoice header.
  """
  def update_booking_invoice(%BookingInvoice{} = invoice, attrs) do
    invoice
    |> BookingInvoice.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Updates the state of a booking invoice.
  """
  def update_invoice_state(%BookingInvoice{} = invoice, state) do
    invoice
    |> BookingInvoice.changeset(%{state: state})
    |> Repo.update()
  end

  @doc """
  Deletes a booking invoice and all its items.
  """
  def delete_booking_invoice(%BookingInvoice{} = invoice) do
    Repo.delete(invoice)
  end

  @doc """
  Creates a new invoice item.
  """
  def create_invoice_item(invoice_id, attrs) do
    attrs = Map.put(attrs, "booking_invoice_id", invoice_id)

    %BookingInvoiceItem{}
    |> BookingInvoiceItem.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates an invoice item.
  """
  def update_invoice_item(%BookingInvoiceItem{} = item, attrs) do
    item
    |> BookingInvoiceItem.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes an invoice item.
  """
  def delete_invoice_item(%BookingInvoiceItem{} = item) do
    Repo.delete(item)
  end

  @doc """
  Gets an invoice item by ID.
  """
  def get_invoice_item!(id) do
    Repo.get!(BookingInvoiceItem, id)
  end

  @doc """
  Recalculates and updates the cached totals for all invoice items and the invoice header.
  """
  def recalculate_invoice_totals(%BookingInvoice{} = invoice) do
    CozyCheckout.Billing.recalculate_calculation(CozyCheckout.Billing.scope(invoice))
  end

  @doc """
  Generates an invoice number and marks the invoice as generated.
  Format: YY08XXXXX (e.g., 250800021)
  - YY: Last 2 digits of the year
  - 08: Static identifier
  - XXXXX: Sequential 5-digit number that resets each year
  """
  def generate_invoice_number(%BookingInvoice{} = invoice) do
    current_year = Date.utc_today().year
    year_suffix = rem(current_year, 100)

    {:ok, invoice_number} =
      Repo.transaction(fn ->
        # Get or create counter for current year with row-level lock
        counter =
          case Repo.get_by(InvoiceCounter, year: current_year) do
            nil ->
              %InvoiceCounter{}
              |> InvoiceCounter.changeset(%{year: current_year, counter: 1})
              |> Repo.insert!()

            existing_counter ->
              existing_counter
              |> InvoiceCounter.changeset(%{counter: existing_counter.counter + 1})
              |> Repo.update!()
          end

        # Format: YY08XXXXX (e.g., 250800021)
        String.pad_leading("#{year_suffix}", 2, "0") <>
          "08" <>
          String.pad_leading("#{counter.counter}", 5, "0")
      end)

    # Recalculate totals before generating
    {:ok, invoice} = recalculate_invoice_totals(invoice)

    invoice
    |> BookingInvoice.changeset(%{
      invoice_number: invoice_number,
      invoice_generated_at: DateTime.utc_now() |> DateTime.truncate(:second)
    })
    |> Repo.update()
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking invoice changes.
  """
  def change_booking_invoice(%BookingInvoice{} = invoice, attrs \\ %{}) do
    BookingInvoice.changeset(invoice, attrs)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking invoice item changes.
  """
  def change_invoice_item(%BookingInvoiceItem{} = item, attrs \\ %{}) do
    BookingInvoiceItem.changeset(item, attrs)
  end

  @doc """
  Transitions the invoice to "generated" state.
  Validates that invoice has items and total > 0.
  Also generates the invoice number if not already generated.
  """
  def transition_to_generated(%BookingInvoice{} = invoice) do
    invoice = Repo.preload(invoice, :items)

    with :ok <- validate_invoice_for_state_change(invoice),
         {:ok, invoice} <- maybe_generate_invoice_number(invoice) do
      invoice
      |> BookingInvoice.changeset(%{state: "generated"})
      |> Repo.update()
    end
  end

  @doc """
  Transitions the invoice to "sent" state.
  Validates that invoice has items and total > 0.
  """
  def transition_to_sent(%BookingInvoice{} = invoice) do
    invoice = Repo.preload(invoice, :items)

    with :ok <- validate_invoice_for_state_change(invoice) do
      invoice
      |> BookingInvoice.changeset(%{state: "sent"})
      |> Repo.update()
    end
  end

  @doc """
  Transitions the invoice to "advance_paid" state.
  This indicates that 50% of the total amount has been paid.
  Validates that invoice has items and total > 0.
  """
  def transition_to_advance_paid(%BookingInvoice{} = invoice) do
    invoice = Repo.preload(invoice, :items)

    with :ok <- validate_invoice_for_state_change(invoice) do
      invoice
      |> BookingInvoice.changeset(%{state: "advance_paid"})
      |> Repo.update()
    end
  end

  @doc """
  Transitions the invoice to "paid" state.
  Validates that invoice has items and total > 0.
  """
  def transition_to_paid(%BookingInvoice{} = invoice) do
    invoice = Repo.preload(invoice, :items)

    with :ok <- validate_invoice_for_state_change(invoice) do
      invoice
      |> BookingInvoice.changeset(%{state: "paid"})
      |> Repo.update()
    end
  end

  @doc """
  Transitions the invoice to "personal" state.
  This state does not generate an invoice number and is used for capacity counting only.
  Personal occupancy does not require a priced calculation.
  """
  def transition_to_personal(%BookingInvoice{} = invoice) do
    CozyCheckout.Billing.set_personal(invoice.booking_id, true)
  end

  # Helper function to validate invoice before state changes
  defp validate_invoice_for_state_change(invoice) do
    cond do
      invoice.items == [] ->
        {:error, "Invoice must have at least one item"}

      is_nil(invoice.total_price) or Decimal.compare(invoice.total_price, 0) != :gt ->
        {:error, "Invoice total must be greater than zero. Please recalculate the invoice."}

      true ->
        :ok
    end
  end

  # Helper to generate invoice number only if not already generated
  defp maybe_generate_invoice_number(%BookingInvoice{invoice_number: nil} = invoice) do
    generate_invoice_number(invoice)
  end

  defp maybe_generate_invoice_number(invoice), do: {:ok, invoice}

  # Occupancy Tracking

  @doc """
  Returns the cottage capacity limit.
  """
  def cottage_capacity, do: @cottage_capacity

  @doc """
  Returns the total number of people booked for a specific date.
  Only counts invoice items with item_type == "person".
  """
  def people_count(booking),
    do: booking.adults + booking.infants + booking.children + booking.unclassified_guests

  def get_occupancy_for_date(date), do: get_occupancy_for_range(date, date)[date]

  defp occupancy_bookings(start_date, end_date) do
    Repo.all(
      from b in Booking,
        where: is_nil(b.deleted_at) and b.status in ["upcoming", "active"],
        where: b.check_in_date <= ^end_date,
        where: is_nil(b.check_out_date) or b.check_out_date > ^start_date
    )
  end

  defp occupies?(booking, date),
    do:
      Date.compare(booking.check_in_date, date) != :gt and
        (is_nil(booking.check_out_date) or Date.compare(booking.check_out_date, date) == :gt)

  def get_occupancy_for_range(start_date, end_date) do
    bookings = occupancy_bookings(start_date, end_date)

    Map.new(Date.range(start_date, end_date), fn date ->
      {date,
       bookings |> Enum.filter(&occupies?(&1, date)) |> Enum.map(&people_count/1) |> Enum.sum()}
    end)
  end

  def get_occupancy_breakdown_for_range(start_date, end_date) do
    bookings = occupancy_bookings(start_date, end_date)

    Enum.reduce(Date.range(start_date, end_date), %{}, fn date, acc ->
      relevant = Enum.filter(bookings, &occupies?(&1, date))

      if relevant == [],
        do: acc,
        else:
          Map.put(acc, date, %{
            adults: Enum.sum(Enum.map(relevant, & &1.adults)),
            kids_under_2: Enum.sum(Enum.map(relevant, & &1.infants)),
            kids_under_12: Enum.sum(Enum.map(relevant, & &1.children))
          })
    end)
  end

  @doc """
  Returns the occupancy level for display purposes.
  Returns: :low (0-29), :medium (30-39), :high (40-44), :full (45+)
  """
  def occupancy_level(count) do
    cond do
      count >= @cottage_capacity -> :full
      count >= 40 -> :high
      count >= 30 -> :medium
      true -> :low
    end
  end

  @doc """
  Returns arrival and departure counts for a date range (for calendar view).
  Returns a map: %{~D[2025-10-22] => %{arrivals: 3, departures: 2}, ...}
  """
  def get_arrivals_departures_for_range(start_date, end_date) do
    bookings =
      from(b in Booking,
        where: b.status in ["upcoming", "active"],
        where:
          (b.check_in_date >= ^start_date and b.check_in_date <= ^end_date) or
            (b.check_out_date >= ^start_date and b.check_out_date <= ^end_date),
        select: %{
          check_in: b.check_in_date,
          check_out: b.check_out_date
        }
      )
      |> Repo.all()

    # Calculate arrivals and departures for each day
    Date.range(start_date, end_date)
    |> Enum.map(fn date ->
      arrivals =
        bookings
        |> Enum.count(fn b -> Date.compare(b.check_in, date) == :eq end)

      departures =
        bookings
        |> Enum.count(fn b ->
          b.check_out && Date.compare(b.check_out, date) == :eq
        end)

      {date, %{arrivals: arrivals, departures: departures}}
    end)
    |> Map.new()
  end

  # Economy Management

  @doc """
  Returns invoice statistics for a given date range and states.
  Filters by check_in_date.
  Returns a map with total revenue, booking count, and breakdown by state.
  """
  def get_economy_stats(start_date, end_date, states \\ []) do
    query =
      from(b in Booking,
        join: bi in BookingInvoice,
        on: bi.booking_id == b.id,
        where: b.check_in_date >= ^start_date,
        where: b.check_in_date <= ^end_date,
        where: is_nil(b.deleted_at)
      )

    query =
      if Enum.empty?(states) do
        query
      else
        from([b, bi] in query, where: bi.state in ^states)
      end

    invoices = Repo.all(query |> select([b, bi], bi))

    total_revenue =
      invoices
      |> Enum.map(& &1.total_price)
      |> Enum.reject(&is_nil/1)
      |> Enum.reduce(Decimal.new(0), &Decimal.add/2)

    booking_count = invoices |> Enum.map(& &1.booking_id) |> Enum.uniq() |> length()

    # Group by state
    state_breakdown =
      invoices
      |> Enum.group_by(& &1.state)
      |> Enum.map(fn {state, state_invoices} ->
        state_total =
          state_invoices
          |> Enum.map(& &1.total_price)
          |> Enum.reject(&is_nil/1)
          |> Enum.reduce(Decimal.new(0), &Decimal.add/2)

        {state,
         %{
           count: state_invoices |> Enum.map(& &1.booking_id) |> Enum.uniq() |> length(),
           total: state_total
         }}
      end)
      |> Map.new()

    %{
      total_revenue: total_revenue,
      booking_count: booking_count,
      state_breakdown: state_breakdown
    }
  end

  @doc """
  Returns monthly statistics for a given date range and states.
  Returns a list of maps with month, revenue, and booking count.
  """
  def get_monthly_stats(start_date, end_date, states \\ []) do
    query =
      from(b in Booking,
        join: bi in BookingInvoice,
        on: bi.booking_id == b.id,
        where: b.check_in_date >= ^start_date,
        where: b.check_in_date <= ^end_date,
        where: is_nil(b.deleted_at)
      )

    query =
      if Enum.empty?(states) do
        query
      else
        from([b, bi] in query, where: bi.state in ^states)
      end

    invoices =
      Repo.all(
        query
        |> select([b, bi], %{
          booking_id: b.id,
          check_in_date: b.check_in_date,
          total_price: bi.total_price,
          state: bi.state
        })
      )

    # Group by year-month
    invoices
    |> Enum.group_by(fn invoice ->
      {invoice.check_in_date.year, invoice.check_in_date.month}
    end)
    |> Enum.map(fn {{year, month}, month_invoices} ->
      month_revenue =
        month_invoices
        |> Enum.map(& &1.total_price)
        |> Enum.reject(&is_nil/1)
        |> Enum.reduce(Decimal.new(0), &Decimal.add/2)

      %{
        year: year,
        month: month,
        month_name: month_name(month),
        revenue: month_revenue,
        booking_count: month_invoices |> Enum.map(& &1.booking_id) |> Enum.uniq() |> length()
      }
    end)
    |> Enum.sort_by(&{&1.year, &1.month})
  end

  # Helper function to get month name
  defp month_name(1), do: "Leden"
  defp month_name(2), do: "Únor"
  defp month_name(3), do: "Březen"
  defp month_name(4), do: "Duben"
  defp month_name(5), do: "Květen"
  defp month_name(6), do: "Červen"
  defp month_name(7), do: "Červenec"
  defp month_name(8), do: "Srpen"
  defp month_name(9), do: "Září"
  defp month_name(10), do: "Říjen"
  defp month_name(11), do: "Listopad"
  defp month_name(12), do: "Prosinec"
end
