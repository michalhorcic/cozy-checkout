defmodule CozyCheckout.Correspondence.Conversation do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "correspondence_conversations" do
    field :manual, :boolean, default: false
    timestamps(type: :utc_datetime_usec)
  end
end
