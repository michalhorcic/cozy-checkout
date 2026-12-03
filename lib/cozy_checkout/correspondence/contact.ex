defmodule CozyCheckout.Correspondence.Contact do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "correspondence_contacts" do
    field :email, :string
    belongs_to :guest, CozyCheckout.Guests.Guest, type: :binary_id
    timestamps(type: :utc_datetime_usec)
  end
end
