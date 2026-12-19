defmodule CozyCheckoutWeb.StatisticsLiveTest do
  use CozyCheckoutWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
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

  test "compact filters expose their selection and update all four charts", %{conn: conn} do
    {:ok, view, html} = live(conn, "/admin/statistics")
    assert html =~ "Statistiky prodeje"
    assert has_element?(view, "#statistics-timeline-chart", "Vývoj tržeb objednávek")
    assert has_element?(view, "#statistics-more-filters:not([open])")
    assert has_element?(view, "#statistics-filter-summary", "Zaplacené, Otevřené")

    for id <- ~w(category revenue quantity) do
      assert has_element?(view, "#statistics-#{id}-chart", "Pro zvolené filtry")
    end

    view |> form("#statistics-period", preset: "custom") |> render_change()
    assert has_element?(view, "#statistics-more-filters[open]")

    view
    |> form("#statistics-dates", date_from: "2026-01-01", date_to: "2026-01-31")
    |> render_submit()

    assert has_element?(view, "#statistics-period", "01. 01. 2026 – 31. 01. 2026")
    assert has_element?(view, "#statistics-timeline-chart", "31. 01. 2026")

    view
    |> form("#statistics-status", status: %{paid: "true", open: "false", partially_paid: "false"})
    |> render_change()

    assert has_element?(view, "#statistics-filter-summary", "Zaplacené · Všechny typy")
    view |> form("#statistics-service", service_filter: "service") |> render_change()
    assert has_element?(view, "#statistics-filter-summary", "Pouze servisní")

    view
    |> form("#statistics-status",
      status: %{paid: "false", open: "false", partially_paid: "false"}
    )
    |> render_change()

    assert has_element?(view, "#statistics-filter-summary", "Všechny stavy")

    view |> element("#download-statistics-csv") |> render_click()
    assert_push_event(view, "download_csv", %{content: csv})
    assert csv =~ "\"Category\";\"Product\""
  end

  test "charts and CSV follow the service filter and include sold products", %{conn: conn} do
    alias CozyCheckout.{Catalog, Sales}
    {:ok, category} = Catalog.create_category(%{name: "Nápoje"})
    {:ok, product} = Catalog.create_product(%{name: "Čaj", category_id: category.id, unit: "pcs"})

    {:ok, _} =
      Catalog.create_pricelist(%{
        product_id: product.id,
        price: "25",
        vat_rate: "0",
        valid_from: Date.utc_today()
      })

    order = CozyCheckout.SalesFixtures.order_fixture()

    {:ok, _} =
      Sales.create_order_item(%{
        "order_id" => order.id,
        "product_id" => product.id,
        "quantity" => 2
      })

    {:ok, _} = Sales.recalculate_order_total(order)

    {:ok, view, _} = live(conn, "/admin/statistics")
    assert has_element?(view, "#statistics-category-chart", "Nápoje")
    assert has_element?(view, "#statistics-category-chart-pie[role=img]")
    assert has_element?(view, "#statistics-category-chart-legend", "100,0 %")
    assert has_element?(view, "#statistics-revenue-chart", "Čaj")
    assert has_element?(view, "#statistics-quantity-chart", "Čaj")
    assert has_element?(view, "#statistics-timeline-chart", "50.00 CZK")
    view |> element("#download-statistics-csv") |> render_click()
    assert_push_event(view, "download_csv", %{content: csv})
    assert csv =~ "Čaj"
    assert csv =~ "\"pcs\""

    view |> form("#statistics-service", service_filter: "service") |> render_change()
    refute has_element?(view, "#statistics-revenue-chart", "Čaj")
    assert has_element?(view, "#statistics-revenue-chart", "Pro zvolené filtry")
    assert has_element?(view, "#statistics-timeline-chart", "0.00 CZK")
  end
end
