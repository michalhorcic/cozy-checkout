defmodule CozyCheckout.Meals.BookingMenuEditorTest do
  use CozyCheckout.DataCase, async: true
  import CozyCheckout.MenuFixtures
  import CozyCheckout.RecipeFixtures
  alias CozyCheckout.{Bookings, Repo, Meals}
  alias CozyCheckout.Meals.{MenuPlanning, MenuRecipes, MenuVariant}

  defp save(proposal, rows \\ nil, confirmed \\ false) do
    MenuRecipes.save_booking_menu(
      proposal.booking.id,
      %{"items" => rows || proposal.rows},
      proposal.token,
      confirmed
    )
  end

  test "custom drafts derive five services from two nights, can save incomplete and have no standard source" do
    booking = menu_booking_fixture(%{meal_adults: nil, meal_children: nil})
    {:ok, draft} = MenuPlanning.booking_draft(booking.id)
    assert length(draft.rows) == 5
    assert hd(draft.rows)["date"] == booking.check_in_date
    assert List.last(draft.rows)["date"] == booking.check_out_date
    assert MenuPlanning.get_booking_menu(booking.id) == nil
    variants = Repo.aggregate(MenuVariant, :count)
    assert {:ok, saved} = save(draft)
    assert saved.menu_variant_id == nil
    assert saved.variant_name == nil
    assert saved.source_revision == nil
    assert MenuPlanning.source_name(saved) == "Vlastní menu"
    assert MenuPlanning.menu_status(saved, booking) =~ "Chybí"
    refute Enum.any?(saved.items, & &1.manually_edited)
    assert Repo.aggregate(MenuVariant, :count) == variants

    assert MenuPlanning.kitchen_for_range(booking.check_in_date, booking.check_out_date).groups ==
             %{}

    assert {:error, :stale_item} = save(draft)
    standard = variant_fixture()
    assert {:error, :stale_preview} = MenuPlanning.assign_variant(booking.id, standard.id)
    assert MenuPlanning.get_booking_menu(booking.id).menu_variant_id == nil
  end

  test "half board and one-day stays use their existing meal boundaries" do
    half = menu_booking_fixture(%{meal_plan: "half_board"})
    {:ok, draft} = MenuPlanning.booking_draft(half.id)
    assert length(draft.rows) == 4
    refute Enum.any?(draft.rows, &(&1["meal_type"] == "lunch"))

    day =
      menu_booking_fixture(%{
        check_out_date: ~D[2027-01-08],
        first_meal: "lunch",
        last_meal: "dinner"
      })

    {:ok, draft} = MenuPlanning.booking_draft(day.id)
    assert Enum.map(draft.rows, & &1["meal_type"]) == ["lunch", "dinner"]

    for overrides <- [
          %{meal_plan: "none"},
          %{meal_plan: nil},
          %{check_out_date: nil, meal_plan: nil},
          %{status: "cancelled"}
        ] do
      incomplete = menu_booking_fixture(overrides)
      assert {:error, :incomplete_schedule} = MenuPlanning.booking_draft(incomplete.id)
    end
  end

  test "recipe replacement and several courses stay local, preserve IDs and do not multiply diners" do
    variant = variant_fixture()
    first = menu_booking_fixture()
    other = menu_booking_fixture()
    before = assign_variant(first, variant)
    untouched = assign_variant(other, variant)
    ingredient = ingredient_fixture()
    replacement = recipe_fixture(ingredient)
    soup = recipe_fixture(ingredient)
    dessert = recipe_fixture(ingredient)
    {:ok, draft} = MenuPlanning.booking_draft(first.id)

    rows =
      List.update_at(
        draft.rows,
        0,
        &Map.merge(&1, %{
          "recipe_id" => replacement.id,
          "supplement_recipe_ids" => [soup.id, dessert.id]
        })
      )

    assert {:ok, saved} = save(draft, rows)
    assert Enum.map(saved.items, & &1.id) == Enum.map(before.items, & &1.id)
    assert hd(saved.items).manually_edited
    assert Enum.map(hd(saved.items).recipe_supplements, & &1.recipe_id) == [soup.id, dessert.id]

    assert hd(MenuPlanning.get_booking_menu(other.id).items).recipe_id ==
             hd(untouched.items).recipe_id

    assert hd(MenuPlanning.get_variant!(variant.id).items).recipe_id ==
             hd(variant.items).recipe_id

    groups =
      MenuPlanning.kitchen_for_range(first.check_in_date, first.check_in_date).groups[
        {first.check_in_date, "dinner"}
      ]

    assert Enum.find(groups, &(&1.booking.id == first.id)).counts.total == 15

    assert Meals.get_portion_counts_for_range(first.check_in_date, first.check_in_date)[
             first.check_in_date
           ]["dinner"].total == 30

    {:ok, preview} = MenuPlanning.preview(first.id, variant.id)
    assert hd(preview.rows).preserve
    {:ok, applied} = MenuPlanning.apply_variant(first.id, variant.id, preview.token)
    assert hd(applied.items).recipe_id == replacement.id
  end

  test "moving in either direction and extending preserves recipes, notes, manual flags and IDs" do
    booking = menu_booking_fixture()
    menu = assign_variant(booking, variant_fixture())
    item = hd(menu.items)

    {:ok, _} =
      MenuRecipes.save_booking_item(
        booking.id,
        item.id,
        Map.put(MenuRecipes.item_params(item), "note", "Bez rajčat"),
        MenuPlanning.item_version(item)
      )

    for offset <- [1, -1] do
      current = Bookings.get_booking!(booking.id)

      {:ok, moved} =
        Bookings.update_booking(current, %{
          check_in_date: Date.add(booking.check_in_date, offset),
          check_out_date: Date.add(booking.check_out_date, offset + 1)
        })

      assert MenuPlanning.kitchen_for_range(moved.check_in_date, moved.check_out_date).groups ==
               %{}

      {:ok, draft} = MenuPlanning.booking_draft(booking.id)
      assert hd(draft.rows)["date"] == moved.check_in_date
      assert {:ok, saved} = save(draft)
      assert hd(saved.items).id == item.id
      assert hd(saved.items).note == "Bez rajčat"
      assert hd(saved.items).recipe_id == item.recipe_id
      assert hd(saved.items).manually_edited
      refute MenuPlanning.stale?(saved, moved)
    end
  end

  test "shrinking requires explicit removal approval, even for meals copied from a standard menu" do
    booking = menu_booking_fixture()
    original = assign_variant(booking, variant_fixture())
    {:ok, changed} = Bookings.update_booking(booking, %{meal_plan: "half_board"})
    {:ok, draft} = MenuPlanning.booking_draft(booking.id)
    assert length(draft.removed) == 1
    assert {:error, :confirm_removal} = save(draft)
    assert MenuPlanning.get_booking_menu(booking.id).items == original.items
    assert {:ok, saved} = save(draft, nil, true)
    assert length(saved.items) == 4
    refute MenuPlanning.stale?(saved, changed)
  end

  test "stale whole drafts cannot overwrite item writers, replacement releases or changed bookings" do
    booking = menu_booking_fixture()
    menu = assign_variant(booking, variant_fixture())
    item = hd(menu.items)
    {:ok, draft} = MenuPlanning.booking_draft(booking.id)

    {:ok, _} =
      MenuRecipes.save_booking_item(
        booking.id,
        item.id,
        Map.put(MenuRecipes.item_params(item), "note", "Změna"),
        MenuPlanning.item_version(item)
      )

    assert {:error, :stale_item} = save(draft)
    {:ok, draft} = MenuPlanning.booking_draft(booking.id)
    current = hd(draft.menu.items)

    {:ok, _} =
      MenuPlanning.allow_item_replacement(
        booking.id,
        current.id,
        MenuPlanning.item_version(current)
      )

    assert {:error, :stale_item} = save(draft)
    {:ok, draft} = MenuPlanning.booking_draft(booking.id)
    {:ok, _} = Bookings.update_booking(booking, %{meal_adults: 20})
    assert {:error, :stale_item} = save(draft)
    fresh = MenuPlanning.get_booking_menu(booking.id)
    assert hd(fresh.items).note == "Změna"

    assert MenuPlanning.kitchen_for_range(booking.check_in_date, booking.check_in_date).groups[
             {booking.check_in_date, "dinner"}
           ]
           |> hd()
           |> Map.fetch!(:counts) == %{adults: 20, children: 5, total: 25}
  end

  test "every booking menu writer advances the shared revision even without parent changes" do
    booking = menu_booking_fixture()
    variant = variant_fixture()
    initial = assign_variant(booking, variant)

    writers = [
      fn _menu ->
        {:ok, draft} = MenuPlanning.booking_draft(booking.id)
        save(draft)
      end,
      fn _menu ->
        {:ok, preview} = MenuPlanning.preview(booking.id, variant.id)
        MenuPlanning.apply_variant(booking.id, variant.id, preview.token)
      end,
      fn menu ->
        item = hd(menu.items)

        MenuRecipes.save_booking_item(
          booking.id,
          item.id,
          MenuRecipes.item_params(item),
          MenuPlanning.item_version(item)
        )
      end,
      fn menu ->
        item = hd(menu.items)

        CozyCheckout.Recipes.Links.save(
          "booking",
          item.id,
          item.recipe_id,
          MenuRecipes.item_params(item)["supplement_recipe_ids"],
          MenuPlanning.item_version(item)
        )
      end,
      fn menu ->
        item = hd(menu.items)

        MenuPlanning.update_booking_item(
          booking.id,
          item.id,
          %{note: item.note},
          MenuPlanning.item_version(item)
        )
      end,
      fn menu ->
        item = hd(menu.items)
        MenuPlanning.allow_item_replacement(booking.id, item.id, MenuPlanning.item_version(item))
      end,
      fn menu ->
        item = hd(menu.items)
        MenuPlanning.allow_item_replacement(booking.id, item.id, MenuPlanning.item_version(item))
      end
    ]

    Enum.reduce(writers, initial, fn write, before ->
      {:ok, older_draft} = MenuPlanning.booking_draft(booking.id)
      assert {:ok, _} = write.(before)
      current = MenuPlanning.get_booking_menu(booking.id)
      assert current.lock_version == before.lock_version + 1
      assert {:error, :stale_item} = save(older_draft)
      current
    end)
  end

  test "forged items, duplicate and newly archived recipes roll back the entire save" do
    booking = menu_booking_fixture()
    other = menu_booking_fixture()
    foreign = assign_variant(other, variant_fixture()) |> Map.fetch!(:items) |> hd()
    {:ok, draft} = MenuPlanning.booking_draft(booking.id)

    assert {:error, :invalid_item} =
             save(draft, List.update_at(draft.rows, 0, &Map.put(&1, "id", foreign.id)))

    assert {:error, :invalid_item} = save(draft, tl(draft.rows))
    recipe = recipe_fixture(ingredient_fixture())

    rows =
      List.update_at(
        draft.rows,
        0,
        &Map.merge(&1, %{"recipe_id" => recipe.id, "supplement_recipe_ids" => [recipe.id]})
      )

    assert {:error, :duplicate_recipe} = save(draft, rows)
    {:ok, _} = CozyCheckout.Recipes.archive_recipe(recipe)
    rows = List.update_at(draft.rows, 0, &Map.put(&1, "recipe_id", recipe.id))
    assert {:error, :unavailable_recipe} = save(draft, rows)
    assert MenuPlanning.get_booking_menu(booking.id) == nil
  end

  test "summaries and selected recipes have a bounded number of read queries" do
    recipe = recipe_fixture(ingredient_fixture())
    variant = variant_fixture()

    ids =
      for _ <- 1..3 do
        booking = menu_booking_fixture()
        menu = assign_variant(booking, variant)
        {:ok, draft} = MenuPlanning.booking_draft(booking.id)
        rows = List.update_at(draft.rows, 0, &Map.put(&1, "supplement_recipe_ids", [recipe.id]))
        {:ok, _} = save(draft, rows)
        menu.booking_id
      end

    {_, one} = query_count(fn -> MenuPlanning.booking_menu_summaries([hd(ids)]) end)
    {menus, many} = query_count(fn -> MenuPlanning.booking_menu_summaries(ids) end)
    assert many == one
    assert map_size(menus) == 3
    {_, one_draft} = query_count(fn -> MenuPlanning.booking_draft(hd(ids)) end)
    assert one_draft < 12

    selected =
      menus
      |> Map.values()
      |> Enum.flat_map(& &1.items)
      |> Enum.map(& &1.recipe_id)
      |> Enum.uniq()

    {_, single_recipe} = query_count(fn -> CozyCheckout.Recipes.get_recipes([hd(selected)]) end)
    {_, all_recipes} = query_count(fn -> CozyCheckout.Recipes.get_recipes(selected) end)
    assert single_recipe == all_recipes
  end

  defp query_count(fun) do
    key = {__MODULE__, make_ref()}
    owner = self()

    :telemetry.attach(
      key,
      [:cozy_checkout, :repo, :query],
      fn _, _, _, _ ->
        if self() == owner, do: Process.put(key, Process.get(key, 0) + 1)
      end,
      nil
    )

    try do
      result = fun.()
      {result, Process.get(key, 0)}
    after
      :telemetry.detach(key)
      Process.delete(key)
    end
  end
end
