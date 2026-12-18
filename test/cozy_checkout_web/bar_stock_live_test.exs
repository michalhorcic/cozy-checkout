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
    [disclosure] = html |> LazyHTML.from_fragment() |> LazyHTML.query("#bar-add-product")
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
