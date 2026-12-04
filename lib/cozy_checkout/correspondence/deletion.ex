defmodule CozyCheckout.Correspondence.Deletion do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: false}
  schema "correspondence_deletions" do
    field :fingerprint, :string
    field :targets, {:array, :map}, default: []
    field :state, :string
    field :error, :string
    timestamps(type: :utc_datetime_usec)
  end
end
