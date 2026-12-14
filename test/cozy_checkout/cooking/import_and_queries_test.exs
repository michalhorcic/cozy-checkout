defmodule CozyCheckout.Cooking.ImportAndQueriesTest do
  use CozyCheckout.DataCase, async: false
  import CozyCheckout.RecipeFixtures
  alias CozyCheckout.{Recipes, Repo}
  alias CozyCheckout.Recipes.{Recipe, Procedure, LegacyProcedures, PilotProcedures}

  test "safe import keeps all original notes, skips existing methods and is idempotent" do
    recipe =
      Repo.get_by!(Recipe, source_key: "kitchen:vegetarian-2026:01:v1")
      |> then(&Recipes.get_recipe!(&1.id))

    original = recipe.notes
    assert {:ok, _} = PilotProcedures.import()
    assert {:ok, _} = LegacyProcedures.import()
    first = Recipes.procedures(Recipes.get_recipe!(recipe.id))
    assert first.methods != []
    assert first.notes == original
    assert Enum.all?(first.methods, &(&1.status == "draft"))
    assert {:ok, 0} = LegacyProcedures.import()
    assert {:ok, 0} = PilotProcedures.import()
    assert Recipes.procedures(Recipes.get_recipe!(recipe.id)).methods == first.methods
  end

  test "edited notes never get replaced or automatically interpreted" do
    recipe =
      Repo.get_by!(Recipe, source_key: "kitchen:vegetarian-2026:02:v1")
      |> then(&Recipes.get_recipe!(&1.id))

    {:ok, recipe} = Recipes.update_recipe(recipe, %{notes: "Moje ruční poznámka"})
    assert {:ok, _} = LegacyProcedures.import()
    current = Recipes.procedures(Recipes.get_recipe!(recipe.id))
    assert current.notes == "Moje ruční poznámka"
    assert current.methods == []
  end

  test "catalogue summaries and bulk methods have bounded SQL query counts" do
    parent = self()
    tag = make_ref()
    key = {__MODULE__, tag}

    :ok =
      :telemetry.attach(
        key,
        [:cozy_checkout, :repo, :query],
        fn _, _, _, {pid, ref} ->
          send(pid, {:recipe_query, ref})
        end,
        {parent, tag}
      )

    on_exit(fn -> :telemetry.detach(key) end)
    r = recipe_fixture()
    s = Map.merge(Procedure.step(), %{"title" => "Krok", "instruction" => "Práce"})

    {:ok, _} =
      Recipes.save_method(r, nil, %{
        "name" => "Sporák",
        "document" => Map.put(Procedure.empty(), "steps", [s])
      })

    drain(tag)
    Recipes.list_recipes()
    baseline = drain(tag)
    for _ <- 1..8, do: recipe_fixture()
    drain(tag)
    Recipes.list_recipes()
    assert drain(tag) == baseline
    assert Enum.find(Recipes.list_recipes(), &(&1.id == r.id)).procedure_status == "draft"
    drain(tag)
    Recipes.get_recipes([r.id]) |> Recipes.procedures()
    single = drain(tag)
    ids = Recipes.list_recipes() |> Enum.take(10) |> Enum.map(& &1.id)
    drain(tag)
    Recipes.get_recipes(ids) |> Recipes.procedures()
    assert drain(tag) == single
  end

  defp drain(tag, n \\ 0) do
    receive do
      {:recipe_query, ^tag} -> drain(tag, n + 1)
    after
      0 -> n
    end
  end
end
