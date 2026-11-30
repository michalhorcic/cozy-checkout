defmodule CozyCheckout.Repo.Migrations.AddKitchenPriceImports do
  use Ecto.Migration

  def change do
    create table(:kitchen_price_imports, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :original, :binary
      add :filename, :string
      add :content_type, :string
      add :sha256, :string
      add :merchant, :string
      add :purchased_on, :date
      add :document_number, :string
      add :currency, :string, null: false, default: "CZK"
      add :state, :string, null: false, default: "draft"
      add :draft, :map, null: false, default: %{}
      add :proposal, :map
      add :metadata, :map, null: false, default: %{}
      add :revision, :integer, null: false, default: 1
      add :run_id, :uuid
      add :job_id, references(:oban_jobs, type: :bigint, on_delete: :nilify_all)
      add :error, :text
      add :confirmed_at, :utc_datetime
      add :archived_at, :utc_datetime
      add :withdrawal, :boolean, null: false, default: false
      add :source_import_id, references(:kitchen_price_imports, type: :uuid, on_delete: :restrict)
      add :replaces_id, references(:kitchen_price_imports, type: :uuid, on_delete: :restrict)
      add :replaces_purchase_id, references(:kitchen_purchases, type: :uuid, on_delete: :restrict)
      timestamps(type: :utc_datetime)
    end

    create unique_index(:kitchen_price_imports, [:sha256],
             where: "replaces_id IS NULL AND replaces_purchase_id IS NULL"
           )

    create unique_index(:kitchen_price_imports, [:replaces_id], where: "confirmed_at IS NOT NULL")

    create unique_index(:kitchen_price_imports, [:replaces_purchase_id],
             where: "confirmed_at IS NOT NULL"
           )

    create constraint(:kitchen_price_imports, :single_replacement,
             check: "replaces_id IS NULL OR replaces_purchase_id IS NULL"
           )

    create constraint(:kitchen_price_imports, :price_import_state,
             check: "state IN ('draft', 'queued', 'processing', 'review', 'confirmed', 'failed')"
           )

    create constraint(:kitchen_price_imports, :price_import_currency, check: "currency = 'CZK'")

    create constraint(:kitchen_price_imports, :price_import_confirmation,
             check:
               "(confirmed_at IS NULL AND state <> 'confirmed') OR (confirmed_at IS NOT NULL AND state = 'confirmed' AND purchased_on IS NOT NULL AND merchant IS NOT NULL)"
           )

    create index(:kitchen_price_imports, [:source_import_id])
    create index(:kitchen_price_imports, [:state, :inserted_at])
    create index(:kitchen_price_imports, [:purchased_on], where: "confirmed_at IS NOT NULL")

    create table(:kitchen_price_observations, primary_key: false) do
      add :id, :uuid, primary_key: true

      add :price_import_id, references(:kitchen_price_imports, type: :uuid, on_delete: :restrict),
        null: false

      add :ingredient_id, references(:kitchen_ingredients, type: :uuid, on_delete: :restrict),
        null: false

      add :line_number, :integer, null: false
      add :source_name, :string, null: false
      add :quantity, :decimal, precision: 20, scale: 8, null: false
      add :unit, :string, null: false
      add :package_count, :decimal, precision: 20, scale: 8
      add :package_quantity, :decimal, precision: 20, scale: 8
      add :package_unit, :string
      add :line_total, :decimal, precision: 20, scale: 8, null: false
      add :base_quantity, :decimal, precision: 24, scale: 12, null: false
      add :base_unit, :string, null: false
      add :ingredient_name, :string, null: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:kitchen_price_observations, [:price_import_id, :line_number])
    create index(:kitchen_price_observations, [:ingredient_id, :price_import_id])

    create constraint(:kitchen_price_observations, :observation_amounts,
             check: "quantity > 0 AND base_quantity > 0 AND line_total >= 0 AND line_number > 0"
           )

    create constraint(:kitchen_price_observations, :observation_units,
             check: "unit IN ('g','kg','ml','l','ks') AND base_unit IN ('kg','l','ks')"
           )

    create constraint(:kitchen_price_observations, :observation_packaging,
             check:
               "(package_count IS NULL AND package_quantity IS NULL AND package_unit IS NULL) OR (package_count > 0 AND package_quantity > 0 AND package_unit IN ('g','kg','ml','l','ks') AND package_count IS NOT NULL AND package_quantity IS NOT NULL AND package_unit IS NOT NULL)"
           )

    execute """
            CREATE VIEW kitchen_effective_prices AS
            SELECT l.id, l.ingredient_id, l.line_number, l.source_name, l.base_quantity,
                   l.line_total, l.base_unit, l.quantity, l.unit, l.package_count, l.package_quantity, l.package_unit, p.id AS source_id, 'legacy_purchase'::text AS source_type,
                   p.purchased_on, p.merchant
            FROM kitchen_purchase_lines l JOIN kitchen_purchases p ON p.id = l.purchase_id
            WHERE l.classification = 'ingredient'
              AND NOT EXISTS (SELECT 1 FROM kitchen_purchases r WHERE r.replaces_id = p.id)
              AND NOT EXISTS (SELECT 1 FROM kitchen_price_imports r WHERE r.replaces_purchase_id = p.id AND r.confirmed_at IS NOT NULL)
            UNION ALL
            SELECT l.id, l.ingredient_id, l.line_number, l.source_name, l.base_quantity,
                   l.line_total, l.base_unit, l.quantity, l.unit, l.package_count, l.package_quantity, l.package_unit, p.id, 'price_import'::text, p.purchased_on, p.merchant
            FROM kitchen_price_observations l JOIN kitchen_price_imports p ON p.id = l.price_import_id
            WHERE p.confirmed_at IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM kitchen_price_imports r WHERE r.replaces_id = p.id AND r.confirmed_at IS NOT NULL)
            """,
            "DROP VIEW kitchen_effective_prices"
  end
end
