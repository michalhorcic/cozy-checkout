defmodule CozyCheckout.Repo.Migrations.CreateSavedShoppingLists do
  use Ecto.Migration

  def change do
    create table(:kitchen_shopping_lists, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :string, null: false
      add :start_date, :date, null: false
      add :end_date, :date, null: false
      add :booking_id, references(:bookings, type: :binary_id, on_delete: :nilify_all)
      add :snapshot, :map, null: false
      add :snapshot_version, :integer, null: false, default: 1
      add :creation_token, :uuid, null: false
      add :archived_at, :utc_datetime
      add :lock_version, :integer, null: false, default: 1
      timestamps(type: :utc_datetime)
    end

    create unique_index(:kitchen_shopping_lists, [:creation_token])
    create index(:kitchen_shopping_lists, [:archived_at, :updated_at])

    create constraint(:kitchen_shopping_lists, :shopping_list_range,
             check: "end_date >= start_date AND end_date - start_date <= 365"
           )

    create constraint(:kitchen_shopping_lists, :shopping_list_name,
             check: "char_length(name) BETWEEN 1 AND 200"
           )

    create table(:kitchen_shopping_list_items, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :shopping_list_id,
          references(:kitchen_shopping_lists, type: :binary_id, on_delete: :restrict), null: false

      add :ingredient_id,
          references(:kitchen_ingredients, type: :binary_id, on_delete: :restrict), null: false

      add :name, :string, null: false
      add :category, :string, null: false
      add :base_unit, :string, null: false
      add :snapshot, :map, null: false
      add :quantity, :decimal
      add :notes, :text
      add :checked_at, :utc_datetime
      add :deleted_at, :utc_datetime
      add :lock_version, :integer, null: false, default: 1
      timestamps(type: :utc_datetime)
    end

    create index(:kitchen_shopping_list_items, [:shopping_list_id])

    create unique_index(:kitchen_shopping_list_items, [:shopping_list_id, :ingredient_id],
             where: "deleted_at IS NULL",
             name: :shopping_list_active_ingredient
           )

    create constraint(:kitchen_shopping_list_items, :shopping_item_quantity,
             check:
               "((quantity IS NOT NULL AND quantity > 0 AND quantity::text NOT IN ('NaN', 'Infinity', '-Infinity')) OR (quantity IS NULL AND coalesce(snapshot->>'incomplete', 'false') = 'true')) AND (checked_at IS NULL OR quantity IS NOT NULL)"
           )

    create constraint(:kitchen_shopping_list_items, :shopping_item_unit,
             check:
               "base_unit IN ('kg', 'l', 'ks') AND (base_unit != 'ks' OR quantity = trunc(quantity))"
           )

    create constraint(:kitchen_shopping_list_items, :shopping_item_notes,
             check: "notes IS NULL OR char_length(notes) <= 1000"
           )
  end
end
