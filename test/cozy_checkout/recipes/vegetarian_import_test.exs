defmodule CozyCheckout.Recipes.VegetarianImportTest do
  use CozyCheckout.DataCase, async: false
  alias CozyCheckout.Recipes
  alias CozyCheckout.Recipes.{Recipe, Ingredient, Consumption}

  Code.require_file(
    "../../../priv/repo/migrations/20261213120000_import_vegetarian_recipes.exs",
    __DIR__
  )

  alias CozyCheckout.Repo.Migrations.ImportVegetarianRecipes, as: Import

  defp snapshot do
    Application.app_dir(:cozy_checkout, "priv/recipes/vegetarian_2026.json")
    |> File.read!()
    |> Jason.decode!()
    |> Map.fetch!("recipes")
  end

  test "all 20 recipes preserve source amounts, notes and compatible links and scale exactly" do
    assert length(snapshot()) == 20

    assert Repo.aggregate(
             from(r in Recipe, where: like(r.source_key, "kitchen:vegetarian-2026:%")),
             :count
           ) == 20

    for expected <- snapshot() do
      recipe =
        Repo.get_by!(Recipe, source_key: expected["source_key"])
        |> then(&Recipes.get_recipe!(&1.id))

      assert Decimal.equal?(recipe.base_servings, 4)
      assert recipe.notes == expected["notes"]

      for label <- [
            "Postup:",
            "Konvektomat:",
            "Masová varianta:",
            "Příloha:",
            "Mražení:",
            "Společné provozní předpoklady:"
          ] do
        assert recipe.notes =~ label
      end

      assert length(recipe.lines) == length(expected["lines"])

      for {line, source} <- Enum.zip(recipe.lines, expected["lines"]) do
        assert line.ingredient_id == Repo.get_by!(Ingredient, name: source["ingredient_name"]).id
        assert Decimal.equal?(line.quantity, source["quantity"])
        assert line.unit == source["unit"]
        assert line.notes == source["notes"]
        assert Recipes.compatible?(line.unit, line.ingredient.base_unit)
      end

      base = Consumption.calculate([recipe], 4, 0, "0.7")
      double = Consumption.calculate([recipe], 8, 0, "0.7")
      half = Consumption.calculate([recipe], 2, 0, "0.7")
      assert base.issues == []

      for {a, b, c} <- Enum.zip([base.quantities, double.quantities, half.quantities]) do
        assert a.id == b.id and a.id == c.id
        assert Decimal.equal?(b.quantity, Decimal.mult(a.quantity, 2))
        assert Decimal.equal?(c.quantity, Decimal.div(a.quantity, 2))
      end
    end
  end

  test "source exceptions retain ranges, alternatives and piece units" do
    recipes = Map.new(snapshot(), &{&1["name"], &1})

    pasta =
      recipes["Krémové těstoviny s houbami"]["lines"]
      |> Enum.find(&(&1["ingredient_name"] == "Vývar zeleninový"))

    assert pasta["quantity"] == "600"
    assert pasta["notes"] == "600–750 ml vývaru"

    orzo =
      recipes["Orzo s rajčaty a mozzarellou"]["lines"]
      |> Enum.find(&(&1["ingredient_name"] == "Vývar zeleninový"))

    assert orzo["quantity"] == "500"
    assert orzo["notes"] == "500–650 ml vývaru"

    leaf =
      recipes["Italské bramborové ragú s čočkou"]["lines"]
      |> Enum.find(&(&1["ingredient_name"] == "Bobkový list"))

    assert leaf["quantity"] == "1" and leaf["unit"] == "ks"

    assert recipes["Těstoviny alla Norma s fazolemi"]["notes"] =~
             "400 g mletého hovězího nebo italské klobásy"
  end

  test "fresh import reuses existing ingredients and leaves the original catalogue untouched" do
    Repo.delete_all(from(r in Recipe, where: like(r.source_key, "kitchen:vegetarian-2026:%")))
    Repo.delete_all(from(i in Ingredient, where: like(i.source_key, "kitchen:vegetarian-2026:%")))
    original_recipes = Repo.all(from(r in Recipe, order_by: r.id))
    original_ingredients = Repo.all(from(i in Ingredient, order_by: i.id))
    Import.import_snapshot(Repo)
    assert Repo.aggregate(Recipe, :count) == length(original_recipes) + 20
    for recipe <- original_recipes, do: assert(Repo.get!(Recipe, recipe.id) == recipe)

    for ingredient <- original_ingredients,
        do: assert(Repo.get!(Ingredient, ingredient.id) == ingredient)

    assert Repo.aggregate(from(i in Ingredient, where: i.name == "Cibule"), :count) == 1
    assert Repo.get_by!(Ingredient, name: "Passata (hmotnost)").base_unit == "kg"
    assert Repo.get_by!(Ingredient, name: "Passata").base_unit == "l"
  end

  test "reimport and rollback preserve edits, archives and all existing rows" do
    recipe = Repo.get_by!(Recipe, source_key: hd(snapshot())["source_key"])

    Repo.update_all(from(r in Recipe, where: r.id == ^recipe.id),
      set: [
        name: "Upravené chilli",
        notes: "Vlastní postup",
        archived_at: DateTime.utc_now() |> DateTime.truncate(:second)
      ]
    )

    before = Repo.all(from(r in Recipe, order_by: r.id))
    ingredients = Repo.all(from(i in Ingredient, order_by: i.id))
    Import.import_snapshot(Repo)
    Import.down()
    assert Repo.all(from(r in Recipe, order_by: r.id)) == before
    assert Repo.all(from(i in Ingredient, order_by: i.id)) == ingredients
  end

  test "normalized existing name is preserved even without import key" do
    [first | _] = snapshot()
    recipe = Repo.get_by!(Recipe, source_key: first["source_key"])

    Repo.update_all(from(r in Recipe, where: r.id == ^recipe.id),
      set: [name: "  CHILLI SIN CARNE  ", source_key: nil]
    )

    count = Repo.aggregate(Recipe, :count)
    Import.import_snapshot(Repo)
    assert Repo.aggregate(Recipe, :count) == count
    assert Repo.get!(Recipe, recipe.id).source_key == nil
  end
end
