defmodule CozyCheckout.KitchenCosts.PriceObservation do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "kitchen_price_observations" do
    belongs_to :price_import, CozyCheckout.KitchenCosts.PriceImport
    belongs_to :ingredient, CozyCheckout.Recipes.Ingredient
    field :line_number, :integer
    field :source_name, :string
    field :quantity, :decimal
    field :unit, :string
    field :package_count, :decimal
    field :package_quantity, :decimal
    field :package_unit, :string
    field :line_total, :decimal
    field :conversion, :map
    field :base_quantity, :decimal
    field :base_unit, :string
    field :ingredient_name, :string
    timestamps(type: :utc_datetime)
  end
end
