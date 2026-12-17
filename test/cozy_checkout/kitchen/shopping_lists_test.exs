defmodule CozyCheckout.Kitchen.ShoppingListsTest do
  use CozyCheckout.DataCase, async: true
  import CozyCheckout.ShoppingFixtures
  import CozyCheckout.RecipeFixtures
  import CozyCheckout.MenuFixtures
  alias CozyCheckout.Kitchen.{ShoppingList, ShoppingLists, ShoppingPrint}
  alias CozyCheckout.{Repo, Recipes}

  defp save(result, opts \\ []) do
    ShoppingLists.create(
      result,
      opts[:booking],
      opts[:excluded] || [],
      opts[:checks] || %{},
      opts[:token] || Ecto.UUID.generate(),
      ShoppingLists.signature(result)
    )
  end

  defp calculation do
    {:ok, result} = ShoppingList.generate(~D[2027-01-08], ~D[2027-01-10])
    result
  end

  defp saved do
    {ingredient, recipe} = shopping_recipe()
    shopping_booking(recipe)
    {:ok, list} = save(calculation())
    {:ok, list} = ShoppingLists.get(list.id)
    {list, hd(list.items), ingredient}
  end

  test "every item write advances the header version even within the same timestamp second" do
    {list, item, _} = saved()
    quantity = Decimal.to_string(item.quantity, :normal)

    operations = [
      %{"quantity" => quantity, "unit" => item.base_unit, "notes" => "Obchod"},
      %{"checked" => true},
      %{"checked" => false},
      %{"remove" => true},
      %{"restore" => true}
    ]

    Enum.reduce(operations, {list, item}, fn attrs, {previous, item} ->
      assert {:ok, updated} = ShoppingLists.edit_item(list.id, item, attrs)
      assert {:ok, current} = ShoppingLists.get(list.id)
      assert current.lock_version == previous.lock_version + 1

      assert {:error, :stale} =
               ShoppingLists.update_list(previous, %{
                 archived_at: DateTime.utc_now() |> DateTime.truncate(:second)
               })

      {current, updated}
    end)
  end

  test "snapshot preserves quantities, sources and warnings, valid checks and creation retries" do
    {ingredient, recipe} = shopping_recipe()
    shopping_booking(recipe)
    menu_booking_fixture()
    result = calculation()
    [row] = result.rows
    token = Ecto.UUID.generate()
    {:ok, list} = save(result, checks: %{row.id => row.fingerprint}, token: token)
    {:ok, retry} = save(result, token: token)
    assert retry.id == list.id
    {:ok, list} = ShoppingLists.get(list.id)
    [item] = list.items
    assert item.checked_at
    assert item.snapshot["sources"] != []
    assert list.snapshot["issues"] != []
    html = ShoppingPrint.html(ShoppingLists.print_selection(list, true))

    {:ok, _} =
      Recipes.update_ingredient(ingredient, %{name: "Zcela jiný název", package_size: "50"})

    assert {:ok, unchanged} = ShoppingLists.get(list.id)
    assert ShoppingPrint.html(ShoppingLists.print_selection(unchanged, true)) == html
    assert ShoppingLists.print_selection(list).rows == []
    assert length(ShoppingLists.print_selection(list, true).rows) == 1
    {:ok, other} = save(calculation(), checks: %{row.id => "obsolete"})
    {:ok, other} = ShoppingLists.get(other.id)
    refute hd(other.items).checked_at
  end

  test "exclusions remove recipes before saving; stale calculation creates nothing" do
    {_, recipe} = shopping_recipe()
    shopping_booking(recipe)
    original = calculation()
    excluded = ShoppingList.exclude_recipes(original, [recipe.id])
    assert {:ok, list} = save(excluded, excluded: [recipe.id])
    {:ok, list} = ShoppingLists.get(list.id)
    assert list.items == []
    assert list.snapshot["excluded_recipes"] == [%{"id" => recipe.id, "name" => recipe.name}]
    changed = put_in(original.rows, [])
    assert {:error, :changed_sources} = save(changed)
    assert length(ShoppingLists.list()) == 1
  end

  test "menu and catalog changes cannot rewrite a saved snapshot, and require a new calculation before saving" do
    {ingredient, recipe} = shopping_recipe()
    {booking, _} = shopping_booking(recipe)
    original = calculation()
    {:ok, list} = save(original, booking: booking.id)
    {:ok, list} = ShoppingLists.get(list.id)
    html = ShoppingPrint.html(ShoppingLists.print_selection(list, true))
    {:ok, _} = Recipes.update_recipe(recipe, %{name: "Recept po změně", base_servings: "20"})
    assert {:error, :changed_sources} = save(original, booking: booking.id)
    {:ok, _} = Recipes.archive_ingredient(ingredient)
    {:ok, current} = ShoppingLists.get(list.id)
    assert current.items == list.items
    assert ShoppingPrint.html(ShoppingLists.print_selection(current, true)) == html
    assert current.snapshot["booking_id"] == booking.id
  end

  test "editing quantity resets checks, notes alone preserve them, stale editor cannot overwrite" do
    {list, item, _} = saved()
    {:ok, checked} = ShoppingLists.edit_item(list.id, item, %{"checked" => true})

    attrs = %{
      "quantity" => Decimal.to_string(checked.quantity),
      "unit" => checked.base_unit,
      "notes" => "Lidl, akce"
    }

    {:ok, noted} = ShoppingLists.edit_item(list.id, checked, attrs)
    assert noted.checked_at == checked.checked_at

    assert {:error, :stale} =
             ShoppingLists.edit_item(list.id, checked, Map.put(attrs, "notes", "old"))

    {:ok, changed} =
      ShoppingLists.edit_item(list.id, noted, %{attrs | "quantity" => "500", "unit" => "g"})

    assert Decimal.equal?(changed.quantity, Decimal.new("0.5"))
    refute changed.checked_at
    assert changed.snapshot == item.snapshot
    {:ok, removed} = ShoppingLists.edit_item(list.id, changed, %{"remove" => true})
    assert {:error, :removed} = ShoppingLists.edit_item(list.id, removed, attrs)
    {:ok, restored} = ShoppingLists.edit_item(list.id, removed, %{"restore" => true})
    assert restored.notes == changed.notes
    assert restored.quantity == changed.quantity
  end

  test "quantities validate commas, compatible units, whole pieces and notes length" do
    {list, item, _} = saved()

    for {q, unit} <- [{"0", "kg"}, {"-1", "kg"}, {"1", "l"}, {"NaN", "kg"}, {"1x", "kg"}] do
      assert {:error, :invalid_quantity} =
               ShoppingLists.edit_item(list.id, item, %{"quantity" => q, "unit" => unit})
    end

    assert {:ok, changed} =
             ShoppingLists.edit_item(list.id, item, %{"quantity" => "0,25", "unit" => "kg"})

    assert Decimal.equal?(changed.quantity, Decimal.new("0.25"))

    assert {:error, %Ecto.Changeset{}} =
             ShoppingLists.edit_item(list.id, changed, %{
               "quantity" => "1",
               "unit" => "kg",
               "notes" => String.duplicate("x", 1001)
             })

    pieces = ingredient_fixture(%{base_unit: "ks"})

    assert {:error, :invalid_quantity} =
             ShoppingLists.add_item(list.id, %{
               "ingredient_id" => pieces.id,
               "quantity" => "1,5",
               "unit" => "ks"
             })

    liquid = ingredient_fixture(%{base_unit: "l"})

    assert {:ok, added} =
             ShoppingLists.add_item(list.id, %{
               "ingredient_id" => liquid.id,
               "quantity" => "250",
               "unit" => "ml"
             })

    assert Decimal.equal?(added.quantity, Decimal.new("0.25"))
  end

  test "duplicates, foreign items, archived lists and new ingredient rollback" do
    {list, item, ingredient} = saved()

    assert {:error, {:duplicate, _}} =
             ShoppingLists.add_item(list.id, %{
               "ingredient_id" => ingredient.id,
               "quantity" => "1",
               "unit" => "kg"
             })

    {other, _, _} = saved()
    assert {:error, :not_found} = ShoppingLists.edit_item(other.id, item, %{"remove" => true})
    attrs = %{name: "Atomic new ingredient", base_unit: "kg", category_id: ingredient.category_id}

    assert {:error, :invalid_quantity} =
             ShoppingLists.add_item(list.id, %{"quantity" => "0", "unit" => "kg"}, attrs)

    refute Repo.get_by(Recipes.Ingredient, name: attrs.name)

    assert {:ok, new} =
             ShoppingLists.add_item(
               list.id,
               %{"quantity" => "1", "unit" => "kg", "notes" => "Akce"},
               attrs
             )

    assert new.snapshot == %{"version" => 1, "manual" => true}
    {:ok, latest} = ShoppingLists.get(list.id)

    assert {:ok, archived} =
             ShoppingLists.update_list(latest, %{
               archived_at: DateTime.utc_now() |> DateTime.truncate(:second)
             })

    assert {:error, :archived} = ShoppingLists.edit_item(list.id, item, %{"remove" => true})

    assert {:error, :archived} =
             ShoppingLists.add_item(list.id, %{"quantity" => "1", "unit" => "kg"}, %{
               attrs
               | name: "Must not exist"
             })

    refute Repo.get_by(Recipes.Ingredient, name: "Must not exist")
    assert {:error, :stale} = ShoppingLists.update_list(latest, %{name: "stale"})
    assert {:ok, _} = ShoppingLists.update_list(archived, %{archived_at: nil})
  end

  test "missing purchase quantity remains nil and cannot be checked" do
    ingredient = ingredient_fixture()
    recipe = recipe_fixture(ingredient)
    shopping_booking(recipe)
    assert {:ok, list} = save(calculation())
    {:ok, list} = ShoppingLists.get(list.id)
    [item] = list.items
    assert is_nil(item.quantity)

    assert {:error, %Ecto.Changeset{}} =
             ShoppingLists.edit_item(list.id, item, %{"checked" => true})

    assert {:ok, fixed} =
             ShoppingLists.edit_item(list.id, item, %{"quantity" => "1", "unit" => "kg"})

    assert {:ok, _} = ShoppingLists.edit_item(list.id, fixed, %{"checked" => true})
  end

  test "saved PDF uses changed quantity, escapes notes and omits removed items" do
    {list, item, _} = saved()
    notes = "Lidl <script>alert('x')</script>\n" <> String.duplicate("dlouhá poznámka ", 40)

    {:ok, updated} =
      ShoppingLists.edit_item(list.id, item, %{
        "quantity" => "500",
        "unit" => "g",
        "notes" => notes
      })

    {:ok, list} = ShoppingLists.get(list.id)
    html = ShoppingPrint.html(ShoppingLists.print_selection(list))
    assert html =~ "500 g"
    assert html =~ "&lt;script&gt;"
    refute html =~ "<script>"
    assert html =~ "item-notes"
    refute html =~ "balení ×"
    {:ok, _} = ShoppingLists.edit_item(list.id, updated, %{"remove" => true})
    {:ok, list} = ShoppingLists.get(list.id)
    assert ShoppingLists.print_selection(list, true).rows == []
  end

  defp reads(fun) do
    key = make_ref()
    Process.put(key, 0)
    id = {__MODULE__, key}

    :telemetry.attach(
      id,
      [:cozy_checkout, :repo, :query],
      fn _, _, metadata, _ ->
        if String.starts_with?(metadata.query, "SELECT"),
          do: Process.put(key, Process.get(key, 0) + 1)
      end,
      nil
    )

    try do
      fun.()
      Process.get(key)
    after
      :telemetry.detach(id)
    end
  end

  test "detail and overview read query counts stay constant as data grows" do
    {list, _, _} = saved()
    detail = reads(fn -> ShoppingLists.get(list.id) end)
    overview = reads(fn -> ShoppingLists.list() end)
    assert detail == 2
    assert overview == 1

    for _ <- 1..6 do
      ingredient = ingredient_fixture()

      assert {:ok, _} =
               ShoppingLists.add_item(list.id, %{
                 "ingredient_id" => ingredient.id,
                 "quantity" => "1",
                 "unit" => "kg"
               })

      save(calculation())
    end

    assert reads(fn -> ShoppingLists.get(list.id) end) == detail
    assert reads(fn -> ShoppingLists.list() end) == overview
    {:ok, list} = ShoppingLists.get(list.id)
    assert reads(fn -> ShoppingPrint.html(ShoppingLists.print_selection(list)) end) == 0
  end
end
