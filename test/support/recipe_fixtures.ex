defmodule CozyCheckout.RecipeFixtures do
  alias CozyCheckout.Recipes

  def ingredient_category_fixture(attrs \\ %{}) do
    {:ok, category} =
      Recipes.create_ingredient_category(
        Map.merge(%{name: "Kategorie #{System.unique_integer([:positive])}"}, attrs)
      )

    category
  end

  def ingredient_fixture(attrs \\ %{}) do
    {name, attrs} = Map.pop(attrs, :category, "Test #{System.unique_integer([:positive])}")

    attrs =
      if Map.has_key?(attrs, :category_id) do
        attrs
      else
        category =
          Enum.find(Recipes.list_ingredient_categories(), &(&1.name == name)) ||
            ingredient_category_fixture(%{name: name})

        Map.put(attrs, :category_id, category.id)
      end

    {:ok, ingredient} =
      Recipes.create_ingredient(
        Map.merge(
          %{
            name: "Surovina #{System.unique_integer([:positive])}",
            base_unit: "kg"
          },
          attrs
        )
      )

    ingredient
  end

  def recipe_fixture(ingredient \\ ingredient_fixture(), attrs \\ %{}) do
    {:ok, recipe} =
      Recipes.create_recipe(
        Map.merge(
          %{
            name: "Recept #{System.unique_integer([:positive])}",
            base_servings: "10",
            lines: [%{ingredient_id: ingredient.id, quantity: "2", unit: ingredient.base_unit}]
          },
          attrs
        )
      )

    recipe
  end
end
