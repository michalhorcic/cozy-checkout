defmodule CozyCheckout.Repo.Migrations.AllowCustomBookingMenus do
  use Ecto.Migration

  def up do
    alter table(:booking_menus) do
      modify :menu_variant_id, :binary_id, null: true
      modify :variant_name, :string, null: true
      modify :source_revision, :integer, null: true
      add :lock_version, :integer, null: false, default: 1
    end

    create constraint(:booking_menus, :complete_menu_source,
             check: "num_nonnulls(menu_variant_id, variant_name, source_revision) IN (0, 3)"
           )
  end

  def down do
    # Refuse a rollback that would discard a custom menu's provenance or contents.
    execute "DO $$ BEGIN IF EXISTS (SELECT 1 FROM booking_menus WHERE menu_variant_id IS NULL) THEN RAISE EXCEPTION 'Custom booking menus must be preserved before rollback'; END IF; END $$"
    drop constraint(:booking_menus, :complete_menu_source)

    alter table(:booking_menus) do
      modify :menu_variant_id, :binary_id, null: false
      modify :variant_name, :string, null: false
      modify :source_revision, :integer, null: false
      remove :lock_version
    end
  end
end
