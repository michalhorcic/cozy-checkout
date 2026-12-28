defmodule CozyCheckoutWeb.ShoppingPrintControllerTest do
  use CozyCheckoutWeb.ConnCase, async: false
  import CozyCheckout.ShoppingFixtures
  import CozyCheckout.MenuFixtures
  alias CozyCheckout.Kitchen.ShoppingPrint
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

  defp params, do: %{"from" => "2027-01-08", "to" => "2027-01-10"}
  defp path(params), do: "/admin/kitchen-shopping/pdf?" <> URI.encode_query(params)

  test "standalone menu print shares totals, filters and checkbox fingerprints", %{conn: conn} do
    {ingredient, recipe} = shopping_recipe()
    variant = shopping_variant(recipe)
    p = %{"variant" => variant.id, "adults" => "10", "children" => "5"}
    {:ok, selection} = ShoppingPrint.selection(p)
    assert selection.booking_label == variant.name
    assert ShoppingPrint.html(selection) =~ variant.name
    assert ShoppingPrint.html(selection) =~ "3 dnů menu"
    [row] = selection.rows
    assert row.id == ingredient.id
    assert Decimal.equal?(row.buy_quantity, "14")

    checked =
      Map.merge(p, %{
        "unchecked" => "true",
        "checked" => Jason.encode!(%{row.id => row.fingerprint})
      })

    {:ok, empty} = ShoppingPrint.selection(checked)
    assert empty.rows == []
    {:ok, changed} = ShoppingPrint.selection(Map.put(checked, "adults", "11"))
    assert length(changed.rows) == 1
    response = get(conn, path(p))
    assert response.status == 200
    assert response.resp_body =~ "%PDF-"
    assert get(conn, path(Map.put(p, "adults", "-1"))).status == 400
  end

  test "exports an inline real PDF with the selected group and incomplete warnings", %{conn: conn} do
    {ingredient, recipe} = shopping_recipe()
    {booking, _} = shopping_booking(recipe)
    menu_booking_fixture()
    response = get(conn, path(params()))
    assert response.status == 200
    assert response.resp_body =~ "%PDF-"
    assert byte_size(response.resp_body) > 5000
    assert get_resp_header(response, "content-type") == ["application/pdf; charset=utf-8"]

    assert get_resp_header(response, "content-disposition") == [
             "inline; filename=\"nakup-pro-kuchyn.pdf\""
           ]

    assert get_resp_header(response, "cache-control") == ["private, no-store"]
    assert {:ok, selection} = ShoppingPrint.selection(params())
    assert ShoppingPrint.html(selection) =~ "Seznam zatím není úplný"
    assert ShoppingPrint.html(selection) =~ ingredient.name
    assert {:ok, scoped} = ShoppingPrint.selection(Map.put(params(), "booking", booking.id))
    refute ShoppingPrint.html(scoped) =~ "Seznam zatím není úplný"
    assert scoped.booking_label == booking.guest.name
  end

  test "two fixed columns pair rows within categories, including an odd final row" do
    {first, recipe} = shopping_recipe()
    shopping_booking(recipe)

    for _ <- 1..2 do
      {ingredient, recipe} = shopping_recipe()
      {:ok, _} = Recipes.update_ingredient(ingredient, %{category_id: first.category_id})
      shopping_booking(recipe)
    end

    assert {:ok, selection} = ShoppingPrint.selection(params())
    document = selection |> ShoppingPrint.html() |> LazyHTML.from_document()
    assert Enum.count(LazyHTML.query(document, ".shopping-category-table")) == 1
    assert Enum.count(LazyHTML.query(document, "tbody tr")) == 2
    assert Enum.count(LazyHTML.query(document, "tbody tr:first-child .item-cell")) == 2
    assert Enum.count(LazyHTML.query(document, "tbody tr:last-child .item-cell")) == 1
    assert Enum.count(LazyHTML.query(document, ".paper-check")) == 3
    refute Enum.any?(LazyHTML.query(document, "script, link, iframe"))
  end

  test "PDF selection shares filters, exclusions and fingerprint invalidation with the checklist" do
    {first, recipe} = shopping_recipe()
    shopping_booking(recipe)
    {second, second_recipe} = shopping_recipe()
    {:ok, second} = Recipes.update_ingredient(second, %{purchase_mode: "Průběžně"})
    shopping_booking(second_recipe)
    assert {:ok, full} = ShoppingPrint.selection(params())

    checked =
      Map.new(full.rows, &{&1.id, &1.fingerprint}) |> Map.take([first.id]) |> Jason.encode!()

    filtered = Map.merge(params(), %{"unchecked" => "true", "checked" => checked})
    assert {:ok, remaining} = ShoppingPrint.selection(filtered)
    assert Enum.map(remaining.rows, & &1.id) == [second.id]
    assert {:ok, empty} = ShoppingPrint.selection(Map.put(filtered, "mode", "Sezona"))
    assert empty.rows == []
    assert ShoppingPrint.html(empty) =~ "Žádná surovina k nákupu"
    assert {:ok, _} = Recipes.update_ingredient(first, %{package_size: "2"})
    assert {:ok, changed} = ShoppingPrint.selection(filtered)
    assert Enum.any?(changed.rows, &(&1.id == first.id))
    excluded = Map.put(params(), "excluded", Jason.encode!([recipe.id]))
    assert {:ok, remaining} = ShoppingPrint.selection(excluded)
    assert Enum.map(remaining.rows, & &1.id) == [second.id]
    assert remaining.excluded_names == [recipe.name]

    searched =
      Map.merge(params(), %{
        "search" => second.name,
        "category" => second.category.name,
        "mode" => "Průběžně"
      })

    assert {:ok, remaining} = ShoppingPrint.selection(searched)
    assert Enum.map(remaining.rows, & &1.id) == [second.id]
  end

  test "PDF route preserves admin authentication and rejects invalid input", %{conn: conn} do
    assert get(build_conn(), path(params())) |> redirected_to() == "/admin/login"
    assert get(conn, path(Map.put(params(), "to", "bad-date"))) |> response(400)
    assert get(conn, path(Map.put(params(), "booking", Ecto.UUID.generate()))) |> response(400)
  end
end
