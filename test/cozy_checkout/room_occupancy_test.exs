defmodule CozyCheckout.RoomOccupancyTest do
  use CozyCheckout.DataCase, async: false
  alias CozyCheckout.{Bookings, Guests, Rooms, RoomOccupancy, Repo}

  defp booking(extra \\ %{}) do
    {:ok, guest} = Guests.create_guest(%{name: "Host #{System.unique_integer([:positive])}"})

    Bookings.create_booking(
      Map.merge(
        %{guest_id: guest.id, check_in_date: ~D[2027-03-01], check_out_date: ~D[2027-03-04]},
        extra
      )
    )
  end

  setup do
    {:ok, room} = Rooms.create_room(%{room_number: "T-101", capacity: 4})
    %{room: room}
  end

  test "whole property blocks even reservations without rooms" do
    assert {:ok, school} = booking(%{whole_property: true})
    assert {:error, cs} = booking()
    assert errors_on(cs).check_in_date != []
    assert {:ok, _} = Bookings.update_booking(school, %{status: "cancelled"})
    assert {:ok, _} = booking()
  end

  test "an existing unassigned stay prevents a whole-property reservation" do
    assert {:ok, _} = booking()
    assert {:error, _} = booking(%{whole_property: true})
  end

  test "departure permits arrival on the same day" do
    assert {:ok, _} = booking(%{whole_property: true})
    assert {:ok, _} = booking(%{check_in_date: ~D[2027-03-04], check_out_date: ~D[2027-03-06]})
  end

  test "partial assignment survives and conflicting replacement rolls back", %{room: room} do
    {:ok, first} = booking()
    {:ok, second} = booking()

    assert {:ok, saved} =
             Bookings.save_booking_with_rooms(first, %{room_assignment_complete: false}, [room.id])

    refute saved.room_assignment_complete
    assert {:error, _} = Bookings.save_booking_with_rooms(second, %{}, [room.id])
    assert [%{id: id}] = Bookings.list_booking_rooms(first.id)
    assert id == room.id
    assert [] == Bookings.list_booking_rooms(second.id)

    assert {:ok, _} =
             Bookings.save_booking_with_rooms(first, %{room_assignment_complete: true}, [room.id])

    assert Bookings.get_booking!(first.id).room_assignment_complete
  end

  test "changing dates rechecks whole-property conflicts" do
    {:ok, _} = booking(%{whole_property: true})
    {:ok, other} = booking(%{check_in_date: ~D[2027-03-05], check_out_date: ~D[2027-03-08]})
    assert {:error, _} = Bookings.update_booking(other, %{check_in_date: ~D[2027-03-03]})
    assert Bookings.get_booking!(other.id).check_in_date == ~D[2027-03-05]
  end

  test "whole property needs departure and does not create room associations", %{room: room} do
    assert {:error, _} = booking(%{whole_property: true, check_out_date: nil})
    {:ok, stay} = booking()

    assert {:ok, saved} =
             Bookings.save_booking_with_rooms(stay, %{whole_property: true}, [room.id])

    assert saved.whole_property
    assert [] == Bookings.list_booking_rooms(stay.id)
    refute Rooms.room_available?(room.id, ~D[2027-03-02], ~D[2027-03-03])
    assert [_] = RoomOccupancy.conflicts(~D[2027-03-01], ~D[2027-03-04])
    assert Repo.get!(CozyCheckout.Bookings.Booking, stay.id).whole_property
  end
end
