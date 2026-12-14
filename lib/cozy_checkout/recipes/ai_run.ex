defmodule CozyCheckout.Recipes.AIRun do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "recipe_ai_runs" do
    belongs_to :recipe, CozyCheckout.Recipes.Recipe
    field :fingerprint, :string
    field :input, :map
    field :result, :map
    field :metadata, :map, default: %{}
    field :status, :string, default: "queued"
    field :error, :string
    timestamps(type: :utc_datetime)
  end
end
