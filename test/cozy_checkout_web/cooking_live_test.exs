defmodule CozyCheckoutWeb.CookingLiveTest do
  use CozyCheckoutWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  import CozyCheckout.RecipeFixtures
  alias CozyCheckout.{Recipes, Cooking}
  alias CozyCheckout.Recipes.Procedure
  alias CozyCheckoutWeb.AdminAuth

  setup %{conn: conn} do
    previous = Application.get_env(:cozy_checkout, :admin_pin_hash)
    Application.put_env(:cozy_checkout, :admin_pin_hash, AdminAuth.hash_pin("482731"))

    on_exit(fn ->
      if previous,
        do: Application.put_env(:cozy_checkout, :admin_pin_hash, previous),
        else: Application.delete_env(:cozy_checkout, :admin_pin_hash)
    end)

    recipe = recipe_fixture()

    step =
      Map.merge(Procedure.step(), %{
        "title" => "Vařit",
        "instruction" => "Promíchat",
        "active" => 0,
        "wait" => 60,
        "timer" => 30,
        "uses" => [
          %{"line_id" => hd(recipe.lines).id, "share" => "1", "preparation" => "Nadrobno"}
        ]
      })

    {:ok, method} =
      Recipes.save_method(recipe, nil, %{
        "name" => "Sporák",
        "document" => Map.put(Procedure.empty(), "steps", [step])
      })

    {:ok,
     conn:
       Plug.Test.init_test_session(conn, %{AdminAuth.session_key() => System.system_time(:second)}),
     recipe: Recipes.get_recipe!(recipe.id),
     method: method}
  end

  test "procedure and cooking routes retain PIN protection", %{recipe: r} do
    conn = build_conn()

    assert {:error, {:redirect, %{to: "/admin/login"}}} =
             live(conn, "/admin/recipes/#{r.id}/procedure")

    assert {:error, {:redirect, %{to: "/admin/login"}}} =
             live(conn, "/admin/recipes/#{r.id}/cook")
  end

  test "editor selects and changes a structured method", %{conn: conn, recipe: r, method: m} do
    {:ok, view, _} = live(conn, "/admin/recipes/#{r.id}/procedure")
    view |> element("button[phx-click=method][phx-value-id='#{m.id}']") |> render_click()
    assert has_element?(view, "#procedure-editor")
    assert render(view) =~ "Promíchat"

    view
    |> form("#procedure-editor", procedure: %{name: "Konvektomat", status: "draft"})
    |> render_submit()

    assert hd(Recipes.procedures(Recipes.get_recipe!(r.id)).methods).name == "Konvektomat"
  end

  test "editor uses quantities and minutes without changing line IDs or exact shares", %{
    conn: conn,
    recipe: r,
    method: m
  } do
    {:ok, view, _} = live(conn, "/admin/recipes/#{r.id}/procedure")
    step = hd(m.document["steps"])
    line = hd(r.lines)

    view
    |> form("#procedure-editor",
      procedure: %{
        steps: %{
          step["id"] => %{
            "timer_min" => "0",
            "timer_sec" => "45",
            "uses" => %{line.id => %{"quantity" => to_string(line.quantity)}}
          }
        }
      }
    )
    |> render_submit()

    saved = hd(Recipes.procedures(Recipes.get_recipe!(r.id)).methods)
    assert hd(saved.document["steps"])["timer"] == 45
    assert hd(hd(saved.document["steps"])["uses"])["line_id"] == line.id
    assert hd(hd(saved.document["steps"])["uses"])["share"] == "1"
  end

  test "cooking can start without AI and restore a server snapshot with takeover", %{
    conn: conn,
    recipe: r,
    method: m
  } do
    conn = put_connect_params(conn, %{"cooking_device" => "device"})
    {:ok, view, _} = live(conn, "/admin/recipes/#{r.id}/cook")

    view
    |> form("#start-cooking",
      cooking: %{adults: "20", children: "6", percent: "70", methods: %{r.id => m.id}}
    )
    |> render_submit()

    {path, _flash} = assert_redirect(view)
    {:ok, cook, html} = live(conn, path)
    assert html =~ "20 dospělých"
    assert has_element?(cook, "button[phx-click=overview]")
    assert render(cook) =~ "Nadrobno"
    assert render(cook) =~ "4,84 kg"
    [session] = Cooking.recent() |> Enum.filter(&(hd(&1.snapshot["components"])["id"] == r.id))
    assert session.controller == "device"
    {:ok, other, html} = live(put_connect_params(conn, %{"cooking_device" => "other"}), path)
    assert html =~ "Ovládá jiné zařízení"
    other |> element("button[phx-click=takeover]") |> render_click()
    assert Cooking.get!(session.id).controller == "other"
    assert has_element?(other, "#cooking-print-plan")
  end

  test "completion stays visible after finishing and reloading the session", %{
    conn: conn,
    recipe: r,
    method: m
  } do
    conn = put_connect_params(conn, %{"cooking_device" => "completion-device"})
    {:ok, view, _} = live(conn, "/admin/recipes/#{r.id}/cook")

    view
    |> form("#start-cooking",
      cooking: %{adults: "10", children: "2", percent: "70", methods: %{r.id => m.id}}
    )
    |> render_submit()

    {path, _} = assert_redirect(view)
    {:ok, cook, _} = live(conn, path)
    refute has_element?(cook, "#cooking-completion")
    cook |> element("button[phx-value-action=started]") |> render_click()
    cook |> element("button[phx-value-action=done]") |> render_click()
    assert has_element?(cook, "#cooking-completion-title", "Máte dovařeno")
    refute render(cook) =~ "Žádná dostupná práce"
    cook |> element("#cooking-completion button[phx-click=finish]") |> render_click()
    assert has_element?(cook, "#cooking-completion-title", "Vaření dokončeno")
    refute has_element?(cook, "button[phx-click=finish]")
    assert has_element?(cook, "#cooking-completion-back[href='/admin/recipes/#{r.id}']")
    {:ok, restored, _} = live(conn, path)
    assert has_element?(restored, "#cooking-completion-title", "Vaření dokončeno")
    restored |> element("#cooking-completion button[phx-click=overview]") |> render_click()
    assert has_element?(restored, "article[id^=cooking-step-]", "Promíchat")
    assert has_element?(restored, "#cooking-completion-title", "Vaření dokončeno")
  end
end
