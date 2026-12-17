defmodule CozyCheckout.Kitchen.ShoppingLists.Item do
  use Ecto.Schema
  import Ecto.Changeset
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "kitchen_shopping_list_items" do
    field :shopping_list_id, :binary_id
    field :ingredient_id, :binary_id
    field :name, :string
    field :category, :string
    field :base_unit, :string
    field :snapshot, :map
    field :quantity, :decimal
    field :notes, :string
    field :checked_at, :utc_datetime
    field :deleted_at, :utc_datetime
    field :lock_version, :integer, default: 1
    timestamps(type: :utc_datetime)
  end

  def changeset(item, attrs) do
    item
    |> cast(attrs, [
      :shopping_list_id,
      :ingredient_id,
      :name,
      :category,
      :base_unit,
      :snapshot,
      :quantity,
      :notes,
      :checked_at,
      :deleted_at
    ])
    |> validate_required([
      :shopping_list_id,
      :ingredient_id,
      :name,
      :category,
      :base_unit,
      :snapshot
    ])
    |> validate_inclusion(:base_unit, ~w(kg l ks))
    |> validate_number(:quantity, greater_than: 0)
    |> validate_length(:notes, max: 1000)
    |> validate_quantity()
    |> foreign_key_constraint(:shopping_list_id)
    |> foreign_key_constraint(:ingredient_id)
    |> unique_constraint(:ingredient_id, name: :shopping_list_active_ingredient)
    |> check_constraint(:quantity, name: :shopping_item_quantity)
    |> check_constraint(:quantity, name: :shopping_item_unit)
  end

  defp validate_quantity(cs) do
    q = get_field(cs, :quantity)

    cs =
      if is_nil(q) and (get_field(cs, :snapshot) || %{})["incomplete"] != true,
        do: add_error(cs, :quantity, "Doplňte množství"),
        else: cs

    cs =
      if is_nil(q) and get_field(cs, :checked_at),
        do: add_error(cs, :quantity, "Doplňte množství"),
        else: cs

    if q && get_field(cs, :base_unit) == "ks" && Decimal.compare(q, Decimal.round(q, 0)) != :eq,
      do: add_error(cs, :quantity, "Zadejte celé kusy"),
      else: cs
  end
end
