defmodule CozyCheckout.Rooms do
  @moduledoc """
  The Rooms context.
  """

  import Ecto.Query, warn: false
  alias CozyCheckout.Repo

  alias CozyCheckout.Rooms.Room

  @doc """
  Returns the list of rooms.
  """
  def list_rooms do
    Room
    |> where([r], is_nil(r.deleted_at))
    |> order_by([r], r.room_number)
    |> Repo.all()
  end

  @doc """
  Gets a single room.
  """
  def get_room!(id) do
    Room
    |> where([r], is_nil(r.deleted_at))
    |> Repo.get!(id)
  end

  @doc """
  Creates a room.
  """
  def create_room(attrs \\ %{}) do
    %Room{}
    |> Room.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a room.
  """
  def update_room(%Room{} = room, attrs) do
    room
    |> Room.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a room (soft delete).
  """
  def delete_room(%Room{} = room) do
    room
    |> Ecto.Changeset.change(deleted_at: DateTime.utc_now() |> DateTime.truncate(:second))
    |> Repo.update()
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking room changes.
  """
  def change_room(%Room{} = room, attrs \\ %{}) do
    Room.changeset(room, attrs)
  end

  @doc """
  Checks if a room is available for the given date range, excluding a specific booking.
  Returns true if the room is available, false if it's already booked.
  """
  def room_available?(room_id, check_in_date, check_out_date, exclude_booking_id \\ nil) do
    CozyCheckout.RoomOccupancy.conflicts(check_in_date, check_out_date, exclude_booking_id)
    |> Enum.all?(fn b -> not b.whole_property and Enum.all?(b.rooms, &(&1.id != room_id)) end)
  end

  @doc """
  Gets rooms that are booked for a specific booking.
  """
  def rooms_for_bookings([]), do: %{}

  def rooms_for_bookings(ids) do
    from(r in Room,
      join: br in assoc(r, :booking_rooms),
      where: br.booking_id in ^ids and is_nil(r.deleted_at),
      order_by: r.room_number,
      select: {br.booking_id, r}
    )
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  def get_booking_rooms(booking_id) do
    from(r in Room,
      join: br in assoc(r, :booking_rooms),
      where: br.booking_id == ^booking_id,
      where: is_nil(r.deleted_at),
      order_by: r.room_number
    )
    |> Repo.all()
  end
end
