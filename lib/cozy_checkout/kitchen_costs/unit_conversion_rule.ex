defmodule CozyCheckout.KitchenCosts.UnitConversionRule do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "kitchen_unit_conversion_rules" do
    field :context_key, :string
    field :merchant_key, :string
    field :source_key, :string
    belongs_to :ingredient, CozyCheckout.Recipes.Ingredient
    field :source_unit, :string
    field :target_unit, :string
    field :packaging_signature, :string
    field :kind, :string
    field :factor, :decimal
    field :proposal, :map
    field :lock_version, :integer, default: 1
    field :archived_at, :utc_datetime
    timestamps(type: :utc_datetime)
  end
end
