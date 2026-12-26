defmodule CozyCheckoutWeb.RecipesLiveTest do
  use CozyCheckoutWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  import CozyCheckout.RecipeFixtures
  import CozyCheckout.MenuFixtures
  alias CozyCheckout.Recipes
  alias CozyCheckout.Recipes.Links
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

  test "recipe costing saves a shared estimate and recalculates adult and child portions", %{
    conn: conn
  } do
    ingredient = ingredient_fixture(%{name: "Mouka pro kalkulaci"})
    recipe = recipe_fixture(ingredient)
    other = recipe_fixture(ingredient)

    {:ok, _} =
      Recipes.update_settings(Recipes.settings(), %{
        hot_child_factor: "0.5",
        breakfast_child_factor: "0.8"
      })

    {:ok, detail, _} = live(conn, "/admin/recipes/#{recipe.id}")
    assert has_element?(detail, "#recipe-costs[href='/admin/recipes/#{recipe.id}/costs']")
    refute has_element?(detail, "#recipe-portion-costs")

    {:ok, view, _} = live(conn, "/admin/recipes/#{recipe.id}/costs")
    assert has_element?(view, "#incomplete-costs")
    assert has_element?(view, "#missing-price-#{ingredient.id}")

    view |> form("#estimate-#{ingredient.id}", price: %{unit_price: "100,50"}) |> render_submit()
    refute has_element?(view, "#incomplete-costs")
    refute has_element?(view, "#missing-price-#{ingredient.id}")
    assert has_element?(view, "#adult-cost", "20.10 CZK")
    assert has_element?(view, "#recipe-portion-costs", "10.05 CZK")
    assert has_element?(view, "#recipe-portion-costs", "16.08 CZK")
    assert has_element?(view, "#ingredient-cost-#{ingredient.id}", "Ruční odhad")
    refute render(view) =~ "Ruční odhad ceny:"

    price = CozyCheckout.KitchenCosts.price_for(ingredient.id, Date.utc_today())
    assert Decimal.equal?(price.unit_price, "100.50")
    assert price.valid_from == Date.utc_today()
    assert price.warnings == []
    {:ok, shared, _} = live(conn, "/admin/recipes/#{other.id}/costs")
    assert has_element?(shared, "#adult-cost", "20.10 CZK")
  end

  test "recipe costing preserves invalid drafts and rejects prices for unrelated ingredients", %{
    conn: conn
  } do
    ingredient = ingredient_fixture()
    unrelated = ingredient_fixture()
    recipe = recipe_fixture(ingredient)
    {:ok, view, _} = live(conn, "/admin/recipes/#{recipe.id}/costs")

    for value <- ["0", "-10", "není cena"] do
      view |> form("#estimate-#{ingredient.id}", price: %{unit_price: value}) |> render_submit()
      assert has_element?(view, "#estimate-error-#{ingredient.id}")
      assert has_element?(view, "#estimate-value-#{ingredient.id}[value='#{value}']")
      assert has_element?(view, "#incomplete-costs")
    end

    render_submit(view, "save_estimate", %{
      "price" => %{"ingredient_id" => unrelated.id, "unit_price" => "100"}
    })

    assert CozyCheckout.KitchenCosts.price_for(unrelated.id, Date.utc_today()).source == "missing"
  end

  test "recipe costing separates missing prices, ignores zero quantities and orders costs", %{
    conn: conn
  } do
    expensive = ingredient_fixture(%{name: "Drahá surovina"})
    cheap = ingredient_fixture(%{name: "Levná surovina"})
    missing = ingredient_fixture()
    unused = ingredient_fixture()

    recipe =
      recipe_fixture(expensive, %{
        base_servings: "1",
        lines: [
          %{ingredient_id: cheap.id, quantity: "1", unit: "kg"},
          %{ingredient_id: expensive.id, quantity: "1", unit: "kg"},
          %{ingredient_id: missing.id, quantity: "1", unit: "kg"},
          %{ingredient_id: unused.id, quantity: "0", unit: "kg"}
        ]
      })

    for {ingredient, price} <- [{cheap, "10"}, {expensive, "100"}] do
      {:ok, _} =
        CozyCheckout.KitchenCosts.create_manual_price(%{
          ingredient_id: ingredient.id,
          unit_price: price,
          valid_from: Date.utc_today(),
          note: "Test"
        })
    end

    {:ok, view, _} = live(conn, "/admin/recipes/#{recipe.id}/costs")
    assert has_element?(view, "#adult-cost", "110.00 CZK")
    assert has_element?(view, "#incomplete-costs")

    assert has_element?(
             view,
             "#ingredient-costs tbody tr:first-child#ingredient-cost-#{expensive.id}"
           )

    assert has_element?(view, "#missing-price-#{missing.id}")
    refute has_element?(view, "#missing-price-#{unused.id}")
    assert has_element?(view, "#ingredient-cost-#{unused.id}", "Nulové množství")
  end

  test "recipe costing requires the admin session", %{conn: conn} do
    recipe = recipe_fixture()
    conn = Plug.Conn.clear_session(conn)

    assert {:error, {:redirect, %{to: "/admin/login"}}} =
             live(conn, "/admin/recipes/#{recipe.id}/costs")
  end

  test "library searches without accents and recipe detail recalculates adults and children", %{
    conn: conn
  } do
    ingredient = ingredient_fixture(%{name: "Červená čočka pro UI"})
    recipe = recipe_fixture(ingredient, %{name: "Čočková polévka pro UI"})
    {:ok, view, _} = live(conn, "/admin/recipes")
    assert has_element?(view, "#recipes-#{recipe.id}")
    view |> form("#recipe-search-form", search: "cockova polevka pro ui") |> render_change()
    assert has_element?(view, "#recipe-count", "1 recept")
    assert has_element?(view, "#recipes-#{recipe.id}")
    view |> form("#recipe-search-form", search: "neexistujici_recept_abc") |> render_change()
    refute has_element?(view, "#recipes-#{recipe.id}")

    {:ok, detail, _} = live(conn, "/admin/recipes/#{recipe.id}")

    detail
    |> form("#recipe-calculator", calculator: %{adults: "10", children: "5", percent: "70"})
    |> render_change()

    assert has_element?(detail, "#print-recipe[href*='/pdf?']", "Vytisknout recept")

    for value <- ["adults=10", "children=5", "percent=70"] do
      assert has_element?(detail, "#print-recipe[href*='#{value}']")
    end

    assert has_element?(detail, ".recipe-print-portions", "10 dospělých · 5 dětí")
    assert has_element?(detail, "#actual-portions", "15")
    assert has_element?(detail, "#consumption-#{ingredient.id}", "2,7 kg")

    detail
    |> form("#recipe-calculator", calculator: %{adults: "-1", children: "5", percent: "70"})
    |> render_change()

    assert has_element?(detail, "#calculator-error")
    refute has_element?(detail, "#print-recipe")
  end

  test "recipe creation, nested line removal and editing preserve entered values", %{conn: conn} do
    ingredient = ingredient_fixture()
    {:ok, view, _} = live(conn, "/admin/recipes/new")

    params = %{
      name: "Recept z formuláře",
      base_servings: "10",
      lines: %{"0" => %{ingredient_id: ingredient.id, quantity: "500", unit: "g"}}
    }

    view |> form("#recipe-form", recipe: params) |> render_change()
    view |> element("#add-recipe-line") |> render_click()
    assert has_element?(view, "#recipe_lines_1_quantity")
    view |> element("button[phx-click='remove_line'][phx-value-index='1']") |> render_click()
    refute has_element?(view, "#recipe_lines_1_quantity")
    assert has_element?(view, "#recipe_name[value='Recept z formuláře']")
    view |> form("#recipe-form") |> render_submit()
    [recipe] = Recipes.list_recipes("Recept z formuláře")
    assert_redirect(view, "/admin/recipes/#{recipe.id}")
    assert Decimal.equal?(hd(recipe.lines).quantity, "500")

    {:ok, editor, _} = live(conn, "/admin/recipes/#{recipe.id}/edit")

    editor
    |> form("#recipe-form", recipe: %{name: "Upravený recept z formuláře"})
    |> render_submit()

    assert_redirect(editor, "/admin/recipes/#{recipe.id}")
    assert Recipes.get_recipe!(recipe.id).name == "Upravený recept z formuláře"
  end

  test "invalid recipe shows inline errors and does not save", %{conn: conn} do
    ingredient = ingredient_fixture()
    {:ok, view, _} = live(conn, "/admin/recipes/new")

    view
    |> form("#recipe-form",
      recipe: %{
        name: "Chybný recept UI",
        base_servings: "10",
        lines: %{"0" => %{ingredient_id: ingredient.id, quantity: "1", unit: "l"}}
      }
    )
    |> render_submit()

    assert has_element?(view, "#recipe-form", "Jednotka neodpovídá")
    assert Recipes.list_recipes("Chybný recept UI") == []
  end

  test "ingredient modal creates and searches, and prevents a used base unit change", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/admin/ingredients/new")

    view
    |> form("#ingredient-form",
      ingredient: %{
        name: "Nová UI surovina",
        category_id: Enum.find(Recipes.list_ingredient_categories(), &(&1.name == "Zelenina")).id,
        base_unit: "kg"
      }
    )
    |> render_submit()

    assert_patch(view, "/admin/ingredients")
    assert has_element?(view, "#flash-success .bg-emerald-50", "Surovina uložena")
    refute has_element?(view, "#flash-error")
    [ingredient] = Recipes.list_ingredients("Nová UI surovina")
    assert has_element?(view, "#ingredients-#{ingredient.id}")
    recipe_fixture(ingredient)
    view |> element("#ingredients-#{ingredient.id} a") |> render_click()
    view |> form("#ingredient-form", ingredient: %{base_unit: "l"}) |> render_submit()
    assert has_element?(view, "#ingredient-form", "Jednotku používané suroviny nelze změnit")
  end

  test "portion settings accept percentages but leave actual portions independent", %{conn: conn} do
    {:ok, view, _} = live(conn, "/admin/recipes")
    result = view |> element("#portion-settings") |> render_click()
    {:ok, view, _} = follow_redirect(result, conn, "/admin/meal-planner/portion-settings")
    assert has_element?(view, "#portion-settings-form")

    view
    |> form("#portion-settings-form", portions: %{hot: "50", breakfast: "80"})
    |> render_submit()

    assert has_element?(view, "#portion-settings-form")
    assert has_element?(view, "#flash-success .bg-emerald-50", "Velikost dětských porcí uložena")
    assert Decimal.equal?(Recipes.settings().hot_child_factor, "0.5")
    assert Decimal.equal?(Recipes.settings().breakfast_child_factor, "0.8")
  end

  test "booking consumption detail includes main and supplement and links to the shared editor",
       %{conn: conn} do
    ingredient = ingredient_fixture()
    recipe = recipe_fixture(ingredient)
    extra = recipe_fixture(ingredient)
    variant = variant_fixture()
    item = hd(variant.items)
    {:ok, _} = Links.save("variant", item.id, recipe.id, [extra.id], Links.version(item))
    booking = menu_booking_fixture()
    menu = assign_variant(booking, CozyCheckout.Meals.MenuPlanning.get_variant!(variant.id))
    saved = hd(menu.items)
    {:ok, group, _} = live(conn, "/admin/recipes/menu/booking/#{saved.id}")
    assert has_element?(group, "#menu-consumption", "15 porcí pro výdej")
    assert has_element?(group, "#menu-consumption-#{ingredient.id}", "5,4 kg")
    assert has_element?(group, "#edit-menu-recipes[href*='edit_item=']")
    refute has_element?(group, "#save-recipe-links")
  end

  test "stale booking blocks ingredient calculation and saving", %{conn: conn} do
    booking = menu_booking_fixture()
    item = hd(assign_variant(booking, variant_fixture()).items)
    {:ok, _} = CozyCheckout.Bookings.update_booking(booking, %{last_meal: "lunch"})
    {:ok, view, _} = live(conn, "/admin/recipes/menu/booking/#{item.id}")
    assert has_element?(view, "#recipe-link-blocked")
    refute has_element?(view, "#save-recipe-links")
    refute has_element?(view, "#menu-consumption")
  end

  test "recipe and ingredient routes require admin login" do
    conn = Phoenix.ConnTest.build_conn()

    for route <- [
          "/admin/recipes",
          "/admin/recipes/new",
          "/admin/ingredients",
          "/admin/ingredient-categories",
          "/admin/ingredient-categories/new"
        ] do
      assert {:error, {:redirect, %{to: "/admin/login"}}} = live(conn, route)
    end
  end

  test "new ingredient can be created inline without losing a drafted recipe", %{conn: conn} do
    {:ok, view, _} = live(conn, "/admin/recipes/new")

    view
    |> form("#recipe-form", recipe: %{name: "Rozpracovaný recept", base_servings: "8"})
    |> render_change()

    view |> element("#quick-new-ingredient") |> render_click()

    view
    |> form("#quick-ingredient-form",
      ingredient: %{
        name: "Inline UI surovina",
        category_id: Enum.find(Recipes.list_ingredient_categories(), &(&1.name == "Mléčné")).id,
        base_unit: "l"
      }
    )
    |> render_submit()

    [ingredient] = Recipes.list_ingredients("Inline UI surovina")
    refute has_element?(view, "#quick-ingredient-form")
    assert has_element?(view, "#recipe_name[value='Rozpracovaný recept']")

    assert has_element?(
             view,
             "#recipe_lines_0_ingredient_id option[value='#{ingredient.id}'][selected]"
           )

    assert has_element?(view, "#recipe_lines_0_unit option[value='l'][selected]")

    view
    |> form("#recipe-form", recipe: %{lines: %{"0" => %{quantity: "1.25"}}})
    |> render_submit()

    [recipe] = Recipes.list_recipes("Rozpracovaný recept")
    assert_redirect(view, "/admin/recipes/#{recipe.id}")
    assert hd(recipe.lines).ingredient_id == ingredient.id
  end

  test "source attribution stays plain text unless it is a valid web URL", %{conn: conn} do
    recipe =
      recipe_fixture(ingredient_fixture(), %{source_reference: "Mr. Cook - vlastní recept"})

    {:ok, view, _} = live(conn, "/admin/recipes/#{recipe.id}")
    assert has_element?(view, "#recipe-source-attribution", "Mr. Cook")
    refute has_element?(view, "a[href='Mr. Cook - vlastní recept']")
    assert is_nil(Recipes.source_url(%{source_reference: "javascript:alert(1)"}))

    assert Recipes.source_url(%{source_reference: "https://example.com/recept"}) ==
             "https://example.com/recept"
  end

  test "removing persisted ingredient lines keeps edits and saves the remaining line", %{
    conn: conn
  } do
    ingredient = ingredient_fixture()

    recipe =
      recipe_fixture(ingredient, %{
        lines: [
          %{ingredient_id: ingredient.id, quantity: "1", unit: "kg"},
          %{ingredient_id: ingredient.id, quantity: "2", unit: "kg"},
          %{ingredient_id: ingredient.id, quantity: "3", unit: "kg"}
        ]
      })

    last_id = List.last(recipe.lines).id
    {:ok, view, _} = live(conn, "/admin/recipes/#{recipe.id}/edit")

    view
    |> form("#recipe-form",
      recipe: %{notes: "Zachovat poznámku", lines: %{"2" => %{quantity: "4"}}}
    )
    |> render_change()

    view |> element("button[phx-click='remove_line'][phx-value-index='0']") |> render_click()
    view |> element("button[phx-click='remove_line'][phx-value-index='0']") |> render_click()
    refute has_element?(view, "#recipe_lines_1_quantity")
    view |> form("#recipe-form") |> render_submit()
    assert_redirect(view, "/admin/recipes/#{recipe.id}")
    saved = Recipes.get_recipe!(recipe.id)
    assert [line] = saved.lines
    assert line.id == last_id
    assert Decimal.equal?(line.quantity, "4")
    assert saved.notes == "Zachovat poznámku"
  end

  test "removing the last ingredient shows an error and allows adding a replacement", %{
    conn: conn
  } do
    ingredient = ingredient_fixture()
    recipe = recipe_fixture(ingredient)
    {:ok, view, _} = live(conn, "/admin/recipes/#{recipe.id}/edit")

    view |> element("button[phx-click='remove_line'][phx-value-index='0']") |> render_click()
    refute has_element?(view, "#recipe_lines_0_quantity")
    view |> form("#recipe-form", recipe: %{notes: "Bez surovin"}) |> render_change()
    refute has_element?(view, "#recipe_lines_0_quantity")
    view |> form("#recipe-form") |> render_submit()

    assert has_element?(
             view,
             "#recipe-lines-errors[role='alert']",
             "Přidejte alespoň jednu surovinu"
           )

    assert Recipes.get_recipe!(recipe.id).lines == recipe.lines

    view |> element("#add-recipe-line") |> render_click()

    view
    |> form("#recipe-form",
      recipe: %{
        lines: %{
          "0" => %{
            ingredient_id: ingredient.id,
            quantity: "5",
            unit: "kg"
          }
        }
      }
    )
    |> render_submit()

    assert_redirect(view, "/admin/recipes/#{recipe.id}")
    assert [line] = Recipes.get_recipe!(recipe.id).lines
    assert line.id != hd(recipe.lines).id
    assert Decimal.equal?(line.quantity, "5")
  end

  test "ingredient picker exposes search controls and preserves archived ingredients only in existing lines",
       %{conn: conn} do
    ingredient = ingredient_fixture(%{name: "Červená čočka výběr"})
    archived = ingredient_fixture(%{name: "Archivovaná surovina výběr"})
    recipe = recipe_fixture(archived)
    {:ok, _} = Recipes.archive_ingredient(archived)

    {:ok, editor, _} = live(conn, "/admin/recipes/#{recipe.id}/edit")

    assert has_element?(
             editor,
             "#recipe_lines_0_ingredient_id-picker"
           )

    assert has_element?(
             editor,
             "#recipe_lines_0_ingredient_id-search[phx-change='search_ingredients'][phx-debounce='150']"
           )

    assert has_element?(editor, "#recipe_lines_0_ingredient_id-search[aria-expanded='false']")

    assert has_element?(
             editor,
             "#recipe_lines_0_ingredient_id option[value='#{archived.id}'][selected]"
           )

    assert has_element?(
             editor,
             "#recipe_lines_0_ingredient_id option[value='#{ingredient.id}']",
             ingredient.name
           )

    editor |> element("#add-recipe-line") |> render_click()
    refute has_element?(editor, "#recipe_lines_1_ingredient_id option[value='#{archived.id}']")

    assert has_element?(
             editor,
             "#recipe_lines_1_ingredient_id-search[phx-change='search_ingredients']"
           )
  end

  test "recipe save shows a green success confirmation after navigation", %{conn: conn} do
    recipe = recipe_fixture(ingredient_fixture())
    {:ok, editor, _} = live(conn, "/admin/recipes/#{recipe.id}/edit")
    result = editor |> form("#recipe-form", recipe: %{notes: "Úspěšná úprava"}) |> render_submit()
    {:ok, detail, _} = follow_redirect(result, conn, "/admin/recipes/#{recipe.id}")
    assert has_element?(detail, "#flash-success .bg-emerald-50", "Recept uložen")
    refute has_element?(detail, "#flash-error")
    detail |> element("#flash-success") |> render_click()
    refute has_element?(detail, "#flash-success")
  end

  test "LiveView ingredient search ignores accents, selects a result and preserves drafted quantities",
       %{conn: conn} do
    ingredient = ingredient_fixture(%{name: "Červená čočka hledání"})
    milk = ingredient_fixture(%{name: "Čerstvé mléko hledání", base_unit: "l"})
    archived = ingredient_fixture(%{name: "Červená čočka archiv hledání"})
    {:ok, _} = Recipes.archive_ingredient(archived)
    {:ok, view, _} = live(conn, "/admin/recipes/new")

    view
    |> form("#recipe-form",
      recipe: %{
        name: "Recept s hledáním",
        base_servings: "4",
        notes: "Zachovat",
        lines: %{"0" => %{quantity: "500", unit: "g"}}
      }
    )
    |> render_change()

    view
    |> element("#recipe_lines_0_ingredient_id-search")
    |> render_change(%{
      "ingredient_search" => %{"0" => "hledani cocka cervena"},
      "_target" => ["ingredient_search", "0"]
    })

    assert has_element?(view, "#recipe_lines_0_ingredient_id-option-#{ingredient.id}")
    refute has_element?(view, "#recipe_lines_0_ingredient_id-option-#{milk.id}")
    refute has_element?(view, "#recipe_lines_0_ingredient_id-option-#{archived.id}")
    assert has_element?(view, "#recipe_lines_0_quantity[value='500']")
    view |> element("#recipe_lines_0_ingredient_id-option-#{ingredient.id}") |> render_click()
    assert has_element?(view, "#recipe_lines_0_ingredient_id-search[value='#{ingredient.name}']")
    assert has_element?(view, "#recipe_lines_0_unit option[value='g'][selected]")
    refute has_element?(view, "#recipe_lines_0_ingredient_id-options")
    view |> form("#recipe-form") |> render_submit()
    [recipe] = Recipes.list_recipes("Recept s hledáním")
    assert recipe.notes == "Zachovat"
    assert hd(recipe.lines).ingredient_id == ingredient.id
    assert Decimal.equal?(hd(recipe.lines).quantity, "500")
  end

  test "a typed search never silently saves the previous ingredient, and empty results can be corrected",
       %{conn: conn} do
    ingredient = ingredient_fixture()
    milk = ingredient_fixture(%{name: "Čerstvé mléko náhrada", base_unit: "l"})
    recipe = recipe_fixture(ingredient)
    {:ok, view, _} = live(conn, "/admin/recipes/#{recipe.id}/edit")

    view
    |> element("#recipe_lines_0_ingredient_id-search")
    |> render_change(%{
      "ingredient_search" => %{"0" => "neexistujici_surovina"},
      "_target" => ["ingredient_search", "0"]
    })

    assert has_element?(
             view,
             "#recipe_lines_0_ingredient_id-options",
             "Žádná surovina nenalezena"
           )

    view |> form("#recipe-form") |> render_submit()

    assert has_element?(
             view,
             "#recipe_lines_0_ingredient_id-error[role='alert']",
             "Vyberte surovinu z nabídky"
           )

    assert hd(Recipes.get_recipe!(recipe.id).lines).ingredient_id == ingredient.id

    view
    |> element("#recipe_lines_0_ingredient_id-search")
    |> render_change(%{
      "ingredient_search" => %{"0" => "cerstve mleko nahrada"},
      "_target" => ["ingredient_search", "0"]
    })

    view |> element("#recipe_lines_0_ingredient_id-option-#{milk.id}") |> render_click()
    assert has_element?(view, "#recipe_lines_0_unit option[value='l'][selected]")
    view |> form("#recipe-form") |> render_submit()
    assert_redirect(view, "/admin/recipes/#{recipe.id}")
    assert hd(Recipes.get_recipe!(recipe.id).lines).ingredient_id == milk.id
  end

  test "a searched ingredient in a newly added line survives removing an earlier persisted line",
       %{conn: conn} do
    recipe = recipe_fixture(ingredient_fixture())
    milk = ingredient_fixture(%{name: "Mléko pro nový řádek", base_unit: "l"})
    {:ok, view, _} = live(conn, "/admin/recipes/#{recipe.id}/edit")
    view |> element("#add-recipe-line") |> render_click()

    view
    |> form("#recipe-form", recipe: %{lines: %{"1" => %{quantity: "2.5"}}})
    |> render_change()

    view
    |> element("#recipe_lines_1_ingredient_id-search")
    |> render_change(%{
      "ingredient_search" => %{"1" => "mleko novy radek"},
      "_target" => ["ingredient_search", "1"]
    })

    view |> element("#recipe_lines_1_ingredient_id-option-#{milk.id}") |> render_click()
    view |> element("button[phx-click='remove_line'][phx-value-index='0']") |> render_click()
    assert has_element?(view, "#recipe_lines_0_ingredient_id-search[value='#{milk.name}']")
    assert has_element?(view, "#recipe_lines_0_quantity[value='2.5']")
    view |> form("#recipe-form") |> render_submit()
    assert_redirect(view, "/admin/recipes/#{recipe.id}")
    assert [line] = Recipes.get_recipe!(recipe.id).lines
    assert line.ingredient_id == milk.id
    assert line.unit == "l"
    assert Decimal.equal?(line.quantity, "2.5")
  end

  test "recipe index previews ingredient names, amounts and line notes without opening a detail",
       %{conn: conn} do
    ingredient = ingredient_fixture(%{name: "Čočka do náhledu"})

    recipe =
      recipe_fixture(ingredient, %{
        name: "Náhled receptu",
        lines: [
          %{ingredient_id: ingredient.id, quantity: "0.125", unit: "kg", notes: "Propláchnout"}
        ]
      })

    {:ok, view, _} = live(conn, "/admin/recipes")

    assert has_element?(
             view,
             "#recipe-ingredients-#{recipe.id}[phx-hook='MenuPreview'] summary",
             "Náhled surovin"
           )

    assert has_element?(view, "#recipe-ingredients-#{recipe.id}", "Čočka do náhledu")
    assert has_element?(view, "#recipe-ingredients-#{recipe.id}", "125 g")
    assert has_element?(view, "#recipe-ingredients-#{recipe.id}", "Propláchnout")
    view |> form("#recipe-search-form", search: recipe.name) |> render_change()
    assert has_element?(view, "#recipe-ingredients-#{recipe.id}", "Čočka do náhledu")
  end

  test "recipe form selects and removes a pictogram without assigning one by default", %{
    conn: conn
  } do
    recipe = recipe_fixture()
    {:ok, editor, _} = live(conn, "/admin/recipes/#{recipe.id}/edit")
    assert has_element?(editor, "#recipe-pictogram-picker input[value=''][checked]")

    assert Enum.count(
             editor
             |> element("#recipe-pictogram-picker")
             |> render()
             |> LazyHTML.from_fragment()
             |> LazyHTML.query("input[type=radio]")
           ) == 16

    editor |> form("#recipe-form", recipe: %{pictogram: "soup"}) |> render_submit()
    assert Recipes.get_recipe!(recipe.id).pictogram == "soup"
    {:ok, index, _} = live(conn, "/admin/recipes")

    assert has_element?(
             index,
             "#recipes-#{recipe.id} img[alt='Polévka'][src='/images/recipes/pictograms/soup.svg']"
           )

    {:ok, editor, _} = live(conn, "/admin/recipes/#{recipe.id}/edit")
    editor |> form("#recipe-form", recipe: %{pictogram: ""}) |> render_submit()
    assert is_nil(Recipes.get_recipe!(recipe.id).pictogram)
  end

  test "category management supports manual reassignment of archived ingredients without merging",
       %{conn: conn} do
    source = ingredient_category_fixture()
    target = ingredient_category_fixture()
    ingredient = ingredient_fixture(%{category_id: source.id})
    assert {:ok, _} = Recipes.archive_ingredient(ingredient)
    {:ok, view, _} = live(conn, "/admin/ingredient-categories")
    assert has_element?(view, "#category-#{source.id}", "1 surovin")
    view |> element("#category-#{source.id} button[phx-click=archive]") |> render_click()
    assert has_element?(view, "#flash-error", "Nejprve přesuňte")

    {:ok, ingredients, _} =
      live(conn, "/admin/ingredients?#{URI.encode_query(%{category: source.id, archived: true})}")

    assert has_element?(ingredients, "#ingredients-#{ingredient.id}", "Archivovaná")
    ingredients |> element("#ingredients-#{ingredient.id} a") |> render_click()
    assert URI.parse(assert_patch(ingredients)).path == "/admin/ingredients/#{ingredient.id}/edit"

    ingredients
    |> form("#ingredient-form", ingredient: %{category_id: target.id})
    |> render_submit()

    path = assert_patch(ingredients)
    assert URI.parse(path).path == "/admin/ingredients"

    assert URI.decode_query(URI.parse(path).query) == %{
             "category" => source.id,
             "archived" => "true"
           }

    refute has_element?(ingredients, "#ingredients-#{ingredient.id}")
    assert Recipes.get_ingredient!(ingredient.id).category_id == target.id

    view |> element("#category-#{source.id} button[phx-click=archive]") |> render_click()
    assert has_element?(view, "#category-#{source.id}", "Archivovaná")
    view |> element("#category-#{source.id} button[phx-click=restore]") |> render_click()
    refute has_element?(view, "#category-#{source.id}", "Archivovaná")
    assert Recipes.get_ingredient_category!(target.id).name == target.name
  end

  test "categories can be created and renamed; a duplicate keeps the form open", %{conn: conn} do
    existing = ingredient_category_fixture()
    {:ok, view, _} = live(conn, "/admin/ingredient-categories/new")

    view
    |> form("#ingredient-category-form",
      ingredient_category: %{name: String.upcase(existing.name)}
    )
    |> render_submit()

    assert has_element?(view, "#ingredient-category-form", "již existuje")
    name = "Nová UI kategorie #{System.unique_integer([:positive])}"

    view
    |> form("#ingredient-category-form", ingredient_category: %{name: name})
    |> render_submit()

    assert_patch(view, "/admin/ingredient-categories")
    category = Enum.find(Recipes.list_ingredient_categories(), &(&1.name == name))
    assert has_element?(view, "#category-#{category.id}", name)
    view |> element("#category-#{category.id} a", "Upravit") |> render_click()

    view
    |> form("#ingredient-category-form", ingredient_category: %{name: name <> " upravená"})
    |> render_submit()

    assert_patch(view, "/admin/ingredient-categories")
    assert has_element?(view, "#category-#{category.id}", name <> " upravená")
  end

  test "inline category creation selects it and survives parent validation without losing the ingredient draft",
       %{conn: conn} do
    {:ok, view, _} = live(conn, "/admin/ingredients/new")

    view
    |> form("#ingredient-form", ingredient: %{name: "Rozepsaná surovina UI", base_unit: "l"})
    |> render_change()

    view |> element("#ingredient-category-picker button", "Přidat kategorii") |> render_click()
    category_name = "Nová kategorie ve formuláři #{System.unique_integer([:positive])}"

    view
    |> element("#ingredient-category-picker-new-name")
    |> render_change(%{"new_category_name" => category_name})

    view |> element("#ingredient-category-picker button", "Vytvořit a vybrat") |> render_click()
    category = Enum.find(Recipes.list_ingredient_categories(), &(&1.name == category_name))
    assert has_element?(view, "#ingredient_category_id option[value='#{category.id}'][selected]")

    view
    |> form("#ingredient-form", ingredient: %{notes: "Poznámka po výběru"})
    |> render_change()

    assert has_element?(view, "#ingredient_name[value='Rozepsaná surovina UI']")
    assert has_element?(view, "#ingredient_category_id option[value='#{category.id}'][selected]")
    view |> form("#ingredient-form") |> render_submit()
    assert_patch(view, "/admin/ingredients")
    [saved] = Recipes.list_ingredients("Rozepsaná surovina UI")
    assert saved.category_id == category.id
    assert saved.base_unit == "l"
    assert saved.notes == "Poznámka po výběru"
  end

  test "category picker searches a large catalogue without accents and requires an actual selection",
       %{conn: conn} do
    suffix = 3131

    # The shared suffix contains "31"; use a distinct word for the selected item
    # so substring search cannot match every option through the common suffix.
    categories =
      for index <- 1..31 do
        name =
          if index == 31,
            do: "Výběr #{suffix} výjimečná",
            else: "Výběr #{suffix} položka #{index}"

        ingredient_category_fixture(%{name: name})
      end

    selected = List.last(categories)
    {:ok, view, _} = live(conn, "/admin/ingredients/new")
    view |> element("#ingredient_category_id-search") |> render_focus()

    view
    |> element("#ingredient_category_id-search")
    |> render_change(%{"category_search" => %{"0" => Recipes.normalize(selected.name)}})

    assert has_element?(view, "#ingredient_category_id-option-#{selected.id}")
    refute has_element?(view, "#ingredient_category_id-option-#{hd(categories).id}")
    view |> element("#ingredient_category_id-option-#{selected.id}") |> render_click()
    assert has_element?(view, "#ingredient_category_id option[value='#{selected.id}'][selected]")

    view
    |> element("#ingredient_category_id-search")
    |> render_change(%{"category_search" => %{"0" => "Neexistující kategorie"}})

    view
    |> form("#ingredient-form", ingredient: %{name: "Surovina bez výběru"})
    |> render_submit()

    assert has_element?(view, "#ingredient-category-picker", "Vyberte aktivní kategorii")
    assert Recipes.list_ingredients("Surovina bez výběru") == []
  end
end
