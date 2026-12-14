defmodule CozyCheckout.Cooking.Experience do
  @moduledoc "Explicit, revision-checked improvements; cooking snapshots remain unchanged."
  import Ecto.Query
  import Ecto.Changeset
  alias CozyCheckout.{Repo, Recipes}
  alias CozyCheckout.Cooking.Session
  alias CozyCheckout.Recipes.{Recipe, Method}

  def record(session, id, params) do
    step = Enum.find(session.snapshot["steps"], &(&1["id"] == id)) || Repo.rollback(:invalid_step)

    component =
      Enum.find(
        session.snapshot["components"],
        &Enum.any?(&1["steps"], fn s -> s["id"] == step["id"] end)
      ) ||
        Repo.rollback(:invalid_recipe)

    text = String.trim(params["text"] || "")
    if text == "" or String.length(text) > 2000, do: Repo.rollback(:invalid_note)
    field = params["field"] || ""
    old = original(component, step, field, params["line_id"])
    value = value(field, params["value"] || "")
    source_id = step["source_step_id"] || source_id(component, id)

    note = %{
      "id" => Ecto.UUID.generate(),
      "step_id" => id,
      "source_step_id" => source_id,
      "recipe_name" => component["name"],
      "step_title" => step["title"],
      "method_name" => component["method"],
      "base_servings" => component["base_servings"],
      "recipe_id" => component["id"],
      "method_id" => component["method_id"],
      "text" => text,
      "field" => field,
      "old" => old,
      "new" => value,
      "line_id" => params["line_id"],
      "applied" => false,
      "adults" => session.snapshot["adults"],
      "children" => session.snapshot["children"],
      "factor" => session.snapshot["factor"],
      "batch" => step["batch"]
    }

    Map.update(session.state, "step_notes", [note], &(&1 ++ [note]))
  end

  defp source_id(component, id) do
    id
    |> String.replace_prefix(component["id"] <> ":", "")
    |> String.replace(~r/:batch:[0-9]+$/, "")
  end

  defp original(component, _step, "quantity", line_id) do
    line = Enum.find(component["lines"], &(&1["id"] == line_id)) || Repo.rollback(:invalid_line)
    line["norm_quantity"] || Repo.rollback(:legacy_quantity)
  end

  defp original(_, _, "", _), do: nil

  defp original(_, step, field, _)
       when field in ~w(temperature core_temperature mode humidity tip),
       do: get_in(step, ["parameters", field]) || ""

  defp original(_, step, field, _) when field in ~w(instruction active wait timer),
    do: step[field]

  defp original(_, _, _, _), do: Repo.rollback(:invalid_field)

  defp value("", _), do: nil

  defp value(field, input) when field in ~w(active wait timer) do
    # The proposal form uses minutes; stored values remain seconds.
    with {minutes, ""} <- Decimal.parse(String.replace(input, ",", ".")),
         seconds = Decimal.mult(minutes, 60),
         true <- Decimal.equal?(seconds, Decimal.round(seconds, 0)),
         n = Decimal.to_integer(seconds),
         true <- n in 0..172_800 do
      n
    else
      _ -> Repo.rollback(:invalid_duration)
    end
  end

  defp value("quantity", input) do
    with {amount, ""} <- Decimal.parse(String.replace(input, ",", ".")),
         true <- Decimal.compare(amount, 0) != :lt do
      to_string(amount)
    else
      _ -> Repo.rollback(:invalid_quantity)
    end
  end

  defp value(_, input) do
    if String.trim(input) == "" or String.length(input) > 1000 or
         String.contains?(input, ["<", ">"]),
       do: Repo.rollback(:invalid_value)

    String.trim(input)
  end

  def accept(session, controller, ids) when is_list(ids) do
    Repo.transaction(fn ->
      current = Repo.one!(from s in Session, where: s.id == ^session.id, lock: "FOR UPDATE")
      if current.lock_version != session.lock_version, do: Repo.rollback(:stale)
      if current.controller != controller, do: Repo.rollback(:other_device)
      notes = current.state["step_notes"] || []

      selected =
        Enum.filter(notes, &(&1["id"] in ids and not &1["applied"] and &1["field"] != ""))

      if Enum.any?(ids, fn id -> not Enum.any?(notes, &(&1["id"] == id)) end),
        do: Repo.rollback(:invalid_note)

      # One catalogue load per selected recipe, never per card or clock tick.
      revisions =
        Enum.reduce(
          Enum.group_by(selected, & &1["recipe_id"]) |> Enum.sort_by(&elem(&1, 0)),
          current.state["accepted_revisions"] || %{},
          fn {recipe_id, changes}, revisions ->
            locked = Repo.one!(from r in Recipe, where: r.id == ^recipe_id, lock: "FOR UPDATE")
            if locked.archived_at, do: Repo.rollback(:archived_recipe)
            component = Enum.find(current.snapshot["components"], &(&1["id"] == recipe_id))

            if locked.lock_version != (revisions[recipe_id] || component["revision"]),
              do: Repo.rollback(:recipe_changed)

            recipe = Recipes.get_recipe!(recipe_id) |> Recipes.procedures()

            Enum.each(Enum.group_by(changes, & &1["method_id"]), fn {method_id, proposals} ->
              method =
                Enum.find(recipe.methods, &(&1.id == method_id)) || Repo.rollback(:invalid_method)

              document =
                Enum.reduce(
                  Enum.reject(proposals, &(&1["field"] == "quantity")),
                  method.document,
                  &apply_step/2
                )

              if document != method.document do
                document = Map.put(document, "verified_for", "")

                case Recipes.save_method(Recipes.get_recipe!(recipe_id), method, %{
                       "name" => method.name,
                       "status" => "reviewed",
                       "document" => document
                     }) do
                  {:ok, _} -> :ok
                  {:error, error} -> Repo.rollback(error)
                end
              end
            end)

            quantities = Enum.filter(changes, &(&1["field"] == "quantity"))

            lines =
              Enum.map(recipe.lines, fn line ->
                selected = Enum.filter(quantities, &(&1["line_id"] == line.id))

                amount =
                  Enum.reduce(selected, to_string(line.quantity), fn proposal, old ->
                    if not Decimal.equal?(old, proposal["old"]),
                      do: Repo.rollback(:recipe_changed)

                    proposal["new"]
                  end)

                %{
                  id: line.id,
                  ingredient_id: line.ingredient_id,
                  quantity: amount,
                  unit: line.unit,
                  notes: line.notes,
                  position: line.position
                }
              end)

            fresh = Recipes.get_recipe!(recipe_id)

            history =
              (fresh.cooking_notes["improvements"] || []) ++
                Enum.map(changes, &Map.put(&1, "session_id", current.id))

            attrs = %{"cooking_notes" => Map.put(fresh.cooking_notes, "improvements", history)}
            attrs = if quantities == [], do: attrs, else: Map.put(attrs, "lines", lines)

            saved =
              case Recipes.update_recipe(fresh, attrs) do
                {:ok, saved} -> saved
                {:error, error} -> Repo.rollback(error)
              end

            # Any norm change invalidates all methods' previous verification claims.
            if quantities != [] do
              Repo.update_all(
                from(m in Method,
                  where: m.recipe_id == ^recipe_id and is_nil(m.archived_at),
                  update: [
                    set: [
                      status: "reviewed",
                      document:
                        fragment(
                          "jsonb_set(?, '{verified_for}', ?::jsonb)",
                          m.document,
                          ^""
                        )
                    ],
                    inc: [lock_version: 1]
                  ]
                ),
                []
              )
            end

            Map.put(revisions, recipe_id, saved.lock_version)
          end
        )

      applied = Enum.map(selected, & &1["id"])

      state =
        current.state
        |> Map.put(
          "step_notes",
          Enum.map(notes, fn n ->
            if n["id"] in applied, do: Map.put(n, "applied", true), else: n
          end)
        )
        |> Map.put("accepted_revisions", revisions)

      current |> change(state: state) |> optimistic_lock(:lock_version) |> Repo.update!()
    end)
  end

  def review(session, controller) do
    Repo.transaction(fn ->
      current = Repo.one!(from s in Session, where: s.id == ^session.id, lock: "FOR UPDATE")
      if current.lock_version != session.lock_version, do: Repo.rollback(:stale)
      if current.controller != controller, do: Repo.rollback(:other_device)
      notes = current.state["step_notes"] || []

      ids =
        notes
        |> Enum.reject(&(&1["applied"] or &1["field"] == ""))
        |> Enum.map(& &1["recipe_id"])
        |> Enum.uniq()

      recipes = Recipes.get_recipes(ids) |> Recipes.procedures() |> Map.new(&{&1.id, &1})

      notes =
        Enum.map(notes, fn note ->
          if note["recipe_id"] in ids and not note["applied"] and note["field"] != "" do
            recipe = recipes[note["recipe_id"]] || Repo.rollback(:invalid_recipe)

            old =
              if note["field"] == "quantity" do
                line =
                  Enum.find(recipe.lines, &(&1.id == note["line_id"])) ||
                    Repo.rollback(:invalid_line)

                component = Enum.find(current.snapshot["components"], &(&1["id"] == recipe.id))
                original_line = Enum.find(component["lines"], &(&1["id"] == line.id))

                if line.unit != original_line["norm_unit"] or
                     not Decimal.equal?(recipe.base_servings, component["base_servings"]),
                   do: Repo.rollback(:basis_changed)

                to_string(line.quantity)
              else
                method =
                  Enum.find(recipe.methods, &(&1.id == note["method_id"])) ||
                    Repo.rollback(:invalid_method)

                step =
                  Enum.find(method.document["steps"], &(&1["id"] == note["source_step_id"])) ||
                    Repo.rollback(:invalid_step)

                original(%{}, step, note["field"], nil)
              end

            note |> Map.put_new("recorded_old", note["old"]) |> Map.put("old", old)
          else
            note
          end
        end)

      revisions =
        Enum.reduce(recipes, current.state["accepted_revisions"] || %{}, fn {id, recipe}, acc ->
          Map.put(acc, id, recipe.lock_version)
        end)

      state =
        current.state |> Map.put("step_notes", notes) |> Map.put("accepted_revisions", revisions)

      current |> change(state: state) |> optimistic_lock(:lock_version) |> Repo.update!()
    end)
  end

  defp apply_step(proposal, doc) do
    steps =
      Enum.map(doc["steps"], fn step ->
        if step["id"] == proposal["source_step_id"] do
          field = proposal["field"]

          if field in ~w(temperature core_temperature mode humidity tip) do
            params = step["parameters"] || %{}
            if (params[field] || "") != proposal["old"], do: Repo.rollback(:recipe_changed)
            Map.put(step, "parameters", Map.put(params, field, proposal["new"]))
          else
            if step[field] != proposal["old"], do: Repo.rollback(:recipe_changed)
            Map.put(step, field, proposal["new"])
          end
        else
          step
        end
      end)

    if not Enum.any?(steps, &(&1["id"] == proposal["source_step_id"])),
      do: Repo.rollback(:invalid_step)

    Map.put(doc, "steps", steps)
  end
end
