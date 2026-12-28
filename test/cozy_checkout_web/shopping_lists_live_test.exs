defmodule CozyCheckoutWeb.ShoppingListsLiveTest do
  use CozyCheckoutWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  import CozyCheckout.ShoppingFixtures
  alias CozyCheckout.Kitchen.{ShoppingList, ShoppingLists}
  alias CozyCheckoutWeb.AdminAuth

  setup %{conn: conn} do
    previous = Application.get_env(:cozy_checkout, :admin_pin_hash)
    Application.put_env(:cozy_checkout, :admin_pin_hash, AdminAuth.hash_pin("482731"))

    on_exit(fn ->
      if previous,
        do: Application.put_env(:cozy_checkout, :admin_pin_hash, previous),
        else: Application.delete_env(:cozy_checkout, :admin_pin_hash)
    end)

    {ingredient, recipe} = shopping_recipe()
    shopping_booking(recipe)
    {:ok, result} = ShoppingList.generate(~D[2027-01-08], ~D[2027-01-10])

    {:ok, list} =
      ShoppingLists.create(
        result,
        nil,
        [],
        %{},
        Ecto.UUID.generate(),
        ShoppingLists.signature(result)
      )

    {:ok, list} = ShoppingLists.get(list.id)

    {:ok,
     conn:
       Plug.Test.init_test_session(conn, %{AdminAuth.session_key() => System.system_time(:second)}),
     list: list,
     item: hd(list.items),
     ingredient: ingredient}
  end

  test "a menu calculation saves hidden rows and checks and can be reopened without dates", %{
    conn: conn
  } do
    {ingredient, recipe} = shopping_recipe()
    {extra_ingredient, extra} = shopping_recipe()
    variant = shopping_variant(recipe, %{}, extra)
    {:ok, result} = ShoppingList.generate_variant(variant.id, 12, 3)
    row = Enum.find(result.rows, &(&1.id == ingredient.id))

    path =
      "/admin/kitchen-shopping?" <>
        URI.encode_query(%{variant: variant.id, adults: 12, children: 3})

    {:ok, view, _} = live(conn, path)
    assert has_element?(view, "#save-shopping-list")

    render_change(view, "filter", %{
      "filter" => %{"search" => "hidden", "category" => "", "mode" => ""}
    })

    render_hook(view, "save_list", %{checks: %{ingredient.id => row.fingerprint}})
    {saved_path, _} = assert_redirect(view)
    id = saved_path |> String.split("/") |> List.last()
    {:ok, list} = ShoppingLists.get(id)
    assert length(list.items) == 2
    assert Enum.find(list.items, &(&1.ingredient_id == ingredient.id)).checked_at
    {:ok, detail, html} = live(conn, saved_path)
    assert html =~ variant.name
    assert html =~ "12 dospělých + 3 dětí"
    assert html =~ "Den 1"
    assert render(detail) =~ extra_ingredient.name
    refute render(detail) =~ ingredient.name
    render_change(detail, "filter", %{"view" => "all", "search" => ""})
    assert render(detail) =~ ingredient.name

    [href] =
      detail
      |> element("a", "Aktuální výpočet")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.attribute("href")

    assert URI.decode_query(URI.parse(href).query) == %{
             "variant" => variant.id,
             "adults" => "12",
             "children" => "3"
           }

    assert {:ok, _, _} = live(conn, href)
    {:ok, overview, _} = live(conn, "/admin/kitchen-shopping/lists")
    assert has_element?(overview, "a[href='#{saved_path}']", "3 dnů menu")
    response = get(conn, saved_path <> "/pdf?all=true")
    assert response.status == 200
    assert response.resp_body =~ "%PDF-"
  end

  test "changed menu sources refresh before saving and archived menus clear the old result", %{
    conn: conn
  } do
    {_, recipe} = shopping_recipe()
    variant = shopping_variant(recipe)

    {:ok, view, _} =
      live(
        conn,
        "/admin/kitchen-shopping?" <>
          URI.encode_query(%{variant: variant.id, adults: 10, children: 5})
      )

    {:ok, _} = CozyCheckout.Recipes.update_recipe(recipe, %{base_servings: "20"})
    render_hook(view, "save_list", %{checks: %{}})
    assert render(view) =~ "Podklady se změnily"
    refute_redirected(view)
    {:ok, _} = CozyCheckout.Meals.MenuPlanning.delete_variant(variant)
    render_hook(view, "save_list", %{checks: %{}})
    assert has_element?(view, "#shopping-range-error")
    refute has_element?(view, "#save-shopping-list")
  end

  test "current calculation link encodes ISO dates and preserves the saved booking scope", %{
    conn: conn,
    list: list,
    item: item
  } do
    booking_id = hd(item.snapshot["sources"])["booking_id"]
    {:ok, result} = ShoppingList.generate(list.start_date, list.end_date, booking_id)

    {:ok, scoped} =
      ShoppingLists.create(
        result,
        booking_id,
        [],
        %{},
        Ecto.UUID.generate(),
        ShoppingLists.signature(result)
      )

    for {saved, booking} <- [{list, ""}, {scoped, booking_id}] do
      {:ok, view, _} = live(conn, "/admin/kitchen-shopping/lists/#{saved.id}")

      [href] =
        view
        |> element("a", "Aktuální výpočet")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.attribute("href")

      assert URI.decode_query(URI.parse(href).query) == %{
               "from" => "2027-01-08",
               "to" => "2027-01-10",
               "booking" => booking
             }

      assert {:ok, _, _} = live(conn, href)
    end
  end

  test "save from filtered calculation includes hidden rows and valid checks", %{
    conn: conn,
    ingredient: ingredient
  } do
    {:ok, view, _} = live(conn, "/admin/kitchen-shopping?from=2027-01-08&to=2027-01-10")

    render_change(view, "filter", %{
      "filter" => %{"search" => "does not match", "category" => "", "mode" => ""}
    })

    {:ok, result} = ShoppingList.generate(~D[2027-01-08], ~D[2027-01-10])
    row = hd(result.rows)
    render_hook(view, "save_list", %{checks: %{ingredient.id => row.fingerprint}})
    {path, _} = assert_redirect(view)
    {:ok, detail, html} = live(conn, path)
    assert html =~ "Uložený seznam"
    refute render(detail) =~ ingredient.name
    render_change(detail, "filter", %{"view" => "all", "search" => ""})
    assert render(detail) =~ ingredient.name
  end

  test "edits persist across reopening; notes and stale proposals are retained", %{
    conn: conn,
    list: list,
    item: item
  } do
    path = "/admin/kitchen-shopping/lists/#{list.id}"
    {:ok, view, _} = live(conn, path)
    render_click(view, "edit", %{id: item.id})

    {:ok, _} =
      ShoppingLists.edit_item(list.id, item, %{
        "quantity" => "2",
        "unit" => "kg",
        "notes" => "Jiný admin"
      })

    proposal = %{"quantity" => "500", "unit" => "g", "notes" => "Moje akce"}
    render_submit(view, "save", %{"item" => proposal})
    assert render(view) =~ "Jiný admin"
    assert has_element?(view, "#item_notes", "Moje akce")
    render_submit(view, "save", %{"item" => proposal})
    refute has_element?(view, "#shopping-item-editor")
    {:ok, reopened, html} = live(conn, path)
    assert html =~ "Moje akce"
    assert html =~ "500 g"
    reopened |> element("#saved-item-#{item.id} [role=checkbox]") |> render_click()
    refute has_element?(reopened, "#saved-item-#{item.id}")
    {:ok, reloaded, _} = live(conn, path)
    refute has_element?(reloaded, "#saved-item-#{item.id}")
    render_change(reloaded, "filter", %{"view" => "all"})
    assert has_element?(reloaded, "#saved-item-#{item.id}")
  end

  test "removed rows can be restored and overview supports archive", %{
    conn: conn,
    list: list,
    item: item
  } do
    {:ok, view, _} = live(conn, "/admin/kitchen-shopping/lists/#{list.id}")
    render_click(view, "remove", %{id: item.id})
    refute has_element?(view, "#saved-item-#{item.id}")
    render_change(view, "filter", %{"view" => "removed"})
    assert has_element?(view, "#saved-item-#{item.id}")
    render_click(view, "restore", %{id: item.id})
    render_click(view, "archive")
    {:ok, overview, _} = live(conn, "/admin/kitchen-shopping/lists")
    refute has_element?(overview, "a[href='/admin/kitchen-shopping/lists/#{list.id}']")
    render_change(overview, "filter", %{"archived" => "true"})
    assert has_element?(overview, "a[href='/admin/kitchen-shopping/lists/#{list.id}']")
  end

  test "adding opens below the filters without a dialog and preserves the draft on repeated add",
       %{conn: conn, list: list} do
    {:ok, view, _} = live(conn, "/admin/kitchen-shopping/lists/#{list.id}")
    render_click(view, "add")
    assert has_element?(view, "#saved-shopping-filter + #shopping-add-item #shopping-item-form")
    refute has_element?(view, "[role=dialog]")

    for query <- ["", "Hledaná surovina"] do
      render_change(view, "search_ingredients", %{"ingredient_search" => %{"0" => query}})

      label =
        view
        |> element("button[phx-click=new_ingredient]")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.text()
        |> String.trim()

      assert label == "+ Nová surovina"
    end

    render_change(view, "draft", %{
      "item" => %{"quantity" => "2", "unit" => "kg", "notes" => "Rozepsaný nákup"}
    })

    render_click(view, "add")
    assert has_element?(view, "#item_notes", "Rozepsaný nákup")
    render_click(view, "cancel")
    refute has_element?(view, "#shopping-item-editor")
    {:ok, unchanged} = ShoppingLists.get(list.id)
    assert length(unchanged.items) == length(list.items)
  end

  test "saving an added item closes the form and reveals it even from a filtered removed view", %{
    conn: conn,
    list: list,
    ingredient: ingredient
  } do
    added = CozyCheckout.RecipeFixtures.ingredient_fixture(%{category_id: ingredient.category_id})
    {:ok, view, _} = live(conn, "/admin/kitchen-shopping/lists/#{list.id}")
    render_change(view, "filter", %{"view" => "removed", "search" => "Nenalezeno"})
    render_click(view, "add")
    render_click(view, "select_ingredient", %{id: added.id})

    render_submit(view, "save", %{
      "item" => %{
        "ingredient_id" => added.id,
        "quantity" => "1,5",
        "unit" => "kg",
        "notes" => "Obchod"
      }
    })

    {:ok, updated} = ShoppingLists.get(list.id)
    item = Enum.find(updated.items, &(&1.ingredient_id == added.id))
    refute has_element?(view, "#shopping-item-editor")
    assert has_element?(view, "#saved-item-#{item.id}", added.name)
    assert has_element?(view, "#saved-shopping-filter input[name=search][value='']")
    assert has_element?(view, "#saved-shopping-filter option[value=pending][selected]")
    item_id = item.id
    assert_push_event(view, "shopping-item-saved", %{id: ^item_id})
  end

  test "existing item edits stay inside their row through filtering and cancellation discards the draft",
       %{conn: conn, list: list, item: item} do
    {:ok, view, _} = live(conn, "/admin/kitchen-shopping/lists/#{list.id}")
    render_click(view, "edit", %{id: item.id})
    assert has_element?(view, "#saved-item-#{item.id} #shopping-item-form")
    refute has_element?(view, "[role=dialog]")
    refute has_element?(view, "#shopping-add-item")

    render_change(view, "draft", %{
      "item" => %{"quantity" => "1", "unit" => "kg", "notes" => "Neuložená poznámka"}
    })

    render_click(view, "edit", %{id: item.id})
    assert has_element?(view, "#item_notes", "Neuložená poznámka")
    render_change(view, "filter", %{"view" => "removed", "search" => "Nenalezeno"})
    assert has_element?(view, "#saved-item-#{item.id} #item_notes", "Neuložená poznámka")
    render_click(view, "cancel")
    refute has_element?(view, "#shopping-item-editor")
    refute has_element?(view, "#saved-item-#{item.id}")
    {:ok, unchanged} = ShoppingLists.get(list.id)
    assert hd(unchanged.items).notes == item.notes
    assert hd(unchanged.items).quantity == item.quantity
  end

  test "removing the edited item closes its editor and offers undo", %{
    conn: conn,
    list: list,
    item: item
  } do
    {:ok, view, _} = live(conn, "/admin/kitchen-shopping/lists/#{list.id}")
    render_click(view, "edit", %{id: item.id})
    render_click(view, "remove", %{id: item.id})
    refute has_element?(view, "#shopping-item-editor")
    refute has_element?(view, "#saved-item-#{item.id}")
    assert has_element?(view, "button[phx-click=restore][phx-value-id='#{item.id}']", "Vrátit")
  end

  test "catalog selection opens existing editor and inline ingredient creation rolls back on error",
       %{conn: conn, list: list, item: item, ingredient: ingredient} do
    {:ok, view, _} = live(conn, "/admin/kitchen-shopping/lists/#{list.id}")
    render_click(view, "add")
    render_click(view, "select_ingredient", %{id: ingredient.id})
    assert has_element?(view, "#saved-item-#{item.id} #shopping-item-form")
    refute has_element?(view, "#shopping-add-item")

    assert has_element?(
             view,
             "#item_quantity[value='#{Decimal.to_string(item.quantity, :normal)}']"
           )

    render_click(view, "cancel")
    render_click(view, "add")

    render_change(view, "search_ingredients", %{
      "ingredient_search" => %{"0" => "Nová testovací surovina"}
    })

    render_click(view, "new_ingredient")
    assert has_element?(view, "#item_name[value='Nová testovací surovina']")

    attrs = %{
      "name" => "Nová testovací surovina",
      "base_unit" => "l",
      "category_id" => ingredient.category_id,
      "quantity" => "0",
      "unit" => "ml",
      "notes" => "Rozepsaná poznámka"
    }

    render_submit(view, "save", %{"item" => attrs})
    assert has_element?(view, "#item_notes", "Rozepsaná poznámka")
    refute CozyCheckout.Repo.get_by(CozyCheckout.Recipes.Ingredient, name: attrs["name"])
    render_submit(view, "save", %{"item" => %{attrs | "quantity" => "250"}})
    refute has_element?(view, "#shopping-item-editor")
    assert render(view) =~ "Nová testovací surovina"
    assert render(view) =~ "250 ml"
  end

  test "all saved routes require the admin PIN", %{list: list} do
    for path <- [
          "/admin/kitchen-shopping/lists",
          "/admin/kitchen-shopping/lists/#{list.id}",
          "/admin/kitchen-shopping/lists/#{list.id}/pdf"
        ] do
      conn = Phoenix.ConnTest.build_conn() |> get(path)
      assert redirected_to(conn) =~ "/admin/login"
    end
  end

  test "unknown and malformed PDF IDs return 404 privately", %{conn: conn} do
    for id <- [Ecto.UUID.generate(), "not-a-uuid"] do
      response = get(conn, "/admin/kitchen-shopping/lists/#{id}/pdf")
      assert response.status == 404
      assert get_resp_header(response, "cache-control") == ["private, no-store"]
    end
  end

  test "saved PDF endpoint renders stored data", %{conn: conn, list: list, item: item} do
    {:ok, _} =
      ShoppingLists.edit_item(list.id, item, %{
        "quantity" => "1",
        "unit" => "kg",
        "notes" => "Obchod, akční cena"
      })

    response = get(conn, "/admin/kitchen-shopping/lists/#{list.id}/pdf")
    assert response.status == 200
    assert response.resp_body =~ "%PDF-"
    assert get_resp_header(response, "cache-control") == ["private, no-store"]
  end
end
