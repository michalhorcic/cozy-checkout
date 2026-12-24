defmodule CozyCheckout.Repo.Migrations.AddBarVarianceValuation do
  use Ecto.Migration

  def change do
    alter table(:products) do
      add :bar_reference_amount, :decimal, precision: 18, scale: 6
    end

    alter table(:bar_stock_movements) do
      add :valuation_status, :string
      add :valuation_price, :decimal, precision: 18, scale: 6
      add :valuation_amount, :decimal, precision: 18, scale: 6
    end

    create constraint(:products, :positive_bar_reference_amount,
             check: "bar_reference_amount IS NULL OR bar_reference_amount > 0"
           )

    create constraint(:bar_stock_movements, :valid_bar_valuation,
             check:
               "valuation_status IS NULL OR (valuation_status = 'unpriced' AND valuation_price IS NULL AND valuation_amount IS NULL) OR (valuation_status = 'priced' AND valuation_price IS NOT NULL AND valuation_price >= 0 AND valuation_amount IS NOT NULL AND valuation_amount > 0)"
           )
  end
end
