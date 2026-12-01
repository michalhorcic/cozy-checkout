defmodule CozyCheckout.Repo.Migrations.AddIngredientUnitConversions do
  use Ecto.Migration

  def up do
    alter table(:kitchen_price_observations) do
      add :conversion, :map
    end

    create table(:kitchen_unit_conversion_rules, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :context_key, :text, null: false
      add :merchant_key, :text, null: false
      add :source_key, :text, null: false

      add :ingredient_id, references(:kitchen_ingredients, type: :uuid, on_delete: :restrict),
        null: false

      add :source_unit, :string, null: false
      add :target_unit, :string, null: false
      add :packaging_signature, :text, null: false
      add :kind, :string, null: false
      add :factor, :decimal, precision: 24, scale: 12, null: false
      add :proposal, :map, null: false
      add :lock_version, :integer, default: 1, null: false
      add :archived_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create unique_index(:kitchen_unit_conversion_rules, [:context_key],
             where: "archived_at IS NULL"
           )

    create index(:kitchen_unit_conversion_rules, [:merchant_key, :source_key])

    create constraint(:kitchen_unit_conversion_rules, :conversion_factor_positive,
             check: "factor > 0"
           )

    create constraint(:kitchen_unit_conversion_rules, :conversion_rule_units,
             check:
               "(kind = 'piece_weight' AND ((source_unit = 'ks' AND target_unit = 'kg') OR (source_unit = 'kg' AND target_unit = 'ks'))) OR (kind = 'density' AND ((source_unit = 'l' AND target_unit = 'kg') OR (source_unit = 'kg' AND target_unit = 'l')))"
           )

    execute "DROP VIEW kitchen_effective_prices"

    execute """
    CREATE VIEW kitchen_effective_prices AS
    SELECT l.id, l.ingredient_id, l.line_number, l.source_name, l.base_quantity,
       l.line_total, l.base_unit, l.quantity, l.unit, l.package_count, l.package_quantity, l.package_unit, p.id AS source_id, 'legacy_purchase'::text AS source_type,
       p.purchased_on, p.merchant, NULL::jsonb AS conversion
    FROM kitchen_purchase_lines l JOIN kitchen_purchases p ON p.id = l.purchase_id
    WHERE l.classification = 'ingredient'
    AND NOT EXISTS (SELECT 1 FROM kitchen_purchases r WHERE r.replaces_id = p.id)
    AND NOT EXISTS (SELECT 1 FROM kitchen_price_imports r WHERE r.replaces_purchase_id = p.id AND r.confirmed_at IS NOT NULL)
    UNION ALL
    SELECT l.id, l.ingredient_id, l.line_number, l.source_name, l.base_quantity,
       l.line_total, l.base_unit, l.quantity, l.unit, l.package_count, l.package_quantity, l.package_unit, p.id, 'price_import'::text, p.purchased_on, p.merchant, l.conversion
    FROM kitchen_price_observations l JOIN kitchen_price_imports p ON p.id = l.price_import_id
    WHERE p.confirmed_at IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM kitchen_price_imports r WHERE r.replaces_id = p.id AND r.confirmed_at IS NOT NULL)
    """
  end

  def down do
    execute "DROP VIEW kitchen_effective_prices"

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
    """

    drop table(:kitchen_unit_conversion_rules)

    alter table(:kitchen_price_observations) do
      remove :conversion
    end
  end
end
