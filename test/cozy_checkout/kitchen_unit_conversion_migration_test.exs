defmodule CozyCheckout.KitchenUnitConversionMigrationTest do
  use CozyCheckout.DataCase, async: false
  import CozyCheckout.RecipeFixtures
  import CozyCheckout.PriceImportFixtures
  alias CozyCheckout.Repo.Migrations.AddIngredientUnitConversions, as: Migration

  test "additive migration and down restore the view without changing historical quantities" do
    unless Code.ensure_loaded?(Migration) do
      Code.require_file(
        "../../priv/repo/migrations/20261201140000_add_ingredient_unit_conversions.exs",
        __DIR__
      )
    end

    ingredient = ingredient_fixture(%{base_unit: "l"})
    doc = confirm_price(ingredient)
    # Exercise DDL in an isolated schema and this test's rollback transaction.
    schema = "conversion_" <> String.replace(Ecto.UUID.generate(), "-", "")
    Repo.query!("CREATE SCHEMA #{schema}")

    for table <-
          ~w(kitchen_ingredients kitchen_purchases kitchen_purchase_lines kitchen_price_imports kitchen_price_observations) do
      Repo.query!("CREATE TABLE #{schema}.#{table} (LIKE public.#{table} INCLUDING ALL)")
      Repo.query!("INSERT INTO #{schema}.#{table} SELECT * FROM public.#{table}")
    end

    Repo.query!("ALTER TABLE #{schema}.kitchen_price_observations DROP COLUMN conversion")
    Repo.query!("SET LOCAL search_path TO #{schema}")
    Repo.query!("CREATE VIEW kitchen_effective_prices AS SELECT 1 AS placeholder")

    Ecto.Migration.Runner.run(
      Repo,
      Repo.config(),
      20_261_201_140_000,
      Migration,
      :forward,
      :up,
      :up,
      prefix: schema,
      log: false
    )

    assert %{rows: [[quantity, nil]]} =
             Repo.query!(
               "SELECT base_quantity, conversion FROM kitchen_effective_prices WHERE source_id = $1",
               [Ecto.UUID.dump!(doc.id)]
             )

    assert Decimal.equal?(quantity, Decimal.new("0.5"))

    Ecto.Migration.Runner.run(
      Repo,
      Repo.config(),
      20_261_201_140_000,
      Migration,
      :forward,
      :down,
      :down,
      prefix: schema,
      log: false
    )

    assert %{rows: [[quantity]]} =
             Repo.query!(
               "SELECT base_quantity FROM kitchen_effective_prices WHERE source_id = $1",
               [Ecto.UUID.dump!(doc.id)]
             )

    assert Decimal.equal?(quantity, Decimal.new("0.5"))

    assert %{rows: [[false]]} =
             Repo.query!(
               "SELECT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = $1 AND table_name = 'kitchen_effective_prices' AND column_name = 'conversion')",
               [schema]
             )

    Repo.query!("SET LOCAL search_path TO public")
  end
end
