defmodule CozyCheckoutWeb.KitchenCostPricesLiveTest do
  use CozyCheckoutWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  import CozyCheckout.RecipeFixtures
  import CozyCheckout.PriceImportFixtures
  alias CozyCheckout.{KitchenCosts, QueryRecorder}
  alias CozyCheckout.KitchenCosts.{PriceImports, PriceTrend}
  alias CozyCheckoutWeb.AdminAuth

  setup %{conn: conn} do
    previous = Application.get_env(:cozy_checkout, :admin_pin_hash)
    Application.put_env(:cozy_checkout, :admin_pin_hash, AdminAuth.hash_pin("482731"))

    on_exit(fn ->
      if previous,
        do: Application.put_env(:cozy_checkout, :admin_pin_hash, previous),
        else: Application.delete_env(:cozy_checkout, :admin_pin_hash)
    end)

    {:ok,
     conn:
       Plug.Test.init_test_session(conn, %{AdminAuth.session_key() => System.system_time(:second)})}
  end

  test "initial overview uses at most four queries, including a catalogue with many missing prices",
       %{conn: conn} do
    {{:ok, view, _}, queries} =
      QueryRecorder.record(fn -> live(conn, "/admin/kitchen-costs/prices") end)

    assert has_element?(view, "#ingredient-cost-prices")
    assert length(queries) in 1..4
  end

  test "category and search combine without SQL; opening a history preserves filters and does not reload prices",
       %{conn: conn} do
    selected =
      ingredient_fixture(%{name: "Červená snídaňová test ceny", category: "Test snídaně"})

    same_category =
      ingredient_fixture(%{name: "Jiná snídaňová test ceny", category: "Test snídaně"})

    other_category =
      ingredient_fixture(%{name: "Červená jiná test ceny", category: "Test ostatní"})

    {:ok, _} =
      KitchenCosts.confirm_purchase(%{
        merchant: "Filtr cen",
        purchased_on: Date.utc_today(),
        total_paid: "100",
        lines: [
          %{
            line_number: 1,
            source_name: "Surovina",
            classification: "ingredient",
            ingredient_id: selected.id,
            quantity: "1",
            unit: "kg",
            line_total: "100"
          }
        ]
      })

    {:ok, view, _} = live(conn, "/admin/kitchen-costs/prices")

    {_, queries} =
      QueryRecorder.record(
        fn ->
          view
          |> form("#cost-price-search", search: "cervena", category: "Test snídaně")
          |> render_change()
        end,
        view.pid
      )

    assert queries == []
    assert has_element?(view, "#price-#{selected.id}")
    refute has_element?(view, "#price-#{same_category.id}")
    refute has_element?(view, "#price-#{other_category.id}")

    {_, queries} =
      QueryRecorder.record(
        fn -> view |> element("#price-#{selected.id} a") |> render_click() end,
        view.pid
      )

    # The unified price projection includes source headers without a separate purchase preload.
    assert [query] = queries
    assert query =~ "kitchen_effective_prices"
    assert has_element?(view, "#ingredient-price-chart [data-average-line]")
    assert has_element?(view, "#ingredient-price-chart [data-purchase-point]")
    assert has_element?(view, "#ingredient-price-chart [data-chart-surface][tabindex='0']")
    refute Enum.any?(queries, &String.contains?(&1, "kitchen_manual_prices"))
    refute Enum.any?(queries, &String.contains?(&1, "kitchen_ingredients"))
    assert has_element?(view, "#ingredient-price-history", selected.name)
    assert has_element?(view, "#cost-price-category option[value='Test snídaně'][selected]")
    assert has_element?(view, "input[name='search'][value='cervena']")
    view |> form("#cost-price-search", search: "", category: "Test snídaně") |> render_change()
    assert has_element?(view, "#price-#{same_category.id}")
    refute has_element?(view, "#price-#{other_category.id}")
    view |> form("#cost-price-search", search: "", category: "") |> render_change()
    assert has_element?(view, "#price-#{other_category.id}")
  end

  test "saving a manual price refreshes the selected row without loading the whole catalogue", %{
    conn: conn
  } do
    ingredient = ingredient_fixture(%{category: "Test ruční ceny"})
    other = ingredient_fixture(%{category: "Test ruční ceny"})

    {:ok, view, _} =
      live(
        conn,
        "/admin/kitchen-costs/prices?#{URI.encode_query(%{ingredient: ingredient.id, category: ingredient.category.name})}"
      )

    assert has_element?(view, "#price-#{ingredient.id}", "Chybí cena")

    {_, queries} =
      QueryRecorder.record(
        fn ->
          view
          |> form("#manual-price-form",
            price: %{
              valid_from: Date.to_iso8601(Date.utc_today()),
              unit_price: "123.45",
              note: "Test odhadu"
            }
          )
          |> render_submit()
        end,
        view.pid
      )

    # Only the explicit FOR SHARE lookup needed to save the estimate reads an ingredient.
    assert Enum.count(queries, &String.contains?(&1, "FROM \"kitchen_ingredients\"")) == 1
    assert has_element?(view, "#price-#{ingredient.id}", "Ruční odhad")
    assert has_element?(view, "#price-#{ingredient.id}", "123.45 CZK")
    assert has_element?(view, "#price-#{other.id}", "Chybí cena")
    assert has_element?(view, "#cost-price-category option[value='Test ruční ceny'][selected]")
  end

  test "the chart combines legacy and corrected import sources without more SQL", %{conn: conn} do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    today = Date.utc_today()

    {:ok, _} =
      KitchenCosts.confirm_purchase(%{
        merchant: "Starší obchod",
        purchased_on: today,
        total_paid: "100",
        lines: [
          %{
            line_number: 1,
            source_name: "Mléko",
            classification: "ingredient",
            ingredient_id: ingredient.id,
            quantity: "1",
            unit: "l",
            line_total: "100"
          }
        ]
      })

    original = confirm_price(ingredient, %{}, %{"purchased_on" => Date.to_iso8601(today)})
    {:ok, correction} = PriceImports.replace(original.id)

    draft =
      PriceImports.get!(correction.id).draft
      |> Map.update!("lines", fn [row] -> [Map.put(row, "line_total", "50")] end)

    {:ok, _} = PriceImports.confirm(correction.id, correction.revision, draft)
    history = KitchenCosts.price_history(ingredient.id)
    chart = PriceTrend.build(history, today)
    current = List.last(chart.samples)
    assert length(current.purchase.lines) == 2
    assert Decimal.equal?(current.purchase.total, "150")
    assert Decimal.equal?(current.average, "100")

    {:ok, view, _} = live(conn, "/admin/kitchen-costs/prices")

    {_, queries} =
      QueryRecorder.record(
        fn -> view |> element("#price-#{ingredient.id} a") |> render_click() end,
        view.pid
      )

    assert length(queries) == 1
    assert has_element?(view, "#price-trend-#{ingredient.id}[phx-hook='IngredientPriceChart']")
    assert has_element?(view, "[data-average-line]")
    assert has_element?(view, "[data-purchase-point]")
    assert render(view) =~ "Vážený průměr za 90 dní"
    assert render(view) =~ "Starší obchod"
  end
end
