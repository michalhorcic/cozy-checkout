defmodule CozyCheckout.Recipes.Ingredient do
  use Ecto.Schema
  import Ecto.Changeset
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "kitchen_ingredients" do
    field :name, :string
    belongs_to :category, CozyCheckout.Recipes.IngredientCategory, type: :binary_id
    field :base_unit, :string, default: "kg"
    field :purchase_mode, :string
    field :package_size, :decimal
    field :notes, :string
    field :source_key, :string
    field :archived_at, :utc_datetime
    field :lock_version, :integer, default: 1
    timestamps(type: :utc_datetime)
  end

  def changeset(ingredient, attrs) do
    ingredient
    |> cast(attrs, [:name, :category_id, :base_unit, :purchase_mode, :package_size, :notes])
    |> validate_required([:name, :category_id, :base_unit])
    |> validate_change(:category_id, fn field, value ->
      case Ecto.UUID.dump(value) do
        {:ok, _} -> []
        :error -> [{field, "Vyberte existující kategorii"}]
      end
    end)
    |> validate_inclusion(:base_unit, ["kg", "l", "ks"])
    |> validate_number(:package_size, greater_than: 0)
    |> validate_inclusion(:purchase_mode, ["Sezona", "Průběžně"])
    |> validate_length(:name, max: 200)
    |> foreign_key_constraint(:category_id)
    |> unique_constraint(:name, name: :kitchen_ingredients_name_index)
  end
end
