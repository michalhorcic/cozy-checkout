defmodule CozyCheckoutWeb.RecipePrintControllerTest do
  use CozyCheckoutWeb.ConnCase, async: false
  import CozyCheckout.RecipeFixtures
  alias CozyCheckout.Recipes
  alias CozyCheckout.Recipes.{Print, Procedure}
  alias CozyCheckoutWeb.{AdminAuth, RecipePrintHTML}

  setup %{conn: conn} do
    recipe =
      recipe_fixture(ingredient_fixture(), %{
        notes:
          "Poznámka <script> pro tisk\n\nSpolečné provozní předpoklady:\n- Sdílená provozní pravidla pro všechny recepty."
      })

    step =
      Map.merge(Procedure.step(), %{
        "title" => "Vařit",
        "instruction" => "Promíchat suroviny",
        "active" => 60,
        "wait" => 120,
        "parameters" => %{"temperature" => "180", "tip" => "Průběžně kontrolovat"}
      })

    {:ok, _} =
      Recipes.save_method(recipe, nil, %{
        "name" => "Sporák",
        "document" => Map.put(Procedure.empty(), "steps", [step])
      })

    {:ok,
     recipe: recipe,
     conn:
       Plug.Test.init_test_session(conn, %{AdminAuth.session_key() => System.system_time(:second)})}
  end

  test "PDF selection keeps current portions, procedures and escaped notes", %{recipe: recipe} do
    assert {:ok, selection} =
             Print.selection(recipe.id, %{"adults" => "10", "children" => "5", "percent" => "70"})

    assert selection.result.actual == 15
    assert Decimal.equal?(hd(selection.result.quantities).quantity, "2.7")
    document = RecipePrintHTML.document(selection)
    assert document =~ "columns: 2"
    assert document =~ "Vařit"
    assert document =~ "180"
    assert document =~ "Průběžně kontrolovat"
    assert document =~ "&lt;script&gt;"
    assert document =~ "Promíchat suroviny"
    refute document =~ "Společné provozní předpoklady"
    refute document =~ "Sdílená provozní pravidla"
    assert selection.recipe.notes =~ "Společné provozní předpoklady"
    refute document =~ "<script>"
    refute document =~ "<link"
  end

  test "returns an inline private PDF rather than a client print command", %{
    conn: conn,
    recipe: recipe
  } do
    conn = get(conn, "/admin/recipes/#{recipe.id}/pdf?adults=10&children=5&percent=70")
    assert response(conn, 200) =~ "%PDF-"
    assert get_resp_header(conn, "content-type") == ["application/pdf; charset=utf-8"]
    assert get_resp_header(conn, "content-disposition") == ["inline; filename=\"recept.pdf\""]
    assert get_resp_header(conn, "cache-control") == ["private, no-store"]
  end

  test "requires admin authentication and rejects invalid quantities", %{
    conn: conn,
    recipe: recipe
  } do
    path = "/admin/recipes/#{recipe.id}/pdf"
    assert get(build_conn(), path) |> redirected_to() == "/admin/login"

    for query <- ["adults=-1", "children=bad", "percent=101", "adults[]=1"] do
      assert get(conn, path <> "?" <> query) |> response(400)
    end
  end
end
