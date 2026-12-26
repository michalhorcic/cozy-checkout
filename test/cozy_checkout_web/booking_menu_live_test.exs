defmodule CozyCheckoutWeb.BookingMenuLiveTest do
  use CozyCheckoutWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  import CozyCheckout.MenuFixtures
  alias CozyCheckout.{Bookings, Meals}
  alias CozyCheckout.Meals.MenuPlanning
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

  defp preview(view, variant) do
    view
    |> form("#booking-menu-selection", selection: %{variant_id: variant.id})
    |> render_submit()
  end

  defp recipe_link(view, selector, recipe_id) do
    view
    |> element(
      "#{selector} a[href*='/admin/recipes/#{recipe_id}?'][target='_blank'][rel='noopener noreferrer']"
    )
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.attribute("href")
    |> hd()
  end

  test "planner recipe names open individual recipes for the selected group and meal", %{
    conn: conn
  } do
    week = Meals.start_of_week(Date.utc_today())
    booking = menu_booking_fixture(%{check_in_date: week, check_out_date: Date.add(week, 2)})
    menu = assign_variant(booking, variant_fixture())

    other =
      menu_booking_fixture(%{
        check_in_date: week,
        check_out_date: Date.add(week, 2),
        meal_adults: 3,
        meal_children: 0
      })

    other_menu = assign_variant(other, variant_fixture())

    {:ok, _} =
      CozyCheckout.Recipes.update_settings(CozyCheckout.Recipes.settings(), %{
        hot_child_factor: "0.5",
        breakfast_child_factor: "0.8"
      })

    lunch = Enum.find(menu.items, &(&1.meal_type == "lunch"))
    breakfast = List.last(menu.items)
    other_dinner = hd(other_menu.items)
    {:ok, planner, _} = live(conn, "/admin/meal-planner?week=#{week}")

    for prefix <- ["group-menus", "mobile-group-menus"],
        {item, id, adults, children, percent, group_id} <- [
          {lunch, lunch.recipe_id, "10", "5", "50.0", booking.id},
          {lunch, hd(lunch.recipe_supplements).recipe_id, "10", "5", "50.0", booking.id},
          {breakfast, breakfast.recipe_id, "10", "5", "80.0", booking.id},
          {other_dinner, other_dinner.recipe_id, "3", "0", "50.0", other.id}
        ] do
      path = recipe_link(planner, "##{prefix}-#{item.date}-#{item.meal_type}-#{item.id}", id)
      assert URI.parse(path).path == "/admin/recipes/#{id}"
      params = URI.decode_query(URI.parse(path).query)
      assert params["adults"] == adults
      assert params["children"] == children
      assert Decimal.equal?(Decimal.new(params["percent"]), Decimal.new(percent))
      assert params["booking"] == group_id
      {:ok, detail, _} = live(conn, path)
      assert has_element?(detail, "input[name='calculator[adults]'][value='#{adults}']")
      assert has_element?(detail, "input[name='calculator[children]'][value='#{children}']")

      assert has_element?(
               detail,
               "#actual-portions",
               "#{String.to_integer(adults) + String.to_integer(children)}"
             )
    end
  end

  test "unsaved group menu links use current recipe choices and retain the draft", %{conn: conn} do
    booking = menu_booking_fixture()
    recipe = CozyCheckout.RecipeFixtures.recipe_fixture()
    extra = CozyCheckout.RecipeFixtures.recipe_fixture()
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/menu")
    view |> element("#create-custom-menu") |> render_click()
    refute has_element?(view, "#menu-slot-0 a[target='_blank']")

    for {role, selected} <- [{"main", recipe}, {"extra", extra}] do
      view |> element("#menu-slot-0 button[phx-value-role='#{role}']") |> render_click()
      view |> form("#booking-stay-editor-search", recipe_search: selected.name) |> render_change()

      view
      |> element("#editor-recipe-#{selected.id} button[phx-click='select_recipe']")
      |> render_click()

      path = recipe_link(view, "#menu-slot-0", selected.id)
      params = URI.decode_query(URI.parse(path).query)
      assert params["adults"] == "10"
      assert params["children"] == "5"
      assert params["booking"] == booking.id
      assert params["origin"] == "booking"
      {:ok, detail, _} = live(conn, path)
      assert has_element?(detail, "#actual-portions", "15")
    end

    assert has_element?(view, "#booking-stay-editor[data-dirty='true']")
    assert has_element?(view, "#menu-slot-0", recipe.name)
    assert has_element?(view, "#menu-slot-0", extra.name)
    assert MenuPlanning.get_booking_menu(booking.id) == nil
  end

  test "compact print includes the whole saved group menu and keeps other groups out", %{
    conn: conn
  } do
    booking = menu_booking_fixture() |> CozyCheckout.Repo.preload(:guest)
    other = menu_booking_fixture() |> CozyCheckout.Repo.preload(:guest)
    variant = variant_fixture()
    {:ok, preview} = MenuPlanning.preview(booking.id, variant.id)
    {:ok, _} = MenuPlanning.apply_variant(booking.id, variant.id, preview.token)

    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/menu")
    assert has_element?(view, "#compact-booking-menu-print[href*='booking=#{booking.id}']")

    {:ok, print, _} = live(conn, "/admin/meal-planner/print?booking=#{booking.id}&compact=true")
    assert has_element?(print, "#compact-menu-print", booking.guest.name)
    assert has_element?(print, "#compact-menu-print", "Snídaně")
    refute has_element?(print, "#compact-menu-print", other.guest.name)
    refute has_element?(print, ".print-container")

    {:ok, week, _} = live(conn, "/admin/meal-planner/print?week=2027-01-03&compact=true")
    assert has_element?(week, "#compact-menu-print", booking.guest.name)
    {:ok, standard, _} = live(conn, "/admin/meal-planner/print?week=2027-01-03")
    assert has_element?(standard, ".print-container")
    refute has_element?(standard, "#compact-menu-print")
  end

  test "compact group print reports an unassigned menu", %{conn: conn} do
    booking = menu_booking_fixture()
    {:ok, view, _} = live(conn, "/admin/meal-planner/print?booking=#{booking.id}")
    assert has_element?(view, "#compact-menu-print", "Menu ještě není přiřazené")
  end

  test "reviews, applies and manually edits a booking menu without changing the shared menu", %{
    conn: conn
  } do
    booking = menu_booking_fixture()
    variant = variant_fixture()
    {:ok, _} = Meals.upsert_meal(~D[2027-01-09], "lunch", %{menu_text: "Společný oběd"})
    {:ok, detail, _} = live(conn, "/admin/bookings/#{booking.id}")
    assert has_element?(detail, "#booking-menu-link")
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/menu")
    assert has_element?(view, "#booking-menu-unassigned")
    preview(view, variant)
    assert has_element?(view, "#booking-menu-preview")
    assert has_element?(view, "#preview-portions-2027-01-09-lunch", "15 porcí")
    refute has_element?(view, "#booking-menu-preview", "Společné menu")
    assert MenuPlanning.get_booking_menu(booking.id) == nil
    view |> element("#apply-booking-menu") |> render_click()
    refute has_element?(view, "#booking-menu-unassigned")
    assert has_element?(view, "#flash-success .bg-emerald-50", "Menu přiřazeno")
    assert has_element?(view, "#booking-stay-editor")
    view |> element("#menu-slot-0 button[phx-click='toggle_note']") |> render_click()

    view
    |> form("#booking-stay-editor-form",
      editor: %{items: %{"0" => %{note: "Dietní ruční večeře"}}}
    )
    |> render_change()

    view |> form("#booking-stay-editor-form") |> render_submit()

    assert hd(MenuPlanning.get_booking_menu(booking.id).items).manually_edited
    assert has_element?(view, "#flash-success .bg-emerald-50", "Menu uloženo")
    preview(view, variant)
    assert has_element?(view, "#booking-menu-preview", "Ruční úprava bude zachována")
    assert has_element?(view, "#booking-menu-preview", "Dietní ruční večeře")
    view |> element("#apply-booking-menu") |> render_click()
    assert hd(MenuPlanning.get_booking_menu(booking.id).items).note == "Dietní ruční večeře"
    assert Meals.get_meal_by_date_and_type(~D[2027-01-09], "lunch").menu_text == "Společný oběd"
  end

  test "incompatible variant is explained and cannot be applied", %{conn: conn} do
    booking = menu_booking_fixture()
    variant = variant_fixture(%{meal_plan: "half_board"})
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/menu")
    refute has_element?(view, "#booking-menu-selection")
    render_submit(view, "preview", %{"selection" => %{"variant_id" => variant.id}})
    assert has_element?(view, "#flash-error", "Vyberte dostupnou variantu")
    assert MenuPlanning.get_booking_menu(booking.id) == nil
  end

  test "late booking edits invalidate the preview instead of applying outdated portions", %{
    conn: conn
  } do
    booking = menu_booking_fixture()
    variant = variant_fixture()
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/menu")
    preview(view, variant)
    {:ok, _} = Bookings.update_booking(booking, %{meal_children: 8})
    view |> element("#apply-booking-menu") |> render_click()
    refute has_element?(view, "#booking-menu-preview")
    assert has_element?(view, "#flash-error .bg-red-50", "Podklady se od náhledu změnily")
    assert MenuPlanning.get_booking_menu(booking.id) == nil
    preview(view, variant)
    assert has_element?(view, "#preview-portions-2027-01-09-lunch", "18 porcí")
  end

  test "stale menu and orphaned manual edits require explicit release before changing dates", %{
    conn: conn
  } do
    booking = menu_booking_fixture()
    variant = variant_fixture()
    menu = assign_variant(booking, variant)
    item = hd(menu.items)

    {:ok, _} =
      MenuPlanning.update_booking_item(
        booking.id,
        item.id,
        %{note: "Chráněné jídlo"},
        MenuPlanning.item_version(item)
      )

    {:ok, _} =
      Bookings.update_booking(booking, %{
        check_in_date: ~D[2027-01-15],
        check_out_date: ~D[2027-01-17]
      })

    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/menu")
    assert has_element?(view, "#booking-menu-stale")
    preview(view, variant)
    assert has_element?(view, "#booking-menu-preview-errors", "Ruční úpravy mimo nový rozpis")
    assert has_element?(view, "#apply-booking-menu[disabled]")
    view |> element("#allow-replacement-#{item.id}") |> render_click()
    preview(view, variant)
    refute has_element?(view, "#apply-booking-menu[disabled]")
    view |> element("#apply-booking-menu") |> render_click()
    refute has_element?(view, "#booking-menu-stale")
    assert hd(MenuPlanning.get_booking_menu(booking.id).items).date == ~D[2027-01-15]
  end

  test "planner and print show both groups separately, including departure breakfasts", %{
    conn: conn
  } do
    week = Meals.start_of_week(Date.utc_today())
    first = menu_booking_fixture(%{check_in_date: Date.add(week, -2), check_out_date: week})

    second =
      menu_booking_fixture(%{
        check_in_date: Date.add(week, -2),
        check_out_date: week,
        meal_adults: 2,
        meal_children: 0
      })

    a = variant_fixture(%{name: "Menu první skupiny"})
    b = variant_fixture(%{name: "Menu druhé skupiny"})
    menu_a = assign_variant(first, a)
    menu_b = assign_variant(second, b)
    item_a = List.last(menu_a.items)
    item_b = List.last(menu_b.items)
    {:ok, _} = Meals.upsert_meal(week, "breakfast", %{menu_text: "Staré společné menu"})
    {:ok, view, _} = live(conn, "/admin/meal-planner")
    assert has_element?(view, "#food-desktop-variants")
    refute render(view) =~ "Staré společné menu"
    refute has_element?(view, "[phx-click='open_edit_modal']")
    refute has_element?(view, "#meal-form")
    refute has_element?(view, "#group-menus-#{week}-breakfast", "Odlišné od společného menu")

    assert has_element?(view, "#portions-#{week}-breakfast", "17 porcí")
    assert has_element?(view, "#group-menus-#{week}-breakfast-portions-#{item_a.id}", "15 porcí")
    assert has_element?(view, "#group-menus-#{week}-breakfast-portions-#{item_b.id}", "2 porcí")
    assert has_element?(view, "#mobile-group-menus-#{week}-breakfast", "Menu druhé skupiny")
    refute has_element?(view, "#booking-menu-issues")
    refute has_element?(view, "#menu-coverage-#{week}-breakfast", "Chybí menu")

    assert has_element?(
             view,
             "#menu-coverage-#{Date.add(week, 1)}-breakfast",
             "Bez plánované stravy"
           )

    {:ok, printed, _} = live(conn, "/admin/meal-planner/print?week=#{week}")
    refute render(printed) =~ "Staré společné menu"
    assert Meals.get_meal_by_date_and_type(week, "breakfast").menu_text == "Staré společné menu"
    assert has_element?(printed, "#print-group-menus-#{week}-breakfast", "Menu první skupiny")
    assert has_element?(printed, "#print-group-menus-#{week}-breakfast", "Menu druhé skupiny")

    assert has_element?(
             printed,
             "#print-group-menus-#{week}-breakfast-portions-#{item_a.id}",
             "15 porcí"
           )

    result =
      view
      |> element("#group-menus-#{week}-breakfast-#{item_a.id} a[href*='/admin/bookings/']")
      |> render_click()

    {:ok, booking_menu, _} = follow_redirect(result, conn)
    assert has_element?(booking_menu, "#booking-stay-editor-toggle-breakfasts")
  end

  test "planner warns about a stale group menu while retaining its known portion count", %{
    conn: conn
  } do
    week = Meals.start_of_week(Date.utc_today())
    booking = menu_booking_fixture(%{check_in_date: week, check_out_date: Date.add(week, 2)})
    assign_variant(booking, variant_fixture())
    {:ok, _} = Bookings.update_booking(booking, %{last_meal: "lunch"})
    {:ok, view, _} = live(conn, "/admin/meal-planner")

    assert has_element?(
             view,
             "#booking-menu-issue-#{booking.id}",
             "Termín nebo stravování se změnilo"
           )

    assert has_element?(view, "#portions-#{week}-dinner", "15 porcí")
    refute has_element?(view, "#group-menus-#{week}-dinner")
  end

  test "planner highlights missing group menus and retains the dietary panel and guest overview",
       %{
         conn: conn
       } do
    week = Meals.start_of_week(Date.utc_today())

    menu_booking_fixture(%{
      check_in_date: week,
      check_out_date: Date.add(week, 2),
      dietary_restrictions: "Bez lepku"
    })

    {:ok, view, _} = live(conn, "/admin/meal-planner")
    assert has_element?(view, "#portions-#{week}-dinner", "15 porcí")
    assert has_element?(view, "#menu-coverage-#{week}-dinner", "Chybí menu pro 15 porcí")
    assert has_element?(view, "#mobile-menu-coverage-#{week}-dinner", "Chybí menu pro 15 porcí")
    assert has_element?(view, "#planner-dietary-content", "Bez lepku")
    view |> element("button[phx-click='toggle_dietary_panel']") |> render_click()
    refute has_element?(view, "#planner-dietary-content")
    assert has_element?(view, "button[aria-expanded='false'][phx-click='toggle_dietary_panel']")
    view |> element("button[phx-click='toggle_dietary_panel']") |> render_click()
    assert has_element?(view, "#planner-dietary-content", "Bez lepku")

    view
    |> element("table button[phx-click='show_guest_bookings'][phx-value-date='#{week}']")
    |> render_click()

    assert has_element?(view, "#day-bookings-modal")
  end

  test "a variant archived after opening the page refreshes the selection without crashing", %{
    conn: conn
  } do
    booking = menu_booking_fixture()
    variant = variant_fixture()
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/menu")
    {:ok, _} = MenuPlanning.delete_variant(variant)
    preview(view, variant)
    assert has_element?(view, "#flash-error", "Vyberte dostupnou variantu")
    refute has_element?(view, "#selection_variant_id option[value='#{variant.id}']")
    refute has_element?(view, "#booking-menu-preview")
  end

  test "whole stay editor keeps breakfasts and optional notes collapsed", %{conn: conn} do
    booking = menu_booking_fixture()
    menu = assign_variant(booking, variant_fixture())
    breakfast = Enum.find(menu.items, &(&1.meal_type == "breakfast"))

    {:ok, _} =
      CozyCheckout.Recipes.update_settings(CozyCheckout.Recipes.settings(), %{
        breakfast_child_factor: "0.8"
      })

    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/menu")
    refute has_element?(view, "#menu-slot-1")
    refute has_element?(view, "textarea[name='editor[items][0][note]']")
    view |> element("#booking-stay-editor-toggle-breakfasts") |> render_click()
    assert has_element?(view, "#menu-slot-1")
    path = recipe_link(view, "#menu-slot-1", breakfast.recipe_id)
    params = URI.decode_query(URI.parse(path).query)
    assert params["adults"] == "10"
    assert params["children"] == "5"
    assert Decimal.equal?(Decimal.new(params["percent"]), Decimal.new("80"))

    assert Enum.find(MenuPlanning.get_booking_menu(booking.id).items, &(&1.id == breakfast.id)).recipe_id ==
             breakfast.recipe_id

    {:ok, focused, _} = live(conn, "/admin/bookings/#{booking.id}/menu?edit_item=#{breakfast.id}")
    assert has_element?(focused, "#menu-slot-1")
    assert has_element?(focused, "#booking-stay-editor[data-focus-slot='1']")
  end

  test "creates a custom draft without writes, chooses courses and saves the whole stay", %{
    conn: conn
  } do
    booking = menu_booking_fixture()
    recipe = CozyCheckout.RecipeFixtures.recipe_fixture()
    extra = CozyCheckout.RecipeFixtures.recipe_fixture()

    {:ok, view, _} =
      live(
        conn,
        "/admin/bookings/#{booking.id}/menu?return_to=%2Fadmin%2Fbookings%3Fshow_all%3Dtrue"
      )

    view |> element("#create-custom-menu") |> render_click()
    assert MenuPlanning.get_booking_menu(booking.id) == nil
    refute has_element?(view, "#editor-name")
    refute has_element?(view, "#editor-days")
    assert has_element?(view, "#menu-slot-0 legend", "08.01. 2027")
    view |> element("#menu-slot-0 button[phx-value-role='main']") |> render_click()
    view |> form("#booking-stay-editor-search", recipe_search: recipe.name) |> render_change()

    view
    |> element("#editor-recipe-#{recipe.id} button[phx-click='select_recipe']")
    |> render_click()

    view |> element("#menu-slot-0 button[phx-value-role='extra']") |> render_click()
    view |> form("#booking-stay-editor-search", recipe_search: extra.name) |> render_change()

    view
    |> element("#editor-recipe-#{extra.id} button[phx-click='select_recipe']")
    |> render_click()

    assert has_element?(view, "#booking-stay-editor[data-dirty='true']")
    assert has_element?(view, "[data-menu-cancel][href='/admin/bookings?show_all=true']")
    assert MenuPlanning.get_booking_menu(booking.id) == nil
    view |> form("#booking-stay-editor-form") |> render_submit()
    saved = MenuPlanning.get_booking_menu(booking.id)
    assert saved.menu_variant_id == nil
    assert length(saved.items) == 5
    assert hd(saved.items).recipe_id == recipe.id
    assert hd(hd(saved.items).recipe_supplements).recipe_id == extra.id
    assert has_element?(view, "#flash-success", "Menu uloženo")
    assert has_element?(view, "#booking-stay-editor[data-dirty='false']")
  end

  test "date changes keep old dishes until an explicitly confirmed schedule is saved", %{
    conn: conn
  } do
    booking = menu_booking_fixture()
    menu = assign_variant(booking, variant_fixture())
    {:ok, _} = Bookings.update_booking(booking, %{meal_plan: "half_board"})
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/menu")
    refute has_element?(view, "#booking-stay-editor")
    view |> element("#adjust-booking-schedule") |> render_click()
    assert has_element?(view, "#removed-menu-services", "Oběd")
    view |> form("#booking-stay-editor-form") |> render_submit()
    assert has_element?(view, "[role='alert']", "Potvrďte odstranění")
    assert length(MenuPlanning.get_booking_menu(booking.id).items) == length(menu.items)

    view
    |> form("#booking-stay-editor-form", editor: %{confirm_removed: "true"})
    |> render_submit()

    assert length(MenuPlanning.get_booking_menu(booking.id).items) == 4
    refute has_element?(view, "#booking-menu-stale")
  end

  test "a conflicting editor keeps the unsaved draft and reports a conflict", %{conn: conn} do
    booking = menu_booking_fixture()
    assign_variant(booking, variant_fixture())
    {:ok, first, _} = live(conn, "/admin/bookings/#{booking.id}/menu")
    {:ok, second, _} = live(conn, "/admin/bookings/#{booking.id}/menu")
    first |> element("#menu-slot-0 button[phx-click='toggle_note']") |> render_click()

    first
    |> form("#booking-stay-editor-form", editor: %{items: %{"0" => %{note: "Moje změna"}}})
    |> render_change()

    second |> form("#booking-stay-editor-form") |> render_submit()
    first |> form("#booking-stay-editor-form") |> render_submit()
    assert has_element?(first, "[role='alert']", "Menu mezitím změnil")
    assert has_element?(first, "textarea", "Moje změna")
    assert hd(MenuPlanning.get_booking_menu(booking.id).items).note == nil
  end

  test "planner and print retain all custom courses and expose unfinished service coverage", %{
    conn: conn
  } do
    week = Meals.start_of_week(Date.utc_today())
    booking = menu_booking_fixture(%{check_in_date: week, check_out_date: Date.add(week, 2)})
    main = CozyCheckout.RecipeFixtures.recipe_fixture()
    extra = CozyCheckout.RecipeFixtures.recipe_fixture()
    {:ok, proposal} = MenuPlanning.booking_draft(booking.id)

    rows =
      List.update_at(
        proposal.rows,
        0,
        &Map.merge(&1, %{"recipe_id" => main.id, "supplement_recipe_ids" => [extra.id]})
      )

    {:ok, _} =
      CozyCheckout.Meals.MenuRecipes.save_booking_menu(
        booking.id,
        %{"items" => rows},
        proposal.token
      )

    {:ok, planner, _} = live(conn, "/admin/meal-planner?week=#{week}")
    assert has_element?(planner, "#group-menus-#{week}-dinner", main.name)
    assert has_element?(planner, "#group-menus-#{week}-dinner", extra.name)
    assert has_element?(planner, "#portions-#{week}-dinner", "15 porcí")
    refute has_element?(planner, "#menu-coverage-#{week}-dinner", "Chybí menu")

    assert has_element?(
             planner,
             "#menu-coverage-#{Date.add(week, 1)}-dinner",
             "Chybí menu pro 15 porcí"
           )

    assert has_element?(
             planner,
             "#mobile-menu-coverage-#{Date.add(week, 1)}-dinner",
             "Chybí menu pro 15 porcí"
           )

    {:ok, printed, _} = live(conn, "/admin/meal-planner/print?week=#{week}")
    assert has_element?(printed, "#print-group-menus-#{week}-dinner", main.name)
    assert has_element?(printed, "#print-group-menus-#{week}-dinner", extra.name)
    assert has_element?(printed, "#print-portions-#{week}-dinner", "15 porcí")
    assert has_element?(printed, "#booking-menu-issues", "Chybí")

    assert has_element?(
             printed,
             "#print-group-menus-#{Date.add(week, 1)}-dinner",
             "Chybí hlavní recept"
           )
  end
end
