defmodule CozyCheckout.Correspondence.BookingCreation do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: false}
  schema "correspondence_booking_creations" do
    belongs_to :booking, CozyCheckout.Bookings.Booking, type: :binary_id
    field :origin_kind, :string
    field :origin_id, :binary_id
    field :message_ids, {:array, :binary_id}
    timestamps(type: :utc_datetime_usec)
  end
end
