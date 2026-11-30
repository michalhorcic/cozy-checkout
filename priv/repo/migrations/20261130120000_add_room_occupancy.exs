defmodule CozyCheckout.Repo.Migrations.AddRoomOccupancy do
  use Ecto.Migration

  def change do
    alter table(:bookings) do
      add :whole_property, :boolean, null: false, default: false
      add :room_assignment_complete, :boolean, null: false, default: false
    end

    execute "UPDATE bookings SET room_assignment_complete = true WHERE EXISTS (SELECT 1 FROM booking_rooms WHERE booking_rooms.booking_id = bookings.id)",
            "SELECT 1"
  end
end
