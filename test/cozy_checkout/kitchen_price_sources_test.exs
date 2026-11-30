defmodule CozyCheckout.KitchenPriceSourcesTest do
  use CozyCheckout.DataCase, async: true
  import CozyCheckout.RecipeFixtures
  import CozyCheckout.ShoppingFixtures
  import CozyCheckout.PriceImportFixtures
  alias CozyCheckout.{KitchenCosts, QueryRecorder}
  alias CozyCheckout.KitchenCosts.{PriceImports, Reports}

  test "legacy and new amounts share weighted averaging and exact date boundaries, older days and estimates" do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    date = ~D[2026-11-30]

    {:ok, _} =
      KitchenCosts.confirm_purchase(%{
        merchant: "Legacy",
        purchased_on: date,
        total_paid: "30",
        lines: [
          %{
            line_number: 1,
            source_name: "Mléko",
            ingredient_id: ingredient.id,
            classification: "ingredient",
            quantity: "1",
            unit: "l",
            line_total: "30"
          }
        ]
      })

    simple = %{
      "package_count" => nil,
      "package_quantity" => nil,
      "package_unit" => nil,
      "unit" => "l",
      "quantity" => "1"
    }

    for {offset, total} <- [{-91, "12"}, {-90, "90"}, {-89, "60"}, {1, "999"}] do
      confirm_price(ingredient, Map.put(simple, "line_total", total), %{
        "purchased_on" => Date.to_iso8601(Date.add(date, offset))
      })
    end

    price = KitchenCosts.price_for(ingredient.id, date)
    assert Decimal.equal?(price.unit_price, "45")
    assert length(price.lines) == 2

    assert Enum.sort(Enum.map(price.lines, & &1.source_type)) == [
             "legacy_purchase",
             "price_import"
           ]

    summary = KitchenCosts.price_summaries([ingredient], date)[ingredient.id]

    for key <- [:unit_price, :quantity, :total],
        do: assert(Decimal.equal?(summary[key], price[key]))

    assert summary.source == price.source

    older = KitchenCosts.price_for(ingredient.id, Date.add(date, 92))
    assert older.source == "older_purchase"
    assert Decimal.equal?(older.unit_price, "999")
    assert KitchenCosts.price_for(ingredient.id, Date.add(date, -92)).source == "missing"

    {:ok, _} =
      KitchenCosts.create_manual_price(%{
        ingredient_id: ingredient.id,
        valid_from: Date.add(date, -100),
        unit_price: "20",
        note: "Datovaný odhad pro ověření cenového fallbacku"
      })

    assert KitchenCosts.price_for(ingredient.id, Date.add(date, -101)).source == "missing"
    assert KitchenCosts.price_for(ingredient.id, Date.add(date, -92)).source == "manual_estimate"
    assert KitchenCosts.price_for(ingredient.id, Date.add(date, -91)).source == "weighted_average"
  end

  test "many ingredient/date pairs use three bounded queries and preserve all source rows" do
    ingredients = for _ <- 1..25, do: ingredient_fixture(%{base_unit: "l"})
    Enum.each(ingredients, &confirm_price/1)
    pairs = for i <- ingredients, date <- [~D[2026-11-30], ~D[2026-12-01]], do: {i.id, date}
    {prices, many} = QueryRecorder.record(fn -> KitchenCosts.prices_for(pairs) end)
    {_, single} = QueryRecorder.record(fn -> KitchenCosts.prices_for([hd(pairs)]) end)
    assert length(many) == 3
    assert length(many) == length(single)
    assert map_size(prices) == 50

    for {id, date} = key <- pairs do
      assert prices[key] == KitchenCosts.price_for(id, date)
      assert length(prices[key].lines) == 1
    end

    assert {%{}, []} = QueryRecorder.record(fn -> KitchenCosts.prices_for([]) end)
  end

  test "recipe loads adult and child prices together and saved report survives corrections" do
    {ingredient, recipe} = shopping_recipe()
    {booking, _} = shopping_booking(recipe)

    doc =
      confirm_price(ingredient, %{
        "quantity" => "1",
        "unit" => "kg",
        "line_total" => "100",
        "package_count" => nil,
        "package_quantity" => nil,
        "package_unit" => nil
      })

    {costs, queries} =
      QueryRecorder.record(fn ->
        KitchenCosts.recipe_cost(recipe, ~D[2027-01-09], Decimal.new("0.5"))
      end)

    assert costs.adult.complete?
    assert costs.child.complete?
    assert length(queries) == 3
    {:ok, before} = Reports.generate(~D[2027-01-08], ~D[2027-01-10], booking.id)
    assert before["complete"]
    {:ok, saved} = Reports.save(before)
    {:ok, correction} = PriceImports.replace(doc.id)
    draft = PriceImports.get!(correction.id).draft
    draft = Map.update!(draft, "lines", fn [line] -> [Map.put(line, "line_total", "200")] end)
    assert {:ok, _} = PriceImports.confirm(correction.id, 1, draft)

    {result, queries} =
      QueryRecorder.record(fn -> Reports.generate(~D[2027-01-08], ~D[2027-01-10], booking.id) end)

    assert {:ok, after_edit} = result
    assert Decimal.equal?(after_edit["known_total"], Decimal.mult(before["known_total"], 2))

    price_queries =
      Enum.filter(queries, &(&1 =~ "kitchen_effective_prices" or &1 =~ "kitchen_manual_prices"))

    assert length(price_queries) == 2
    assert Reports.get!(saved.id).snapshot == before
  end
end
