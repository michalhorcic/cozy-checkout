defmodule CozyCheckout.Correspondence.Assignment do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "correspondence_assignments" do
    belongs_to :message, CozyCheckout.Correspondence.Message
    belongs_to :booking, CozyCheckout.Bookings.Booking
    field :irrelevant, :boolean, default: false
    field :source, :string
    field :reason, :string
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(assignment, attrs) do
    assignment
    |> cast(attrs, [:message_id, :booking_id, :source, :reason, :irrelevant])
    |> validate_required([:message_id, :source, :reason])
    |> validate_inclusion(:source, ["manual"])
    |> foreign_key_constraint(:message_id)
    |> foreign_key_constraint(:booking_id)
    |> unique_constraint(:message_id)
    |> check_constraint(:irrelevant, name: :irrelevant_has_no_booking)
  end
end
