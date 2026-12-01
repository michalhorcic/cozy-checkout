defmodule CozyCheckout.Recipes.IngredientCategory do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "kitchen_ingredient_categories" do
    field :name, :string
    field :name_key, :string, read_after_writes: true
    field :archived_at, :utc_datetime
    field :lock_version, :integer, default: 1
    timestamps(type: :utc_datetime)
  end

  def changeset(category, attrs) do
    category
    |> cast(attrs, [:name])
    |> update_change(:name, &(String.split(&1) |> Enum.join(" ")))
    |> validate_required([:name])
    |> validate_length(:name, max: 100)
    |> unique_constraint(:name)
    |> unique_constraint(:name,
      name: :ingredient_categories_normalized_name,
      message: "Kategorie s tímto názvem již existuje (včetně archivovaných)"
    )
    |> check_constraint(:name, name: :ingredient_category_name_present)
  end
end
