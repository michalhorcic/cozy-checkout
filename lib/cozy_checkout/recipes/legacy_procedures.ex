defmodule CozyCheckout.Recipes.LegacyProcedures do
  @moduledoc "Conservative, idempotent transfer of source paragraphs. Original notes are never modified."
  import Ecto.Query
  alias CozyCheckout.{Repo, Recipes}
  alias CozyCheckout.Recipes.{Recipe, Method, Procedure}

  def import do
    sources =
      Application.app_dir(:cozy_checkout, "priv/recipes/vegetarian_2026.json")
      |> File.read!()
      |> Jason.decode!()
      |> Map.fetch!("recipes")
      |> Map.new(&{&1["source_key"], &1["notes"]})

    Repo.transaction(fn ->
      # Batch load and lock in the same order used by session creation.
      recipes =
        Repo.all(
          from r in Recipe,
            where: not is_nil(r.notes) and is_nil(r.archived_at),
            order_by: r.id,
            lock: "FOR UPDATE"
        )
        |> Recipes.procedures()

      Enum.count(recipes, fn recipe ->
        if recipe.methods == [] and recipe.notes == sources[recipe.source_key] and
             String.starts_with?(recipe.source_key || "", "kitchen:vegetarian-2026:") do
          methods = extract(recipe.notes)

          Enum.each(Enum.with_index(methods), fn {{name, text}, position} ->
            step =
              Map.merge(Procedure.step(), %{
                "title" => "Příprava",
                "instruction" => text,
                "origin" => "source"
              })

            doc =
              Map.merge(Procedure.empty(), %{
                "steps" => [step],
                "questions" => ["Přiřadit suroviny a ověřit časy pro skutečnou dávku."]
              })

            %Method{recipe_id: recipe.id, position: position}
            |> Method.changeset(%{name: name, status: "draft", document: doc})
            |> Repo.insert!()
          end)

          if methods != [],
            do:
              recipe
              |> Ecto.Changeset.change(
                cooking_notes: Map.merge(source_notes(recipe.notes), recipe.cooking_notes)
              )
              |> Ecto.Changeset.optimistic_lock(:lock_version)
              |> Repo.update!()

          methods != []
        else
          false
        end
      end)
    end)
  end

  def source_notes(notes) do
    storage =
      case Regex.run(~r/Mražení:\s*(.+?)(?:\s*Čas:|\n|$)/u, notes || "", capture: :all_but_first) do
        [text] -> String.trim(text)
        _ -> nil
      end

    side =
      case Regex.run(~r/Příloha:\s*(.+?)(?:\s*Mražení:|\n|$)/u, notes || "",
             capture: :all_but_first
           ) do
        [text] -> if Regex.match?(~r/^žádná\b/iu, text), do: nil, else: String.trim(text)
        _ -> nil
      end

    %{"storage" => storage, "unlinked_side" => side}
    |> Map.reject(fn {_, value} -> is_nil(value) end)
  end

  def extract(notes) do
    notes
    |> String.split("\n")
    |> Enum.flat_map(fn line ->
      cond do
        String.starts_with?(line, "Postup:") ->
          [{"Sporák", String.trim(String.replace_prefix(line, "Postup:", ""))}]

        String.starts_with?(line, "Konvektomat:") ->
          [{"Konvektomat", String.trim(String.replace_prefix(line, "Konvektomat:", ""))}]

        true ->
          []
      end
    end)
  end
end
