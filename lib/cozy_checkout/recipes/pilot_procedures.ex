defmodule CozyCheckout.Recipes.PilotProcedures do
  @moduledoc "Reviewable pilot procedures, only for unchanged source recipes without an existing method."
  import Ecto.Query
  alias CozyCheckout.{Repo, Recipes}
  alias CozyCheckout.Recipes.{Recipe, Method, Procedure}

  def import do
    path = Application.app_dir(:cozy_checkout, "priv/recipes/cooking_pilot.json")
    %{"recipes" => pilots} = path |> File.read!() |> Jason.decode!()

    Repo.transaction(fn ->
      names = Enum.map(pilots, & &1["name"])

      recipes =
        Repo.all(from r in Recipe, where: r.name in ^names, order_by: r.id, lock: "FOR UPDATE")
        |> Recipes.procedures()

      recipes =
        Repo.preload(recipes,
          lines:
            from(l in CozyCheckout.Recipes.RecipeLine, order_by: l.position, preload: :ingredient)
        )

      Enum.count(pilots, fn pilot ->
        recipe = Enum.find(recipes, &(&1.name == pilot["name"]))

        if recipe && recipe.methods == [] && unchanged?(recipe, pilot["source"]) do
          Enum.each(Enum.with_index(pilot["methods"]), fn {method, position} ->
            steps =
              Enum.map(method["steps"], fn s ->
                Map.update!(s, "uses", fn uses ->
                  Enum.map(uses, fn u ->
                    %{
                      "line_id" => Enum.at(recipe.lines, u["index"]).id,
                      "share" => u["share"],
                      "preparation" => u["preparation"]
                    }
                  end)
                end)
              end)

            doc =
              Map.merge(Procedure.empty(), %{
                "steps" => steps,
                "questions" => ["Ověřit časy, vybavení a postup pro skutečnou dávku."]
              })

            {:ok, _} = Procedure.validate(doc, Enum.map(recipe.lines, & &1.id))

            %Method{recipe_id: recipe.id, position: position}
            |> Method.changeset(%{name: method["name"], status: "draft", document: doc})
            |> Repo.insert!()
          end)

          recipe
          |> Ecto.Changeset.change(
            cooking_notes:
              Map.merge(
                CozyCheckout.Recipes.LegacyProcedures.source_notes(recipe.notes),
                recipe.cooking_notes
              )
          )
          |> Ecto.Changeset.optimistic_lock(:lock_version)
          |> Repo.update!()

          true
        else
          false
        end
      end)
    end)
  end

  defp unchanged?(recipe, source) do
    Decimal.equal?(recipe.base_servings, Decimal.new(source["base_servings"])) and
      (recipe.notes || "") == (source["notes"] || "") and
      length(recipe.lines) == length(source["lines"]) and
      Enum.all?(Enum.zip(recipe.lines, source["lines"]), fn {line, original} ->
        line.ingredient.name == original["ingredient_name"] and line.unit == original["unit"] and
          Decimal.equal?(line.quantity, Decimal.new(original["quantity"]))
      end)
  end
end
