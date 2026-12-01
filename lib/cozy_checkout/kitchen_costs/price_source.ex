defmodule CozyCheckout.KitchenCosts.PriceSource do
  @moduledoc "Read-only projection of effective legacy purchases and reviewed price imports."
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: false}
  schema "kitchen_effective_prices" do
    field :ingredient_id, Ecto.UUID
    field :line_number, :integer
    field :source_name, :string
    field :conversion, :map
    field :base_quantity, :decimal
    field :line_total, :decimal
    field :base_unit, :string
    field :quantity, :decimal
    field :unit, :string
    field :package_count, :decimal
    field :package_quantity, :decimal
    field :package_unit, :string
    field :source_id, Ecto.UUID
    field :source_type, :string
    field :purchased_on, :date
    field :merchant, :string
  end
end
