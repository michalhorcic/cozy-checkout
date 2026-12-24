defmodule CozyCheckoutWeb.KitchenCostsLiveTest do
  use CozyCheckoutWeb.ConnCase, async: false
  alias CozyCheckout.Recipes
  import Phoenix.LiveViewTest
  import Ecto.Query
  import CozyCheckout.RecipeFixtures
  import CozyCheckout.ShoppingFixtures
  alias CozyCheckout.Repo
  alias CozyCheckout.KitchenCosts.{PriceImports, PriceObservation, Reports}
  import CozyCheckout.PriceImportFixtures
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

  test "manual conversion panel persists approval across reload and invalidates it on edit", %{
    conn: conn
  } do
    ingredient = ingredient_fixture(%{base_unit: "kg"})
    doc = price_import_fixture()

    line = conversion_line(ingredient)

    {:ok, doc} = PriceImports.save(doc.id, doc.revision, price_draft([line]))
    {:ok, view, _} = live(conn, "/admin/kitchen-costs/imports/#{doc.id}")
    assert has_element?(view, "#conversion-0", "Převod jednotek")
    assert has_element?(view, "#conversion-0", "množství odhadnuto")
    view |> element("#conversion-0 button[phx-click='approve_conversion']") |> render_click()
    assert has_element?(view, "#conversion-0", "Převod schválen")
    {:ok, reloaded, _} = live(conn, "/admin/kitchen-costs/imports/#{doc.id}")
    assert has_element?(reloaded, "#conversion-0", "Převod schválen")

    reloaded
    |> form("#price-draft-form", price_draft: %{lines: %{"0" => %{quantity: "5"}}})
    |> render_change()

    refute has_element?(reloaded, "#conversion-0", "Převod schválen")
    reloaded |> element("#conversion-0 button[phx-click='approve_conversion']") |> render_click()

    reloaded
    |> form("#price-draft-form", price_draft: %{lines: %{"0" => %{selected: "true"}}})
    |> render_submit()

    row = Repo.one!(from p in PriceObservation, where: p.price_import_id == ^doc.id)
    assert Decimal.equal?(row.base_quantity, Decimal.new("0.75"))
    {:ok, history, _} = live(conn, "/admin/kitchen-costs/prices?ingredient=#{ingredient.id}")
    assert has_element?(history, "#ingredient-price-history", "množství odhadnuto")
  end

  test "a valid conversion can be approved before entering the receipt price", %{conn: conn} do
    ingredient = ingredient_fixture(%{base_unit: "kg"})
    doc = price_import_fixture()

    line = conversion_line(ingredient, %{"line_total" => ""})
    {:ok, doc} = PriceImports.save(doc.id, doc.revision, price_draft([line]))
    {:ok, view, _} = live(conn, "/admin/kitchen-costs/imports/#{doc.id}")

    assert has_element?(view, "#conversion-0", "Výsledek: 0,600000000000 kg")
    assert has_element?(view, "#conversion-0", "Pro uložení ceny doplňte")
    refute has_element?(view, "#conversion-error-0")

    assert has_element?(
             view,
             "#conversion-0 button[phx-click='approve_conversion']:not([disabled])"
           )

    view |> element("#conversion-0 button[phx-click='approve_conversion']") |> render_click()
    assert hd(PriceImports.get!(doc.id).draft["lines"])["approval"]
    assert Repo.aggregate(PriceObservation, :count) == 0

    view
    |> form("#price-draft-form", price_draft: %{lines: %{"0" => %{selected: "true"}}})
    |> render_submit()

    assert Repo.aggregate(PriceObservation, :count) == 0
  end

  test "invalid factors and hidden packaging conflicts explain why approval is disabled", %{
    conn: conn
  } do
    ingredient = ingredient_fixture(%{base_unit: "kg"})
    doc = price_import_fixture()

    line = conversion_line(ingredient)
    line = put_in(line, ["conversion", "factor"], "0,15")
    {:ok, doc} = PriceImports.save(doc.id, doc.revision, price_draft([line]))
    {:ok, view, _} = live(conn, "/admin/kitchen-costs/imports/#{doc.id}")

    assert has_element?(view, "#conversion-error-0[role='alert']", "doplňte kladný Faktor")

    assert has_element?(
             view,
             "#conversion-0 button[phx-click='approve_conversion'][disabled][aria-describedby='conversion-error-0']"
           )

    # A direct event must retain server-side validation even if it bypasses the disabled button.
    render_click(view, "approve_conversion", %{"id" => hd(doc.draft["lines"])["id"]})
    refute hd(PriceImports.get!(doc.id).draft["lines"])["approval"]

    view
    |> form("#price-draft-form",
      price_draft: %{
        lines: %{"0" => %{conversion: %{factor: "0.15"}, package_count: "4"}}
      }
    )
    |> render_change()

    assert has_element?(view, "#conversion-error-0", "Balení a přiřazení")
    assert has_element?(view, "#conversion-0 button[phx-click='approve_conversion'][disabled]")

    view
    |> form("#price-draft-form", price_draft: %{lines: %{"0" => %{package_count: ""}}})
    |> render_change()

    refute has_element?(view, "#conversion-error-0")

    assert has_element?(
             view,
             "#conversion-0 button[phx-click='approve_conversion']:not([disabled])"
           )

    assert has_element?(view, "#conversion-0", "Výsledek: 0,600000000000 kg")
  end

  defp conversion_line(ingredient, attrs \\ %{}) do
    price_line(
      ingredient,
      Map.merge(
        %{
          "quantity" => "4",
          "unit" => "ks",
          "selected" => false,
          "package_count" => nil,
          "package_quantity" => nil,
          "package_unit" => nil,
          "conversion" => %{
            "kind" => "piece_weight",
            "factor" => "0.15",
            "measurement" => "estimate",
            "explanation" => "Odhad hmotnosti kusu"
          }
        },
        attrs
      )
    )
  end

  test "rejecting a conversion leaves the receipt editable and unselected", %{conn: conn} do
    ingredient = ingredient_fixture(%{base_unit: "kg"})
    doc = price_import_fixture()

    line =
      price_line(ingredient, %{
        "unit" => "ks",
        "quantity" => "4",
        "selected" => false,
        "package_count" => "4",
        "package_quantity" => "250",
        "package_unit" => "g"
      })

    {:ok, doc} = PriceImports.save(doc.id, doc.revision, price_draft([line]))
    {:ok, view, _} = live(conn, "/admin/kitchen-costs/imports/#{doc.id}")
    view |> element("#conversion-0 button[phx-click='reject_conversion']") |> render_click()
    saved = PriceImports.get!(doc.id)
    refute hd(saved.draft["lines"])["selected"]
    refute hd(saved.draft["lines"])["approval"]
    assert PriceImports.original!(doc.id).original
    assert Repo.aggregate(PriceObservation, :count) == 0
  end

  defp assert_costs_navigation(view, active_path) do
    paths =
      ~w(/admin/kitchen-costs /admin/kitchen-costs/new /admin/kitchen-costs/prices /admin/kitchen-costs/reports)

    for path <- paths do
      assert has_element?(view, "#kitchen-costs-navigation a[href='#{path}']")

      if path == active_path do
        assert has_element?(
                 view,
                 "#kitchen-costs-navigation a[href='#{path}'][aria-current='page']"
               )
      else
        refute has_element?(view, "#kitchen-costs-navigation a[href='#{path}'][aria-current]")
      end
    end

    assert has_element?(view, "#food-desktop-costs[aria-current='page']")
    refute has_element?(view, "#food-desktop-cost_reports")
  end

  test "all four sections keep the same navigation and activate their own link", %{conn: conn} do
    {:ok, view, _} = live(conn, "/admin/kitchen-costs")
    assert_costs_navigation(view, "/admin/kitchen-costs")

    Enum.reduce(
      ~w(/admin/kitchen-costs/new /admin/kitchen-costs/prices /admin/kitchen-costs/reports /admin/kitchen-costs),
      view,
      fn path, current ->
        result =
          current |> element("#kitchen-costs-navigation a[href='#{path}']") |> render_click()

        {:ok, next, _} = follow_redirect(result, conn, path)
        assert_costs_navigation(next, path)
        next
      end
    )
  end

  test "confirmed documents move to collapsed history while drafts stay visible", %{conn: conn} do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    confirmed = confirm_price(ingredient)
    draft = price_import_fixture()
    {:ok, draft} = PriceImports.save(draft.id, draft.revision, price_draft([]))

    {:ok, view, _} = live(conn, "/admin/kitchen-costs")
    confirmed_link = "a[href='/admin/kitchen-costs/imports/#{confirmed.id}']"
    draft_link = "a[href='/admin/kitchen-costs/imports/#{draft.id}']"

    assert has_element?(
             view,
             "#older-price-documents:not([open]) #{confirmed_link}",
             "30.11. 2026"
           )

    refute has_element?(view, "#older-price-documents #{draft_link}")
    # Draft headers are published only on confirmation; the list uses the filename.
    assert has_element?(view, "section > #{draft_link}", draft.filename)
    refute has_element?(view, "section > #{confirmed_link}")
    refute has_element?(view, "#price-review-queue #{confirmed_link}")
    assert has_element?(view, "#price-review-queue #{draft_link}")

    {:ok, draft_detail, _} = live(conn, "/admin/kitchen-costs/imports/#{draft.id}")
    assert has_element?(draft_detail, "input[type='date'][value='2026-11-30']")

    {:ok, detail, _} = live(conn, "/admin/kitchen-costs/imports/#{confirmed.id}")
    assert has_element?(detail, "#price-import")
    assert has_element?(detail, "input[type='date'][value='2026-11-30']")
  end

  test "main workflow offers file upload and history without the JSON purchase form", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/admin/kitchen-costs")
    assert has_element?(view, "a", "Načíst ceny z účtenky")
    refute has_element?(view, "#kitchen-import-form")
    {:ok, upload, _} = live(conn, "/admin/kitchen-costs/new")
    assert has_element?(upload, "#price-upload-form")
    assert has_element?(upload, "input[type=file]:not([capture])")
    refute render(upload) =~ "ChatGPT"
  end

  test "PDF upload stores a private persistent draft and exposes protected original", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/admin/kitchen-costs/new")
    bytes = "%PDF-1.7 sample receipt"

    file =
      file_input(view, "#price-upload-form", :receipt, [
        %{name: "receipt.pdf", content: bytes, type: "application/pdf"}
      ])

    assert render_upload(file, "receipt.pdf") =~ "100"
    result = view |> form("#price-upload-form") |> render_submit()
    [doc] = PriceImports.list()
    {:ok, editor, _} = follow_redirect(result, conn, "/admin/kitchen-costs/imports/#{doc.id}")
    assert has_element?(editor, "#price-draft-form")
    assert_costs_navigation(editor, "/admin/kitchen-costs")
    assert has_element?(editor, "iframe[title='Originál PDF']")
    original = get(conn, "/admin/kitchen-costs/imports/#{doc.id}/original")
    assert response(original, 200) == bytes
    assert get_resp_header(original, "cache-control") == ["private, no-store"]
  end

  test "multiple files are prepared separately and remain in the review queue after reload", %{
    conn: conn
  } do
    configure_batch_ai()
    {:ok, view, _} = live(conn, "/admin/kitchen-costs/new")
    assert has_element?(view, "input[type=file][multiple]")

    files =
      file_input(view, "#price-upload-form", :receipt, [
        %{name: "first.pdf", content: "%PDF-1.7 first", type: "application/pdf"},
        %{name: "second.pdf", content: "%PDF-1.7 second", type: "application/pdf"}
      ])

    render_upload(files, "first.pdf")
    render_upload(files, "second.pdf")
    result = view |> form("#price-upload-form") |> render_submit()
    docs = PriceImports.review_queue()
    assert length(docs) == 2
    assert Enum.all?(docs, &(&1.state == "queued" && &1.job_id))
    assert Repo.aggregate(PriceObservation, :count) == 0
    assert {:error, {:live_redirect, _}} = result

    {:ok, reloaded, _} = live(conn, "/admin/kitchen-costs")
    assert has_element?(reloaded, "#price-review-queue", "Doklady k projití: 2")

    for doc <- docs do
      assert has_element?(
               reloaded,
               "#price-review-queue a[href='/admin/kitchen-costs/imports/#{doc.id}']"
             )
    end
  end

  test "a corrupt file reports its filename without losing the other uploaded documents", %{
    conn: conn
  } do
    configure_batch_ai()
    {:ok, view, _} = live(conn, "/admin/kitchen-costs/new")

    files =
      file_input(view, "#price-upload-form", :receipt, [
        %{name: "good.pdf", content: "%PDF-1.7 good", type: "application/pdf"},
        %{name: "bad.pdf", content: "invalid PDF", type: "application/pdf"}
      ])

    render_upload(files, "good.pdf")
    render_upload(files, "bad.pdf")
    view |> form("#price-upload-form") |> render_submit()
    assert has_element?(view, "#price-upload-failures", "bad.pdf")
    assert has_element?(view, "#price-upload-successes a", "good.pdf")
    [doc] = PriceImports.review_queue()
    assert doc.filename == "good.pdf"
    assert doc.state == "queued"
    assert Repo.aggregate(PriceObservation, :count) == 0
  end

  test "confirmation advances to the next document while unconfirmed prices stay unpublished", %{
    conn: conn
  } do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    first = price_import_fixture()
    second = price_import_fixture()
    attrs = price_draft([price_line(ingredient)])
    {:ok, first} = PriceImports.save(first.id, first.revision, attrs)
    {:ok, second} = PriceImports.save(second.id, second.revision, attrs)
    {:ok, view, _} = live(conn, "/admin/kitchen-costs/imports/#{first.id}")
    assert has_element?(view, "#confirm-prices", "Potvrdit a další")

    # Invalid confirmation must keep the current document open and publish nothing.
    view |> form("#price-draft-form", price_draft: %{merchant: ""}) |> render_submit()
    assert has_element?(view, "#kitchen-cost-error")
    assert Repo.aggregate(PriceObservation, :count) == 0
    assert PriceImports.get!(first.id).state == "review"

    result =
      view
      |> form("#price-draft-form", price_draft: %{merchant: "Test obchod"})
      |> render_submit()

    {:ok, next, _} = follow_redirect(result, conn, "/admin/kitchen-costs/imports/#{second.id}")
    assert Repo.aggregate(PriceObservation, :count) == 1
    assert PriceImports.get!(second.id).state == "review"
    assert has_element?(next, "#confirm-prices", "Uložit vybrané ceny")
    next |> form("#price-draft-form") |> render_submit()
    assert Repo.aggregate(PriceObservation, :count) == 2
    refute has_element?(next, "#price-review-queue")
  end

  test "moving to another document preserves the current draft without confirming it", %{
    conn: conn
  } do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    first = price_import_fixture()
    second = price_import_fixture()
    {:ok, view, _} = live(conn, "/admin/kitchen-costs/imports/#{first.id}")
    attrs = price_draft([price_line(ingredient)])
    view |> form("#price-draft-form", price_draft: Map.drop(attrs, ["lines"])) |> render_change()
    result = view |> element("#next-price-import") |> render_click()
    {:ok, _, _} = follow_redirect(result, conn, "/admin/kitchen-costs/imports/#{second.id}")
    assert PriceImports.get!(first.id).draft["merchant"] == "Test obchod"
    assert PriceImports.get!(first.id).state == "review"
    assert Repo.aggregate(PriceObservation, :count) == 0
  end

  defp configure_batch_ai do
    previous = Application.get_env(:cozy_checkout, :kitchen_price_imports)

    Application.put_env(:cozy_checkout, :kitchen_price_imports,
      enabled: true,
      openai_api_key: "test-key",
      openai_model: "test-model"
    )

    on_exit(fn ->
      if previous,
        do: Application.put_env(:cozy_checkout, :kitchen_price_imports, previous),
        else: Application.delete_env(:cozy_checkout, :kitchen_price_imports)
    end)
  end

  test "selected prices save without a receipt total and appear in history, recipes and immutable reports",
       %{conn: conn} do
    {ingredient, recipe} = shopping_recipe()
    {booking, _} = shopping_booking(recipe)
    doc = price_import_fixture()

    attrs =
      price_draft([
        price_line(ingredient, %{
          "quantity" => "1",
          "unit" => "kg",
          "package_count" => nil,
          "package_quantity" => nil,
          "package_unit" => nil,
          "line_total" => "100"
        }),
        %{"selected" => false, "source_name" => "Drogerie"}
      ])

    {:ok, _} = PriceImports.save(doc.id, 1, attrs)
    {:ok, view, _} = live(conn, "/admin/kitchen-costs/imports/#{doc.id}")
    refute has_element?(view, "input[name='price_draft[total_paid]']")
    view |> form("#price-draft-form") |> render_submit()
    assert render(view) =~ "Potvrzené ceny"
    assert_costs_navigation(view, "/admin/kitchen-costs")
    assert Repo.aggregate(PriceObservation, :count) == 1
    {:ok, prices, _} = live(conn, "/admin/kitchen-costs/prices?ingredient=#{ingredient.id}")

    assert has_element?(
             prices,
             "#ingredient-price-history a[href='/admin/kitchen-costs/imports/#{doc.id}']"
           )

    {:ok, recipe_view, _} = live(conn, "/admin/recipes/#{recipe.id}")
    assert has_element?(recipe_view, "#recipe-costs")
    {:ok, recipe_costs, _} = live(conn, "/admin/recipes/#{recipe.id}/costs")
    assert has_element?(recipe_costs, "#recipe-portion-costs", "Dospělá porce")

    {:ok, report_view, _} =
      live(
        conn,
        "/admin/kitchen-costs/reports?from=2027-01-08&to=2027-01-10&booking=#{booking.id}"
      )

    refute has_element?(report_view, "#incomplete-cost-report")
    assert_costs_navigation(report_view, "/admin/kitchen-costs/reports")
    result = report_view |> element("#save-cost-report") |> render_click()
    [saved] = Reports.list()

    {:ok, snapshot_view, _} =
      follow_redirect(result, conn, "/admin/kitchen-costs/reports/#{saved.id}")

    assert has_element?(snapshot_view, "#saved-cost-report")
    assert_costs_navigation(snapshot_view, "/admin/kitchen-costs/reports")
    assert saved.snapshot["portions"] == 75
    assert has_element?(snapshot_view, "a[href='/admin/kitchen-costs/imports/#{doc.id}']")
  end

  test "editing persists across refresh and invalid selected rows display errors at that row", %{
    conn: conn
  } do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    doc = price_import_fixture()
    {:ok, _} = PriceImports.save(doc.id, 1, price_draft([price_line(ingredient)]))
    {:ok, view, _} = live(conn, "/admin/kitchen-costs/imports/#{doc.id}")

    view
    |> form("#price-draft-form",
      price_draft: %{merchant: "Upravený obchod", lines: %{"0" => %{quantity: "0"}}}
    )
    |> render_change()

    {:ok, reloaded, _} = live(conn, "/admin/kitchen-costs/imports/#{doc.id}")
    assert has_element?(reloaded, "input[name='price_draft[merchant]'][value='Upravený obchod']")
    reloaded |> form("#price-draft-form") |> render_submit()
    assert has_element?(reloaded, "#price-row-0 [role=alert]")
    assert Repo.aggregate(PriceObservation, :count) == 0
  end

  test "an unmatched row can create an ingredient and save its original quantity and price", %{
    conn: conn
  } do
    doc = price_import_fixture()
    unmatched = price_line(%{id: nil}, %{"selected" => false})
    {:ok, _} = PriceImports.save(doc.id, doc.revision, price_draft([unmatched]))
    {:ok, view, _} = live(conn, "/admin/kitchen-costs/imports/#{doc.id}")
    assert has_element?(view, "#price-row-0")
    assert has_element?(view, "#price-line-0_ingredient_id-search")
    assert has_element?(view, "input[name='price_draft[lines][0][source_name]'][value='Smetana']")
    view |> element("button[phx-click=new_ingredient]") |> render_click()

    assert has_element?(
             view,
             "#new-price-ingredient-form input[name='ingredient[name]'][value='Smetana']"
           )

    view
    |> form("#new-price-ingredient-form",
      ingredient: %{
        name: "Nová smetana",
        category_id: Enum.find(Recipes.list_ingredient_categories(), &(&1.name == "Mléčné")).id,
        base_unit: "l"
      }
    )
    |> render_submit()

    [row] = PriceImports.get!(doc.id).draft["lines"]
    assert row["ingredient_id"] not in [nil, ""]
    assert row["quantity"] == "500"
    assert row["line_total"] == "79.80"
    assert row["unit"] == "ml"
    refute row["selected"]
    assert Repo.aggregate(PriceObservation, :count) == 0

    view
    |> form("#price-draft-form", price_draft: %{lines: %{"0" => %{selected: "true"}}})
    |> render_submit()

    [observation] = Repo.all(PriceObservation)
    assert observation.ingredient_id == row["ingredient_id"]
    assert observation.ingredient_name == "Nová smetana"
    assert Decimal.equal?(observation.base_quantity, "0.5")
    assert Decimal.equal?(observation.line_total, "79.80")
  end

  test "new routes and original require admin PIN", %{conn: conn} do
    doc = price_import_fixture()
    unauthenticated = Plug.Test.init_test_session(build_conn(), %{})

    for path <- [
          "/admin/kitchen-costs",
          "/admin/kitchen-costs/new",
          "/admin/kitchen-costs/imports/#{doc.id}",
          "/admin/kitchen-costs/prices",
          "/admin/kitchen-costs/reports"
        ] do
      assert {:error, {:redirect, %{to: "/admin/login"}}} = live(unauthenticated, path)
    end

    assert get(unauthenticated, "/admin/kitchen-costs/imports/#{doc.id}/original")
           |> redirected_to() == "/admin/login"

    assert get(conn, "/admin/kitchen-costs/imports/#{doc.id}/original") |> response(200) =~
             "%PDF-"
  end

  test "missing prices and invalid report ranges have visible incomplete or error states", %{
    conn: conn
  } do
    {_, recipe} = shopping_recipe()
    {booking, _} = shopping_booking(recipe)

    {:ok, view, _} =
      live(
        conn,
        "/admin/kitchen-costs/reports?from=2027-01-08&to=2027-01-10&booking=#{booking.id}"
      )

    assert has_element?(view, "#incomplete-cost-report", "Neúplná kalkulace")
    assert has_element?(view, "#cost-report-warnings", "Chybí cena")

    view
    |> form("#cost-report-range", range: %{from: "2027-01-10", to: "2027-01-08"})
    |> render_submit()

    assert has_element?(view, "#cost-report-error")
    refute has_element?(view, "#save-cost-report")
  end
end
