defmodule CozyCheckoutWeb.RoomOccupancyLiveTest do
  use CozyCheckoutWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  alias CozyCheckout.{Bookings, Guests, Rooms}
  alias CozyCheckoutWeb.AdminAuth

  test "requires admin authentication", %{conn: conn} do
    assert {:error, {:redirect, _}} = live(conn, "/admin/bookings/occupancy")
  end

  test "assigns an existing unassigned booking", %{conn: conn} do
    previous = Application.get_env(:cozy_checkout, :admin_pin_hash)
    Application.put_env(:cozy_checkout, :admin_pin_hash, AdminAuth.hash_pin("482731"))

    on_exit(fn ->
      if previous,
        do: Application.put_env(:cozy_checkout, :admin_pin_hash, previous),
        else: Application.delete_env(:cozy_checkout, :admin_pin_hash)
    end)

    conn =
      Plug.Test.init_test_session(conn, %{AdminAuth.session_key() => System.system_time(:second)})

    {:ok, guest} = Guests.create_guest(%{name: "Novákovi"})
    {:ok, room} = Rooms.create_room(%{room_number: "L101", capacity: 4})
    today = Date.utc_today()

    {:ok, booking} =
      Bookings.create_booking(%{
        guest_id: guest.id,
        adults: 2,
        check_in_date: today,
        check_out_date: Date.add(today, 2)
      })

    {:ok, view, _} = live(conn, "/admin/bookings/occupancy")
    view |> element("button[phx-click=select][phx-value-id='#{booking.id}']") |> render_click()

    assert has_element?(view, "#room-assignment [role=dialog][aria-modal=true]")
    view |> element("#room-assignment button[phx-click=close]") |> render_click()
    refute has_element?(view, "#room-assignment-form")
    view |> element("button[phx-click=select][phx-value-id='#{booking.id}']") |> render_click()

    view
    |> form("#room-assignment-form", %{"room_ids" => [room.id]})
    |> render_submit(%{"action" => "complete"})

    refute has_element?(view, "#room-assignment-form")
    assert Bookings.get_booking!(booking.id).room_assignment_complete
    assert [%{id: id}] = Bookings.list_booking_rooms(booking.id)
    assert id == room.id
    assert render(view) =~ "Novákovi"
  end
end
