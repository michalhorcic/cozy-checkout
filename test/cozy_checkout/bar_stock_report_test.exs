defmodule CozyCheckout.BarStockReportTest do
  use CozyCheckout.DataCase, async: true
  alias CozyCheckout.{Catalog.Product, Catalog.Pricelist, Inventory, Repo}
  alias CozyCheckout.Inventory.BarStockMovement

  test "separates manko, waste and surplus without offsetting and excludes restocks and reversals" do
    product = product("Beer", "ml")
    price(product, [%{"unit_amount" => 500, "price" => 60}])
    movement(product, "sale", "-5000")
    movement(product, "sale_reversal", "1000")
    movement(product, "count_adjustment", "-1000")
    movement(product, "count_adjustment", "500")
    movement(product, "waste", "-500")
    movement(product, "restock", "10000")
    movement(product, "opening", "2000")
    movement(product, "waste", "500")

    report = Inventory.get_bar_stock_variance_report()
    [row] = report.rows
    assert Decimal.equal?(row.sold, 4)
    assert Decimal.equal?(row.count_loss, 1)
    assert Decimal.equal?(row.waste, "0.5")
    assert Decimal.equal?(row.loss, "1.5")
    assert Decimal.equal?(row.surplus, "0.5")
    assert Decimal.equal?(row.balance, -1)
    assert Decimal.equal?(row.loss_value, 180)
    assert Decimal.equal?(row.surplus_value, 60)
    assert Decimal.equal?(report.totals.balance_value, -120)
    assert row.recomputed_count == 3
  end

  test "new valuations remain immutable after ceník and portion changes" do
    product = product("Wine", "ml")

    pricelist =
      price(product, [
        %{"unit_amount" => 100, "price" => 40},
        %{"unit_amount" => 200, "price" => 70}
      ])

    assert {:ok, _} = Inventory.update_bar_reference_amount(product.id, "200")
    assert {:ok, _} = Inventory.count_bar_stock(product.id, "1")
    [first] = Inventory.list_recent_bar_stock_movements()
    assert first.valuation_status == "priced"
    assert Decimal.equal?(first.valuation_amount, 200)
    assert Decimal.equal?(first.valuation_price, 70)

    pricelist
    |> Ecto.Changeset.change(price_tiers: [%{"unit_amount" => 100, "price" => 90}])
    |> Repo.update!()

    assert {:ok, _} = Inventory.update_bar_reference_amount(product.id, "100")
    assert {:ok, _} = Inventory.record_bar_stock_waste(product.id, "0.1", "spillage")
    [row] = Inventory.get_bar_stock_variance_report().rows
    assert Decimal.equal?(row.surplus_value, 350)
    assert Decimal.equal?(row.waste_value, 90)

    assert {:error, :no_reference_price} =
             Inventory.update_bar_reference_amount(product.id, "500")
  end

  test "missing prices remain unpriced even when a price is added later" do
    product = product("No price", "pcs")
    assert {:ok, _} = Inventory.count_bar_stock(product.id, "3")
    price(product, [], "25")
    [row] = Inventory.get_bar_stock_variance_report().rows
    assert row.unpriced_count == 1
    assert Decimal.equal?(row.surplus, 3)
    assert Decimal.equal?(row.surplus_value, 0)
  end

  test "a zero priced tier is valued and is not reported as missing" do
    product = product("Free tasting", "ml")
    price(product, [%{"unit_amount" => 50, "price" => 0}])
    assert {:ok, _} = Inventory.count_bar_stock(product.id, "0.1")
    [row] = Inventory.get_bar_stock_variance_report().rows
    assert row.unpriced_count == 0
    assert row.recomputed_count == 0
    assert Decimal.equal?(row.surplus_value, 0)
    assert Decimal.equal?(row.surplus, "0.1")
  end

  test "historical prices follow movement dates, inclusive end date includes microseconds, empty months are filled" do
    product = product("History", "pcs")

    price(product, [], "10", ~D[2026-01-01], ~D[2026-01-31])
    |> Ecto.Changeset.change(active: false)
    |> Repo.update!()

    price(product, [], "30", ~D[2026-03-01])
    movement(product, "count_adjustment", "2", ~U[2026-01-31 23:59:59.999999Z])
    movement(product, "count_adjustment", "-1", ~U[2026-03-31 23:59:59.999999Z])
    movement(product, "count_adjustment", "99", ~U[2026-04-01 00:00:00.000000Z])

    report =
      Inventory.get_bar_stock_variance_report(%{
        start_date: ~D[2026-01-01],
        end_date: ~D[2026-03-31]
      })

    [jan, feb, mar] = report.timeline
    assert Decimal.equal?(jan.surplus_value, 20)
    assert Decimal.equal?(feb.loss_value, 0)
    assert Decimal.equal?(mar.loss_value, 30)
    assert Decimal.equal?(report.totals.balance_value, -10)
    [row] = report.rows
    assert row.recomputed_count == 2
    assert Enum.count(Inventory.list_recent_bar_stock_movements(%{end_date: ~D[2026-03-31]})) == 2
  end

  test "category and exact product drilldown are independent of matching names" do
    category = Repo.insert!(%CozyCheckout.Catalog.Category{name: "Drinks"})
    first = product("Same name", "pcs", category.id)
    second = product("Same name", "pcs")
    movement(first, "count_adjustment", "2")
    movement(second, "count_adjustment", "8")

    report =
      Inventory.get_bar_stock_variance_report(%{
        category_id: category.id,
        product_id: first.id,
        period: "week"
      })

    assert [row] = report.rows
    assert row.product.id == first.id
    assert Decimal.equal?(hd(report.timeline).surplus, 2)
    assert Inventory.count_bar_stock_movements(%{product_id: first.id}) == 1
    assert [movement] = Inventory.list_recent_bar_stock_movements(%{product_id: first.id})
    assert movement.product_id == first.id
  end

  test "report uses three SELECTs regardless of product and movement count" do
    product("First", "pcs")
    assert select_count(fn -> Inventory.get_bar_stock_variance_report() end) == 3

    for n <- 1..12 do
      p = product("Extra #{n}", "pcs")
      movement(p, "count_adjustment", "1")
      price(p, [], "20")
    end

    assert select_count(fn -> Inventory.get_bar_stock_variance_report() end) == 3
  end

  defp product(name, unit, category_id \\ nil) do
    Repo.insert!(
      Product.changeset(%Product{}, %{
        name: name,
        unit: unit,
        category_id: category_id,
        track_bar_stock: true
      })
    )
  end

  defp price(product, tiers, value \\ nil, from \\ ~D[2020-01-01], to \\ nil) do
    Repo.insert!(
      Pricelist.changeset(%Pricelist{}, %{
        product_id: product.id,
        price: value,
        price_tiers: tiers,
        vat_rate: 21,
        valid_from: from,
        valid_to: to
      })
    )
  end

  defp movement(product, type, quantity, date \\ DateTime.utc_now()) do
    Repo.insert!(%BarStockMovement{
      product_id: product.id,
      movement_type: type,
      quantity: Decimal.new(quantity),
      inserted_at: date
    })
  end

  defp select_count(fun) do
    table = :ets.new(:bar_report_selects, [:public, :bag])
    handler = {__MODULE__, make_ref()}
    caller = self()

    :telemetry.attach(
      handler,
      [:cozy_checkout, :repo, :query],
      fn _, _, metadata, _ ->
        if self() == caller and String.starts_with?(metadata.query, "SELECT"),
          do: :ets.insert(table, {make_ref(), metadata.query})
      end,
      nil
    )

    try do
      fun.()
      :ets.info(table, :size)
    after
      :telemetry.detach(handler)
      :ets.delete(table)
    end
  end
end
