defmodule CozyCheckoutWeb.BarStockLiveTest do
  use CozyCheckoutWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias CozyCheckout.{Catalog.Product, Inventory, Repo}
  alias CozyCheckoutWeb.AdminAuth

  setup %{conn: conn} do
    previous_pin = Application.get_env(:cozy_checkout, :admin_pin_hash)
    Application.put_env(:cozy_checkout, :admin_pin_hash, AdminAuth.hash_pin("482731"))

    on_exit(fn ->
      if previous_pin,
        do: Application.put_env(:cozy_checkout, :admin_pin_hash, previous_pin),
        else: Application.delete_env(:cozy_checkout, :admin_pin_hash)
    end)

    product = Repo.insert!(Product.changeset(%Product{}, %{name: "Limonáda", unit: "pcs"}))

    {:ok, _} =
      Inventory.add_product_to_bar(product.id, %{"initial_quantity" => "10", "threshold" => "2"})

    conn = init_test_session(conn, %{AdminAuth.session_key() => System.system_time(:second)})
    {:ok, conn: conn, product: product}
  end

  test "variance report shows surplus, changes chart basis and drills into exact product movements",
       %{conn: conn, product: product} do
    Repo.insert!(
      CozyCheckout.Catalog.Pricelist.changeset(%CozyCheckout.Catalog.Pricelist{}, %{
        product_id: product.id,
        price: "50",
        vat_rate: 21,
        valid_from: ~D[2020-01-01]
      })
    )

    assert {:ok, _} = Inventory.count_bar_stock(product.id, "12")
    assert {:ok, _} = Inventory.record_bar_stock_waste(product.id, "1", "breakage")
    {:ok, view, _} = live(conn, "/admin/bar-stock")
    view |> element("#bar-mode-loss_summary") |> render_click()
    assert has_element?(view, "#bar-loss-summary", "Přehled ztrát a přebytků")

    assert has_element?(
             view,
             "#bar-variance-totals",
             CozyCheckoutWeb.CurrencyHelper.format_currency(Decimal.new(100))
           )

    assert has_element?(
             view,
             "#bar-variance-totals",
             CozyCheckoutWeb.CurrencyHelper.format_currency(Decimal.new(50))
           )

    assert has_element?(view, "#bar-variance-timeline", "přebytky")

    view
    |> element("#bar-variance-#{product.id} button[phx-click='variance_product']")
    |> render_click()

    view |> form("#bar-chart-options", %{period: "week", basis: "quantity"}) |> render_change()
    assert has_element?(view, "#bar-chart-options option[value='quantity'][selected]")
    assert has_element?(view, "#bar-variance-timeline", "ks")
    view |> element("button[phx-click='variance_movements']") |> render_click()
    assert has_element?(view, "#bar-movement-product-filter", product.name)
    assert has_element?(view, "#bar-movements", "uložená cena")
    view |> element("button[phx-click='clear_movement_filter']") |> render_click()
    refute has_element?(view, "#bar-movement-product-filter")
  end

  test "one searchable category filter applies to every tab and can be cleared", %{
    conn: conn,
    product: product
  } do
    category =
      Repo.insert!(
        CozyCheckout.Catalog.Category.changeset(%CozyCheckout.Catalog.Category{}, %{
          name: "Nápoje"
        })
      )

    product |> Product.changeset(%{category_id: category.id}) |> Repo.update!()
    other = Repo.insert!(Product.changeset(%Product{}, %{name: "Sušenky", unit: "pcs"}))

    {:ok, _} =
      Inventory.add_product_to_bar(other.id, %{"initial_quantity" => "5", "threshold" => "0"})

    {:ok, view, _} = live(conn, "/admin/bar-stock")
    assert has_element?(view, "#bar-stock-item-#{other.id}")

    view
    |> element("#bar_category_category_id-search")
    |> render_change(%{"category_search" => %{"0" => "Nápo"}})

    view |> element("#bar_category_category_id-option-#{category.id}") |> render_click()

    for mode <- ["restock", "count", "loss_summary", "movements"] do
      view |> element("#bar-mode-#{mode}") |> render_click()
      assert has_element?(view, "#bar_category_category_id-search[value='Nápoje']")

      panel =
        if mode in ["restock", "count"],
          do: "#bar-stock-items",
          else: if(mode == "loss_summary", do: "#bar-loss-summary", else: "#bar-movements")

      assert has_element?(view, panel, "Limonáda")
      refute has_element?(view, panel, "Sušenky")
    end

    view |> element("button[phx-click=clear_movement_filter]") |> render_click()
    refute has_element?(view, "#bar-movements", "Sušenky")
    view |> element("#bar_category_category_id-search") |> render_focus()
    view |> element("#bar_category_category_id-option-") |> render_click()
    assert has_element?(view, "#bar-movements", "Sušenky")
    view |> element("#bar-mode-restock") |> render_click()
    assert has_element?(view, "#bar-stock-item-#{other.id}")
  end

  test "movement history displays Prague time across summer time transitions", %{
    conn: conn,
    product: product
  } do
    examples = [
      {~U[2026-01-15 23:30:00.000000Z], "16.01. 2026 00:30"},
      {~U[2026-07-15 23:30:00.000000Z], "16.07. 2026 01:30"},
      {~U[2026-03-29 00:30:00.000000Z], "29.03. 2026 01:30"},
      {~U[2026-03-29 01:30:00.000000Z], "29.03. 2026 03:30"},
      {~U[2026-10-25 00:30:00.000000Z], "25.10. 2026 02:30"},
      {~U[2026-10-25 01:30:00.000000Z], "25.10. 2026 02:30"}
    ]

    for {utc, _local} <- examples do
      Repo.insert!(%Inventory.BarStockMovement{
        product_id: product.id,
        quantity: Decimal.new(1),
        movement_type: "restock",
        inserted_at: utc,
        updated_at: utc
      })
    end

    {:ok, view, _} = live(conn, "/admin/bar-stock")
    view |> element("#bar-mode-movements") |> render_click()

    view
    |> form("#bar-movement-filter", %{start_date: "2026-01-01", end_date: "2026-12-31"})
    |> render_submit()

    for {utc, local} <- examples do
      assert has_element?(view, "#bar-movements td[data-label=Kdy]", local)

      assert Repo.get_by!(Inventory.BarStockMovement, product_id: product.id, inserted_at: utc).inserted_at ==
               utc
    end
  end

  test "inline receipts add quantities and clear only the saved entry", %{
    conn: conn,
    product: product
  } do
    other = Repo.insert!(Product.changeset(%Product{}, %{name: "Voda", unit: "pcs"}))

    {:ok, _} =
      Inventory.add_product_to_bar(other.id, %{"initial_quantity" => "5", "threshold" => "0"})

    {:ok, view, html} = live(conn, "/admin/bar-stock")
    assert html =~ "Barový sklad"
    assert has_element?(view, "#bar-entry-#{product.id}-restock-0 input[min='1'][step='1']")
    assert has_element?(view, "#bar-mode-restock[aria-pressed=true]")
    assert has_element?(view, "#bar-mode-count[aria-pressed=false]")
    refute has_element?(view, "#bar-add-product[open]")
    assert has_element?(view, "#bar-options-#{product.id}[hidden]")
    assert has_element?(view, "#bar-stock-item-#{product.id}", "ks")

    view |> form("#bar-entry-#{product.id}-restock-0", %{quantity: "3"}) |> render_submit()

    assert Decimal.equal?(Inventory.get_bar_stock_level(product.id), 13)
    assert has_element?(view, "#bar-entry-#{product.id}-restock-1")

    assert has_element?(
             view,
             "#bar-entry-#{product.id}-restock-1 input[name=quantity]:not([value])"
           )

    assert render(view) =~ "Zásoba baru doplněna"
    assert has_element?(view, "#bar-entry-#{other.id}-restock-0")
    assert Decimal.equal?(Inventory.get_bar_stock_level(other.id), 5)
  end

  test "product setup preserves native disclosure state while searching and adding a product", %{
    conn: conn
  } do
    product = Repo.insert!(Product.changeset(%Product{}, %{name: "Tonic", unit: "pcs"}))
    {:ok, view, html} = live(conn, "/admin/bar-stock")

    # LiveViewTest does not apply browser patches, so also guard the client command
    # that preserves the user's open/closed choice without ignoring form updates.
    disclosure = html |> LazyHTML.from_fragment() |> LazyHTML.query("#bar-add-product")
    [mounted] = LazyHTML.attribute(disclosure, "phx-mounted")
    assert Jason.decode!(mounted) == [["ignore_attrs", %{"attrs" => ["open"]}]]
    assert LazyHTML.attribute(disclosure, "phx-update") == []
    refute has_element?(view, "#bar-add-product[open]")

    view |> form("#bar-stock-search-form", %{search: "Ton"}) |> render_change()
    assert has_element?(view, "#bar-add-product button[phx-value-id='#{product.id}']")

    view |> form("#bar-stock-search-form", %{search: "missing product"}) |> render_change()
    assert has_element?(view, "#bar-add-product", "Žádné produkty")

    view |> element("#bar-add-product button[phx-click=clear_product_search]") |> render_click()
    assert has_element?(view, "#bar-stock-product-search[value='']")

    view |> form("#bar-stock-search-form", %{search: "Tonic"}) |> render_change()
    view |> element("#bar-add-product button[phx-value-id='#{product.id}']") |> render_click()
    assert has_element?(view, "#bar-stock-add-form")

    view |> element("#bar-add-product button[phx-click=clear_product]") |> render_click()
    refute has_element?(view, "#bar-stock-add-form")

    view |> form("#bar-stock-search-form", %{search: "Tonic"}) |> render_change()
    view |> element("#bar-add-product button[phx-value-id='#{product.id}']") |> render_click()

    view
    |> form("#bar-stock-add-form", %{
      bar_stock: %{initial_quantity: "6", threshold: "2"}
    })
    |> render_submit()

    assert has_element?(view, "#bar-stock-item-#{product.id}", "Tonic")
    refute has_element?(view, "#bar-stock-add-form")
    assert Decimal.equal?(Inventory.get_bar_stock_level(product.id), 6)
    assert Decimal.equal?(Repo.get!(Product, product.id).bar_stock_threshold, 2)
  end

  test "inventory sets the actual amount including zero and reports differences in Czech", %{
    conn: conn,
    product: product
  } do
    {:ok, view, _} = live(conn, "/admin/bar-stock")
    view |> element("#bar-mode-count") |> render_click()
    assert has_element?(view, "#bar-mode-count[aria-pressed=true]")
    assert has_element?(view, "#bar-mode-restock[aria-pressed=false]")

    assert has_element?(
             view,
             "#bar-entry-#{product.id}-count-0 input[name=quantity][min='0']:not([value])"
           )

    view |> form("#bar-entry-#{product.id}-count-0", %{quantity: "4"}) |> render_submit()
    assert Decimal.equal?(Inventory.get_bar_stock_level(product.id), 4)
    assert render(view) =~ "Inventura uložena: chybí"

    view |> form("#bar-entry-#{product.id}-count-1", %{quantity: "0"}) |> render_submit()
    assert Decimal.equal?(Inventory.get_bar_stock_level(product.id), 0)
    assert has_element?(view, "#bar-stock-item-#{product.id}", "Není skladem")

    view |> element("#bar-mode-restock") |> render_click()
    assert has_element?(view, "#bar-mode-restock[aria-pressed=true]")
    assert has_element?(view, "#bar-mode-count[aria-pressed=false]")
  end

  test "volume entries use litres and allow decimal amounts", %{conn: conn} do
    product = Repo.insert!(Product.changeset(%Product{}, %{name: "Víno", unit: "ml"}))

    {:ok, _} =
      Inventory.add_product_to_bar(product.id, %{"initial_quantity" => "2.5", "threshold" => "0"})

    {:ok, view, _} = live(conn, "/admin/bar-stock")
    assert has_element?(view, "#bar-stock-item-#{product.id}", "2,50 L")

    assert has_element?(
             view,
             "#bar-entry-#{product.id}-restock-0 input[step='0.01'][placeholder=L]"
           )

    view |> form("#bar-entry-#{product.id}-restock-0", %{quantity: "0.25"}) |> render_submit()
    assert Decimal.equal?(Inventory.get_bar_stock_level(product.id), 2750)
    view |> element("#bar-mode-count") |> render_click()
    view |> form("#bar-entry-#{product.id}-count-1", %{quantity: "2.25"}) |> render_submit()
    assert Decimal.equal?(Inventory.get_bar_stock_level(product.id), 2250)
    assert render(view) =~ "Inventura uložena: chybí 0,50 L"
  end

  test "reports have separate panels, preserve filters and leave product setup last", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/admin/bar-stock")
    assert has_element?(view, "#bar-stock-items")
    refute has_element?(view, "#bar-loss-summary")
    refute has_element?(view, "#bar-movements")
    assert has_element?(view, "#bar-stock-items + #bar-add-product")

    view |> element("#bar-mode-loss_summary") |> render_click()
    assert has_element?(view, "#bar-loss-summary")
    refute has_element?(view, "#bar-stock-items")
    assert has_element?(view, "#bar-loss-summary + #bar-add-product")

    view |> element("#bar-mode-movements") |> render_click()
    assert has_element?(view, "#bar-movements")
    refute has_element?(view, "#bar-loss-summary")
    assert has_element?(view, "#bar-movements + #bar-add-product")
    view |> form("#bar-movement-filter", %{search: "Limonáda"}) |> render_submit()
    assert has_element?(view, "#bar-movements", "Limonáda")

    view |> element("#bar-mode-count") |> render_click()
    assert has_element?(view, "#bar-stock-items")
    refute has_element?(view, "#bar-movements")
    view |> element("#bar-mode-movements") |> render_click()
    assert has_element?(view, "#movement-search[value='Limonáda']")
  end

  test "invalid receipt keeps entry and stock; losses show Czech reasons", %{
    conn: conn,
    product: product
  } do
    {:ok, view, _} = live(conn, "/admin/bar-stock")
    view |> form("#bar-entry-#{product.id}-restock-0", %{quantity: "1.5"}) |> render_submit()
    assert Decimal.equal?(Inventory.get_bar_stock_level(product.id), 10)
    assert has_element?(view, "#bar-entry-#{product.id}-restock-0")
    assert render(view) =~ "Zadej platné kladné množství"

    view
    |> form("#bar-loss-#{product.id}", %{quantity: "1", reason: "breakage"})
    |> render_submit()

    assert Decimal.equal?(Inventory.get_bar_stock_level(product.id), 9)
    assert render(view) =~ "Rozbití"
    refute render(view) =~ "Loss recorded during service"
  end
end
