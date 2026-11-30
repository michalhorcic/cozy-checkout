defmodule CozyCheckout.RoomOccupancy do
  @moduledoc "Room planning with a shared transaction lock for every booking/assignment writer."
  import Ecto.Query
  import Ecto.Changeset
  alias CozyCheckout.{Repo, Rooms}
  alias CozyCheckout.Bookings.Booking

  # Whole-property reservations must also serialize against bookings without any room.
  def lock!, do: Ecto.Adapters.SQL.query!(Repo, "SELECT pg_advisory_xact_lock(73190421)", [])

  def conflicts(start_date, end_date, exclude_id \\ nil) do
    query =
      from b in Booking,
        where: is_nil(b.deleted_at) and b.status in ["upcoming", "active"],
        where: is_nil(b.check_out_date) or b.check_out_date > ^start_date,
        preload: [:guest, :rooms],
        order_by: b.check_in_date

    query = if end_date, do: where(query, [b], b.check_in_date < ^end_date), else: query
    query = if exclude_id, do: where(query, [b], b.id != ^exclude_id), else: query
    Repo.all(query)
  end

  def validate(cs, ids \\ nil) do
    start_date = get_field(cs, :check_in_date)
    end_date = get_field(cs, :check_out_date)
    whole = get_field(cs, :whole_property)

    ids =
      ids || if(cs.data.id, do: Enum.map(Rooms.get_booking_rooms(cs.data.id), & &1.id), else: [])

    cond do
      not cs.valid? ->
        cs

      whole and is_nil(end_date) ->
        add_error(cs, :check_out_date, "Pro celý objekt vyplňte odjezd")

      get_field(cs, :status) not in ["upcoming", "active"] ->
        cs

      true ->
        conflicts = conflicts(start_date, end_date, cs.data.id)

        blocked =
          Enum.filter(conflicts, fn b ->
            whole or b.whole_property or Enum.any?(b.rooms, &(&1.id in ids))
          end)

        missing = ids -- Enum.map(Rooms.list_rooms(), & &1.id)

        if blocked != [] or missing != [] do
          names = Enum.map_join(blocked, ", ", & &1.guest.name)
          add_error(cs, :check_in_date, "Kolize pokojů / celého objektu: #{names}")
        else
          cs
        end
    end
  end
end
