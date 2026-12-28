defmodule CozyCheckoutWeb.ShoppingLiveTest do
  use CozyCheckoutWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  import CozyCheckout.MenuFixtures
  import CozyCheckout.RecipeFixtures, only: [ingredient_category_fixture: 1]
  import CozyCheckout.ShoppingFixtures
  alias CozyCheckout.Recipes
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

  defp path(booking \\ "") do
    "/admin/kitchen-shopping?" <>
      URI.encode_query(%{from: "2027-01-08", to: "2027-01-10", booking: booking})
  end

  defp link_href(element) do
    [href] = element |> render() |> LazyHTML.from_fragment() |> LazyHTML.attribute("href")
    href
  end

  # Inspect the compatibility HTML snapshot using the same parameters as the PDF link.
  # The PDF endpoint and its actual contents are covered by ShoppingPrintControllerTest.
  defp print_snapshot(conn, url), do: live(conn, String.replace(url, "/pdf?", "/print?"))

  test "menu shopping accepts counts and keeps them in printing and refresh", %{conn: conn} do
    {ingredient, recipe} = shopping_recipe()
    variant = shopping_variant(recipe)
    {:ok, overview, _} = live(conn, "/admin/meal-planner/variants")
    assert has_element?(overview, "#menu-shopping-#{variant.id}")

    url =
      "/admin/kitchen-shopping?" <>
        URI.encode_query(%{variant: variant.id, adults: 10, children: 5})

    {:ok, view, _} = live(conn, url)
    assert has_element?(view, "#shopping-buy-#{ingredient.id}", "14 kg")
    assert has_element?(view, "#range_adults[value='10']")
    refute has_element?(view, "#range_from")
    refute has_element?(view, "#range_booking")
    assert has_element?(view, "#save-shopping-list")
    view |> element("#shopping-sources-#{ingredient.id} button") |> render_click()
    assert has_element?(view, "#shopping-sources-#{ingredient.id}", "Den 1")
    assert has_element?(view, "a[href*='/recipes/menu/variant/']")
    href = view |> element("#print-shopping-list") |> link_href()
    query = href |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
    assert query["variant"] == variant.id
    assert query["adults"] == "10"
    assert query["children"] == "5"
    {:ok, printed, _} = print_snapshot(conn, href)
    assert has_element?(printed, ".shopping-print-header", variant.name)
    view |> form("#shopping-range-form", range: %{adults: "2", children: "0"}) |> render_submit()
    assert has_element?(view, "#shopping-buy-#{ingredient.id}", "2 kg")
    render_click(view, "refresh")
    assert has_element?(view, "#shopping-buy-#{ingredient.id}", "2 kg")
    view |> form("#shopping-range-form", range: %{adults: "0", children: "0"}) |> render_submit()
    assert has_element?(view, "#shopping-range-error")
    refute has_element?(view, "#shopping-checklist")
  end

  test "recipe exclusions can be restored, toggled and kept after refresh", %{conn: conn} do
    {ingredient, recipe} = shopping_recipe()
    shopping_booking(recipe)
    {:ok, view, _} = live(conn, path())
    assert has_element?(view, "#rows-#{ingredient.id}")
    render_hook(view, "restore_excluded_recipes", %{ids: [recipe.id]})
    refute has_element?(view, "#rows-#{ingredient.id}")
    render_click(view, "refresh")
    refute has_element?(view, "#rows-#{ingredient.id}")
    view |> element("#exclude-recipe-#{recipe.id}") |> render_click()
    assert has_element?(view, "#rows-#{ingredient.id}")
    assert_push_event(view, "shopping-exclusions-saved", %{ids: []})
  end

  test "shopping displays totals, recipe provenance and contextual recipe calculator", %{
    conn: conn
  } do
    {ingredient, recipe} = shopping_recipe()
    {booking, _} = shopping_booking(recipe)
    {:ok, view, _} = live(conn, path())
    assert has_element?(view, "#shopping-total", "1")
    assert has_element?(view, "#shopping-coverage", "5")
    assert has_element?(view, "#shopping-buy-#{ingredient.id}", "14 kg")
    assert has_element?(view, "#shopping-consumption-#{ingredient.id}", "13,5 kg")
    refute has_element?(view, "#shopping-breakdown-#{ingredient.id}")
    view |> element("#shopping-sources-#{ingredient.id} button") |> render_click()
    assert has_element?(view, "#shopping-sources-#{ingredient.id} button[aria-expanded='true']")
    assert has_element?(view, "#shopping-sources-#{ingredient.id}", recipe.name)
    assert has_element?(view, "#shopping-sources-#{ingredient.id}", booking.guest.name)

    assert has_element?(
             view,
             "#shopping-sources-#{ingredient.id} a[href*='adults=10'][href*='children=5']"
           )

    refute has_element?(view, "#shopping-warnings")

    {:ok, detail, _} = live(conn, "/admin/recipes/#{recipe.id}?adults=10&children=5&percent=70")
    assert has_element?(detail, "#actual-portions", "15")
    assert has_element?(detail, "#consumption-#{ingredient.id}", "2,7 kg")
    assert has_element?(detail, "#calculator_adults[value='10']")
  end

  test "date and group selection are bookmarkable and restrict totals", %{conn: conn} do
    {_, recipe} = shopping_recipe()
    {booking, _} = shopping_booking(recipe)
    shopping_booking(recipe)
    {:ok, view, _} = live(conn, path())
    assert has_element?(view, "#shopping-groups", "2")

    view
    |> form("#shopping-range-form",
      range: %{from: "2027-01-09", to: "2027-01-09", booking: booking.id}
    )
    |> render_submit()

    params = assert_patch(view) |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
    assert params == %{"from" => "2027-01-09", "to" => "2027-01-09", "booking" => booking.id}
    assert has_element?(view, "#shopping-groups", "1")
    assert has_element?(view, "#shopping-coverage", "3")
    assert has_element?(view, "#print-shopping-list[href*='booking=#{booking.id}']")
  end

  test "search ignores accents and mode/category filters can be combined", %{conn: conn} do
    {ingredient, recipe} = shopping_recipe()
    category = Enum.find(Recipes.list_ingredient_categories(), &(&1.name == "Luštěniny"))

    {:ok, ingredient} =
      Recipes.update_ingredient(ingredient, %{
        name: "Červená čočka UI",
        category_id: category.id,
        purchase_mode: "Průběžně"
      })

    shopping_booking(Recipes.get_recipe!(recipe.id))
    {:ok, view, _} = live(conn, path())

    view
    |> form("#shopping-filter-form",
      filter: %{search: "cervena cocka", category: "Luštěniny", mode: "Průběžně"}
    )
    |> render_change()

    assert has_element?(view, "#rows-#{ingredient.id}")
    view |> form("#shopping-filter-form", filter: %{mode: "Sezona"}) |> render_change()
    refute has_element?(view, "#rows-#{ingredient.id}")
    assert has_element?(view, "#shopping-visible-count", "0 z 1")
    assert has_element?(view, "#shopping-empty")
  end

  test "purchase packaging can be edited inline and immediately recalculates the list", %{
    conn: conn
  } do
    {ingredient, recipe} = shopping_recipe()
    shopping_booking(recipe)
    {:ok, view, _} = live(conn, path())
    view |> element("#shopping-item-settings-#{ingredient.id}") |> render_click()
    assert has_element?(view, "#shopping-purchase-form")
    view |> form("#shopping-purchase-form", ingredient: %{package_size: "2.5"}) |> render_submit()
    refute has_element?(view, "#shopping-purchase-form")
    assert has_element?(view, "#flash-success .bg-emerald-50", "Nákupní nastavení uloženo")
    assert has_element?(view, "#shopping-buy-#{ingredient.id}", "15 kg")
    assert Decimal.equal?(Recipes.get_ingredient!(ingredient.id).package_size, "2.5")
    view |> element("#shopping-item-settings-#{ingredient.id}") |> render_click()
    view |> form("#shopping-purchase-form", ingredient: %{package_size: "0"}) |> render_submit()
    assert has_element?(view, "#shopping-purchase-form")
    assert Decimal.equal?(Recipes.get_ingredient!(ingredient.id).package_size, "2.5")
  end

  test "missing menu is explicit, with a link back to resolve it", %{conn: conn} do
    booking = menu_booking_fixture()
    {:ok, view, _} = live(conn, path())
    assert has_element?(view, "#shopping-warnings", "Seznam zatím není úplný")
    assert has_element?(view, "#shopping-issues[open]")
    assert has_element?(view, "#shopping-issues a[href='/admin/bookings/#{booking.id}/menu']")
    assert has_element?(view, "#shopping-total", "0")
  end

  test "invalid date selection and unavailable booking never leave an old purchase list visible",
       %{conn: conn} do
    {_, recipe} = shopping_recipe()
    shopping_booking(recipe)
    {:ok, view, _} = live(conn, path())

    view
    |> form("#shopping-range-form", range: %{from: "2027-01-11", to: "2027-01-08"})
    |> render_submit()

    assert has_element?(view, "#shopping-range-error")
    refute has_element?(view, "#shopping-rows")
    {:ok, bad, _} = live(conn, path(Ecto.UUID.generate()))
    assert has_element?(bad, "#shopping-range-error")
    refute has_element?(bad, "#shopping-rows")
  end

  test "refresh uses changed booking portions and invalidates row signatures", %{conn: conn} do
    {ingredient, recipe} = shopping_recipe()
    {booking, _} = shopping_booking(recipe)
    {:ok, view, _} = live(conn, path(booking.id))
    before = view |> element("#shopping-check-#{ingredient.id}") |> render()
    {:ok, _} = CozyCheckout.Bookings.update_booking(booking, %{meal_adults: 20})
    view |> element("#refresh-shopping") |> render_click()
    assert has_element?(view, "#shopping-consumption-#{ingredient.id}", "23,5 kg")
    after_refresh = view |> element("#shopping-check-#{ingredient.id}") |> render()
    # A changed calculation must not reuse a previous completed check.
    fingerprint = fn html ->
      LazyHTML.from_fragment(html)
      |> LazyHTML.filter("input")
      |> LazyHTML.attribute("data-fingerprint")
    end

    refute fingerprint.(before) == fingerprint.(after_refresh)
  end

  test "compact print keeps purchase quantities, packaging, scope and incomplete warnings", %{
    conn: conn
  } do
    {ingredient, recipe} = shopping_recipe()
    {booking, _} = shopping_booking(recipe)
    menu_booking_fixture()
    {:ok, view, _} = live(conn, "/admin/kitchen-shopping/print?from=2027-01-08&to=2027-01-10")
    assert has_element?(view, "#print-shopping")
    assert has_element?(view, "#shopping-warnings")
    assert has_element?(view, "#shopping-buy-#{ingredient.id}", "14 kg")
    refute has_element?(view, "#shopping-filter-form")
    refute has_element?(view, "#shopping-summary")
    refute has_element?(view, "[data-shopping-check]")
    refute has_element?(view, "#shopping-consumption-#{ingredient.id}")
    refute has_element?(view, "#shopping-sources-#{ingredient.id}")
    refute has_element?(view, "#shopping-item-settings-#{ingredient.id}")
    assert has_element?(view, "#rows-#{ingredient.id} .shopping-paper-check")
    assert has_element?(view, "#rows-#{ingredient.id} .shopping-packages", "14 balení × 1 kg")

    {:ok, scoped, _} =
      live(
        conn,
        "/admin/kitchen-shopping/print?from=2027-01-08&to=2027-01-10&booking=#{booking.id}"
      )

    refute has_element?(scoped, "#shopping-warnings")
    assert has_element?(scoped, "#shopping-buy-#{ingredient.id}", "14 kg")
  end

  test "compact print labels ongoing purchases and keeps long ingredient names", %{conn: conn} do
    {ingredient, recipe} = shopping_recipe()
    name = "Čerstvá zelenina pro přípravu polévek a příloh bez zkrácení názvu"
    {:ok, _} = Recipes.update_ingredient(ingredient, %{name: name, purchase_mode: "Průběžně"})
    shopping_booking(Recipes.get_recipe!(recipe.id))
    {:ok, view, _} = live(conn, "/admin/kitchen-shopping/print?from=2027-01-08&to=2027-01-10")
    assert has_element?(view, "#rows-#{ingredient.id} [data-ingredient-name]", name)
    assert has_element?(view, "#rows-#{ingredient.id} .shopping-mode-recurring", "Průběžně")
    assert has_element?(view, "#shopping-buy-#{ingredient.id}", "13,5 kg")
  end

  test "print is a complete disconnected snapshot with isolated assets and recipe exclusions", %{
    conn: conn
  } do
    {ingredient, recipe} = shopping_recipe()
    shopping_booking(recipe)
    print_path = "/admin/kitchen-shopping/print?from=2027-01-08&to=2027-01-10"
    html = conn |> get(print_path) |> html_response(200)
    document = LazyHTML.from_document(html)
    assert LazyHTML.query(document, "#rows-#{ingredient.id}") |> Enum.any?()

    assert LazyHTML.query(document, "#print-shopping[href*='/admin/kitchen-shopping/pdf?']")
           |> Enum.any?()

    assert LazyHTML.query(document, "link[href*='/assets/js/shopping_print.css']") |> Enum.any?()
    refute LazyHTML.query(document, "script") |> Enum.any?()
    refute LazyHTML.query(document, "link[href*='/assets/css/app']") |> Enum.any?()
    refute LazyHTML.query(document, "script[src*='/assets/js/app']") |> Enum.any?()
    refute LazyHTML.query(document, "#admin-shell") |> Enum.any?()

    excluded = URI.encode_www_form(Jason.encode!([recipe.id]))
    html = conn |> get(print_path <> "&excluded=" <> excluded) |> html_response(200)
    document = LazyHTML.from_document(html)
    refute LazyHTML.query(document, "#rows-#{ingredient.id}") |> Enum.any?()
    assert html =~ "Vyřazené recepty:"
    assert html =~ recipe.name

    for invalid <- ["broken-json", "{}", "null"] do
      html =
        conn
        |> get(print_path <> "&excluded=" <> URI.encode_www_form(invalid))
        |> html_response(200)

      assert LazyHTML.from_document(html)
             |> LazyHTML.query("#rows-#{ingredient.id}")
             |> Enum.any?()
    end
  end

  test "unchecked print omits only unchanged checked rows and rebuilds category headings", %{
    conn: conn
  } do
    {first, recipe} = shopping_recipe()
    shopping_booking(recipe)
    {second, recipe} = shopping_recipe()
    {:ok, second} = Recipes.update_ingredient(second, %{category_id: first.category_id})
    shopping_booking(recipe)
    menu_booking_fixture()
    {:ok, view, _} = live(conn, path())

    checks =
      for ingredient <- [first, second], into: %{} do
        [fingerprint] =
          view
          |> element("#shopping-check-#{ingredient.id}")
          |> render()
          |> LazyHTML.from_fragment()
          |> LazyHTML.attribute("data-fingerprint")

        {ingredient.id, fingerprint}
      end

    base_print_path = view |> element("#print-unchecked-shopping-list") |> link_href()
    assert URI.decode_query(URI.parse(base_print_path).query)["unchecked"] == "true"

    print_path =
      base_print_path <>
        "&checked=" <> URI.encode_www_form(Jason.encode!(Map.take(checks, [first.id])))

    {:ok, printed, _} = print_snapshot(conn, print_path)
    refute has_element?(printed, "#rows-#{first.id}")
    assert has_element?(printed, "#rows-#{second.id} .shopping-category", first.category.name)
    assert has_element?(printed, "#shopping-print-filters", "Jen nezaškrtnuté")
    assert has_element?(printed, "#shopping-warnings")

    {:ok, changed_first} = Recipes.update_ingredient(first, %{package_size: "2"})
    {:ok, refreshed, _} = print_snapshot(conn, print_path)
    assert has_element?(refreshed, "#rows-#{first.id}")

    all_checked =
      path()
      |> String.replace("kitchen-shopping?", "kitchen-shopping/print?")
      |> Kernel.<>("&unchecked=true&checked=" <> URI.encode_www_form(Jason.encode!(checks)))

    # A changed calculation stays on the list even in an older print snapshot.
    {:ok, refreshed, _} = live(conn, all_checked)
    assert has_element?(refreshed, "#rows-#{first.id}")
    refute has_element?(refreshed, "#rows-#{second.id}")

    {:ok, _} = Recipes.update_ingredient(changed_first, %{package_size: "1"})
    {:ok, empty, _} = live(conn, all_checked)
    assert has_element?(empty, "#shopping-empty", "Žádná nezaškrtnutá surovina")
    assert has_element?(empty, "#shopping-warnings")
    refute has_element?(empty, "[data-shopping-row]")

    {:ok, full, _} = live(conn, String.replace(all_checked, "unchecked=true", "unchecked=false"))
    assert has_element?(full, "#rows-#{first.id}")
    assert has_element?(full, "#rows-#{second.id}")

    for invalid <- ["broken-json", "[]", "null", Jason.encode!(%{first.id => "stale"})] do
      {:ok, safe, _} =
        print_snapshot(conn, base_print_path <> "&checked=" <> URI.encode_www_form(invalid))

      assert has_element?(safe, "#rows-#{first.id}")
      assert has_element?(safe, "#rows-#{second.id}")
    end
  end

  test "print links separate purchase modes while full print ignores active filters", %{
    conn: conn
  } do
    {seasonal, recipe} = shopping_recipe()
    {booking, _} = shopping_booking(recipe)
    {ongoing, recipe} = shopping_recipe()
    {:ok, _} = Recipes.update_ingredient(ongoing, %{purchase_mode: "Průběžně"})
    shopping_booking(recipe)
    {:ok, view, _} = live(conn, path())

    for {mode, included, excluded, label} <- [
          {"Průběžně", ongoing, seasonal, "Průběžně"},
          {"Sezona", seasonal, ongoing, "Na celé období"}
        ] do
      view |> form("#shopping-filter-form", filter: %{mode: mode}) |> render_change()

      filtered_path = view |> element("#print-filtered-shopping-list") |> link_href()
      {:ok, printed, _} = print_snapshot(conn, filtered_path)
      assert has_element?(printed, "#rows-#{included.id}")
      refute has_element?(printed, "#rows-#{excluded.id}")
      assert has_element?(printed, "#shopping-print-filters", label)
      refute has_element?(printed, "#shopping-filter-form")

      full_path = view |> element("#print-shopping-list") |> link_href()
      refute Map.has_key?(URI.decode_query(URI.parse(full_path).query), "mode")
      {:ok, full, _} = print_snapshot(conn, full_path)
      assert has_element?(full, "#rows-#{seasonal.id}")
      assert has_element?(full, "#rows-#{ongoing.id}")
    end

    # The selected group and dates still scope the full list.
    {:ok, scoped, _} = live(conn, path(booking.id))
    full_path = scoped |> element("#print-shopping-list") |> link_href()
    {:ok, full, _} = print_snapshot(conn, full_path)
    assert has_element?(full, "#rows-#{seasonal.id}")
    refute has_element?(full, "#rows-#{ongoing.id}")
  end

  test "filtered print combines search, category and mode and preserves them on return", %{
    conn: conn
  } do
    ingredients =
      for attrs <- [
            %{name: "Červená čočka", category: "Luštěniny", purchase_mode: "Průběžně"},
            %{name: "Červená čočka jiná", category: "Jiné", purchase_mode: "Průběžně"},
            %{name: "Hrách", category: "Luštěniny", purchase_mode: "Průběžně"},
            %{name: "Červená čočka sezonní", category: "Luštěniny", purchase_mode: "Sezona"}
          ] do
        {ingredient, recipe} = shopping_recipe()
        {category_name, attrs} = Map.pop!(attrs, :category)

        category =
          Enum.find(Recipes.list_ingredient_categories(), &(&1.name == category_name)) ||
            ingredient_category_fixture(%{name: category_name})

        attrs =
          attrs
          |> Map.update!(:name, &"#{&1} #{ingredient.id}")
          |> Map.put(:category_id, category.id)

        {:ok, ingredient} = Recipes.update_ingredient(ingredient, attrs)
        shopping_booking(recipe)
        ingredient
      end

    [included | excluded] = ingredients
    {:ok, view, _} = live(conn, path())

    view
    |> form("#shopping-filter-form",
      filter: %{search: "cervena cocka", category: "Luštěniny", mode: "Průběžně"}
    )
    |> render_change()

    filtered_path = view |> element("#print-filtered-shopping-list") |> link_href()
    {:ok, printed, _} = print_snapshot(conn, filtered_path)
    assert has_element?(printed, "#rows-#{included.id}")
    for ingredient <- excluded, do: refute(has_element?(printed, "#rows-#{ingredient.id}"))
    assert has_element?(printed, "#shopping-print-filters", "Kategorie: Luštěniny")
    assert has_element?(printed, "#shopping-print-filters", "Hledání: cervena cocka")

    unchecked_path = view |> element("#print-unchecked-shopping-list") |> link_href()
    {:ok, unchecked, _} = print_snapshot(conn, unchecked_path)
    assert has_element?(unchecked, "#rows-#{included.id}")
    for ingredient <- excluded, do: refute(has_element?(unchecked, "#rows-#{ingredient.id}"))

    return_path = printed |> element("a", "← Zpět na nákup") |> link_href()
    {:ok, returned, _} = live(conn, return_path)
    assert has_element?(returned, "#rows-#{included.id}")
    for ingredient <- excluded, do: refute(has_element?(returned, "#rows-#{ingredient.id}"))

    full_path = returned |> element("#print-shopping-list") |> link_href()
    {:ok, full, _} = print_snapshot(conn, full_path)
    for ingredient <- ingredients, do: assert(has_element?(full, "#rows-#{ingredient.id}"))

    returned
    |> form("#shopping-filter-form", filter: %{search: "nenalezená surovina"})
    |> render_change()

    empty_path = returned |> element("#print-filtered-shopping-list") |> link_href()
    {:ok, empty, _} = print_snapshot(conn, empty_path)
    assert has_element?(empty, "#shopping-empty", "Žádná surovina neodpovídá filtru")
    for ingredient <- ingredients, do: refute(has_element?(empty, "#rows-#{ingredient.id}"))
  end

  test "buffet estimates are visible and directly editable", %{conn: conn} do
    buffet =
      CozyCheckout.Repo.get_by!(CozyCheckout.Recipes.Recipe,
        source_key: "kitchen:breakfast-buffet:v1"
      )
      |> then(&Recipes.get_recipe!(&1.id))

    {booking, _} = shopping_booking(buffet)
    {:ok, view, _} = live(conn, path(booking.id))
    assert has_element?(view, "#buffet-estimate-note")

    assert has_element?(
             view,
             "#edit-buffet-norms[href^='/admin/recipes/#{buffet.id}/edit?'][href*='origin=shopping']"
           )

    {:ok, library, _} = live(conn, "/admin/recipes")
    assert has_element?(library, "#recipe-ingredients-#{buffet.id}", "Pracovní norma bufetu")
  end

  test "planner and booking expose shopping and all shopping routes require login", %{conn: conn} do
    booking = menu_booking_fixture()
    {:ok, detail, _} = live(conn, "/admin/bookings/#{booking.id}")
    assert has_element?(detail, "#booking-shopping-link[href*='booking=#{booking.id}']")
    {:ok, planner, _} = live(conn, "/admin/meal-planner")
    assert has_element?(planner, "#kitchen-shopping-link")

    for route <- ["/admin/kitchen-shopping", "/admin/kitchen-shopping/print"] do
      assert {:error, {:redirect, %{to: "/admin/login"}}} =
               live(Phoenix.ConnTest.build_conn(), route)
    end
  end

  test "a missing purchase mode stays visible and cannot be ticked as purchased", %{conn: conn} do
    {ingredient, recipe} = shopping_recipe()
    {:ok, _} = Recipes.update_ingredient(ingredient, %{purchase_mode: nil})
    shopping_booking(recipe)
    {:ok, view, _} = live(conn, path())
    assert has_element?(view, "#shopping-warnings", "Zvolte způsob nákupu")
    assert has_element?(view, "#shopping-buy-#{ingredient.id}", "Doplnit nákup")
    assert has_element?(view, "#shopping-check-#{ingredient.id}[disabled]")
    assert has_element?(view, "#shopping-item-settings-#{ingredient.id}")
  end
end
