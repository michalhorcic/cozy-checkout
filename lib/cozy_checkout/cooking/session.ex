defmodule CozyCheckout.Cooking.Session do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "cooking_sessions" do
    field :snapshot, :map
    field :state, :map, default: %{}
    field :controller, :string
    field :lock_version, :integer, default: 1
    field :finished_at, :utc_datetime
    timestamps(type: :utc_datetime)
  end
end
