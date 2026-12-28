defmodule CozyCheckout.Repo.Migrations.AllowSavedMenuShoppingWithoutDates do
  use Ecto.Migration

  def up do
    alter table(:kitchen_shopping_lists) do
      modify :start_date, :date, null: true
      modify :end_date, :date, null: true
    end

    drop constraint(:kitchen_shopping_lists, :shopping_list_range)

    create constraint(:kitchen_shopping_lists, :shopping_list_range,
             check: """
             (start_date IS NOT NULL AND end_date IS NOT NULL
               AND end_date >= start_date AND end_date - start_date <= 365)
             OR
             (start_date IS NULL AND end_date IS NULL AND booking_id IS NULL
               AND coalesce(jsonb_typeof(snapshot->'menu') = 'object', false))
             """
           )
  end

  def down do
    drop constraint(:kitchen_shopping_lists, :shopping_list_range)

    alter table(:kitchen_shopping_lists) do
      modify :start_date, :date, null: false
      modify :end_date, :date, null: false
    end

    create constraint(:kitchen_shopping_lists, :shopping_list_range,
             check: "end_date >= start_date AND end_date - start_date <= 365"
           )
  end
end
