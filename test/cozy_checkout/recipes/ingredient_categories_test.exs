defmodule CozyCheckout.Recipes.IngredientCategoriesTest do
  use CozyCheckout.DataCase, async: true
  import CozyCheckout.RecipeFixtures
  alias CozyCheckout.{Recipes, QueryRecorder}
  alias CozyCheckout.Recipes.{Ingredient, IngredientCategory}

  test "migration retains every exact original category and ingredient assignment" do
    rows =
      Repo.query!("""
      SELECT i.legacy_category, c.name, i.category_id
      FROM kitchen_ingredients i
      JOIN kitchen_ingredient_categories c ON c.id = i.category_id
      WHERE i.legacy_category IS NOT NULL
      """).rows

    assert length(rows) == 172
    assert Enum.all?(rows, fn [original, name, _id] -> original == name end)
    groups = Enum.group_by(rows, &hd/1)
    assert map_size(groups) == 22

    assert Enum.all?(groups, fn {_name, values} ->
             values |> Enum.map(&List.last/1) |> Enum.uniq() |> length() == 1
           end)

    assert groups
           |> Enum.map(fn {_name, values} -> values |> hd() |> List.last() end)
           |> Enum.uniq()
           |> length() == 22
  end

  test "new names are normalized and duplicates are rejected by the database too" do
    name = "Žluté koření #{System.unique_integer([:positive])}"
    assert {:ok, category} = Recipes.create_ingredient_category(%{name: "  #{name}   "})
    assert category.name == name
    assert category.name_key == Recipes.normalize(name)

    for variant <- [name, String.upcase(name), Recipes.normalize(name), "  #{name}   "] do
      # Bypass the context to verify the database trigger, with a savepoint so a
      # rejected statement does not abort this test's sandbox transaction.
      assert {:error, cs} =
               %IngredientCategory{}
               |> IngredientCategory.changeset(%{name: variant})
               |> Repo.insert(mode: :savepoint)

      assert errors_on(cs).name != []
    end

    assert {:error, cs} = Recipes.create_ingredient_category(%{name: "   "})
    assert errors_on(cs).name != []
  end

  test "overlapping names stay separate; renaming changes labels without changing ingredient IDs" do
    suffix = System.unique_integer([:positive])
    first = ingredient_category_fixture(%{name: "Maso #{suffix}"})
    second = ingredient_category_fixture(%{name: "Maso a uzeniny #{suffix}"})
    ingredient = ingredient_fixture(%{category_id: first.id})
    recipe = recipe_fixture(ingredient)
    assert first.id != second.id

    assert {:ok, renamed} =
             Recipes.update_ingredient_category(first, %{name: "Čerstvé maso #{suffix}"})

    assert Recipes.get_ingredient!(ingredient.id).category.name == renamed.name
    assert Recipes.get_ingredient!(ingredient.id).category_id == first.id
    assert [found] = Recipes.list_ingredients(renamed.name)
    assert found.id == ingredient.id
    assert hd(Recipes.get_recipe!(recipe.id).lines).ingredient.category.name == renamed.name
    assert Recipes.get_ingredient_category!(second.id).name == second.name
    assert {:error, :stale} = Recipes.update_ingredient_category(first, %{name: "Starý formulář"})
  end

  test "manual reassignment allows archiving and restoration; archived ingredients count as usage" do
    source = ingredient_category_fixture()
    target = ingredient_category_fixture()
    ingredient = ingredient_fixture(%{category_id: source.id})
    assert Recipes.ingredient_category_counts()[source.id] == 1
    assert {:error, :in_use} = Recipes.archive_ingredient_category(source)
    assert {:ok, ingredient} = Recipes.archive_ingredient(ingredient)
    assert {:error, :in_use} = Recipes.archive_ingredient_category(source)
    assert {:ok, ingredient} = Recipes.update_ingredient(ingredient, %{category_id: target.id})
    assert ingredient.category_id == target.id
    assert {:ok, archived} = Recipes.archive_ingredient_category(source)
    refute Enum.any?(Recipes.list_ingredient_categories(), &(&1.id == source.id))
    assert Enum.any?(Recipes.list_ingredient_categories(true), &(&1.id == source.id))

    assert {:error, cs} =
             Recipes.create_ingredient(%{
               name: "Archivovaná kategorie",
               category_id: source.id,
               base_unit: "kg"
             })

    assert errors_on(cs).category_id != []
    assert {:error, cs} = Recipes.update_ingredient(ingredient, %{category_id: source.id})
    assert errors_on(cs).category_id != []
    assert {:error, cs} = Recipes.create_ingredient_category(%{name: source.name})
    assert errors_on(cs).name != []
    assert {:ok, restored} = Recipes.restore_ingredient_category(archived)
    assert is_nil(restored.archived_at)
    assert {:error, :stale} = Recipes.archive_ingredient_category(source)
  end

  test "ingredient writes require an existing category ID and ignore legacy free text" do
    attrs = %{name: "Neplatná kategorie #{System.unique_integer([:positive])}", base_unit: "kg"}

    for extra <- [
          %{category: "Volný text"},
          %{category_id: Ecto.UUID.generate()},
          %{category_id: "invalid"},
          %{category_id: "warehouse worker"}
        ] do
      assert {:error, cs} = Recipes.create_ingredient(Map.merge(attrs, extra))
      assert errors_on(cs).category_id != []
    end
  end

  test "malformed category IDs are changeset errors on create and update" do
    ingredient = ingredient_fixture()

    for id <- ["invalid", "warehouse worker"] do
      cs = Ingredient.changeset(ingredient, %{category_id: id})
      refute cs.valid?
      assert errors_on(cs).category_id != []
      assert {:error, cs} = Recipes.update_ingredient(ingredient, %{category_id: id})
      assert errors_on(cs).category_id != []
      assert Recipes.get_ingredient!(ingredient.id).category_id == ingredient.category_id
    end
  end

  test "category name collisions are rejected on rename and stale restoration cannot overwrite edits" do
    first = ingredient_category_fixture()
    second = ingredient_category_fixture()

    assert {:error, cs} =
             Recipes.update_ingredient_category(second, %{name: String.upcase(first.name)})

    assert errors_on(cs).name != []
    assert {:ok, archived} = Recipes.archive_ingredient_category(second)

    assert {:ok, _renamed} =
             Recipes.update_ingredient_category(archived, %{
               name: "Přejmenovaná #{System.unique_integer([:positive])}"
             })

    assert {:error, :stale} = Recipes.restore_ingredient_category(archived)
  end

  test "ingredient lists and recipe batches join categories without per-row queries" do
    prefix = "Hromadné kategorie #{System.unique_integer([:positive])}"
    ingredients = for index <- 1..8, do: ingredient_fixture(%{name: "#{prefix} #{index}"})
    recipes = Enum.map(ingredients, &recipe_fixture/1)
    {rows, queries} = QueryRecorder.record(fn -> Recipes.list_ingredients(prefix) end)
    assert length(rows) == 8
    assert length(queries) == 1
    assert Enum.all?(rows, &Ecto.assoc_loaded?(&1.category))

    {loaded, queries} =
      QueryRecorder.record(fn -> Recipes.get_recipes(Enum.map(recipes, & &1.id)) end)

    assert length(queries) == 3

    assert Enum.all?(loaded, fn recipe ->
             Enum.all?(recipe.lines, &Ecto.assoc_loaded?(&1.ingredient.category))
           end)

    assert Repo.aggregate(Ingredient, :count) >= 172
  end
end
