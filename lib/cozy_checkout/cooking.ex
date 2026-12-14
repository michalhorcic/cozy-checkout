defmodule CozyCheckout.Cooking do
  @moduledoc "Server-owned cooking snapshots. No stock, freezer or catalogue mutations."
  import Ecto.Query
  import Ecto.Changeset
  alias CozyCheckout.{Repo, Recipes}
  alias CozyCheckout.Cooking.{Session, Planner}
  alias CozyCheckout.Recipes.{Recipe, Consumption, Procedure}

  def get!(id), do: Repo.get!(Session, id)

  def recent do
    Repo.all(
      from s in Session, where: is_nil(s.finished_at), order_by: [desc: s.updated_at], limit: 20
    )
  end

  def start_for_menu(
        id,
        expected_version,
        expected_counts,
        selections,
        adults,
        children,
        factor,
        controller,
        opts
      ) do
    Repo.transaction(fn ->
      item = CozyCheckout.Recipes.Links.load!("booking", id)

      Repo.one!(
        from b in CozyCheckout.Bookings.Booking,
          where: b.id == ^item.booking_menu.booking_id,
          lock: "FOR UPDATE"
      )

      result =
        case Consumption.for_booking_item(id) do
          {:ok, result} -> result
          _ -> Repo.rollback(:stale_menu)
        end

      if CozyCheckout.Recipes.Links.version(result.item) != expected_version or
           {result.adults, result.children, result.factor} != expected_counts,
         do: Repo.rollback(:stale_menu)

      existing =
        Repo.one(
          from s in Session,
            where: is_nil(s.finished_at) and fragment("?->>'menu_item_id' = ?", s.snapshot, ^id),
            order_by: [desc: s.inserted_at],
            limit: 1
        )

      if existing do
        existing
      else
        case start(
               Enum.map(result.recipes, & &1.id),
               selections,
               adults,
               children,
               factor,
               controller,
               Map.put(opts, "menu_item_id", id)
             ) do
          {:ok, session} -> session
          {:error, error} -> Repo.rollback(error)
        end
      end
    end)
  end

  def start(ids, selections, adults, children, factor, controller, opts \\ %{}) do
    Repo.transaction(fn ->
      # Lock all recipe rows together: method edits and ingredient edits use these same revisions.
      Repo.all(from r in Recipe, where: r.id in ^ids, order_by: r.id, lock: "FOR SHARE")
      recipes = Recipes.get_recipes(ids) |> Recipes.procedures()

      if length(recipes) != length(Enum.uniq(ids)) or recipes == [],
        do: Repo.rollback(:missing_recipe)

      components =
        Enum.map(recipes, fn recipe ->
          method =
            if selections[recipe.id] do
              Enum.find(recipe.methods, &(&1.id == selections[recipe.id]))
            else
              List.first(recipe.methods)
            end

          if is_nil(method), do: Repo.rollback({:missing_procedure, recipe.name})

          case Procedure.validate(method.document, Enum.map(recipe.lines, & &1.id)) do
            {:error, _} -> Repo.rollback(:invalid_procedure)
            _ -> :ok
          end

          issues = Procedure.issues(method.document, recipe.lines)
          if issues != [], do: Repo.rollback({:incomplete_procedure, recipe.name, issues})

          rows = Consumption.by_line(recipe, adults, children, factor)

          steps =
            Enum.map(method.document["steps"], fn s ->
              s
              |> Map.put("source_step_id", s["id"])
              |> Map.put("id", recipe.id <> ":" <> s["id"])
              |> Map.put("recipe", recipe.name)
              |> Map.update!("after", fn deps ->
                Enum.map(deps, &Map.update!(&1, "id", fn id -> recipe.id <> ":" <> id end))
              end)
              |> Map.put(
                "ingredients",
                Enum.map(s["uses"], fn u ->
                  row = rows[u["line_id"]]

                  %{
                    "line_id" => u["line_id"],
                    "name" => row.name,
                    "quantity" =>
                      Decimal.to_string(
                        Decimal.mult(row.quantity, Decimal.new(u["share"])),
                        :normal
                      ),
                    "unit" => row.unit,
                    "preparation" => u["preparation"],
                    "notes" => row.notes
                  }
                end)
              )
            end)

          %{
            "id" => recipe.id,
            "name" => recipe.name,
            "method" => method.name,
            "method_id" => method.id,
            "base_servings" => to_string(recipe.base_servings),
            "status" => method.status,
            "revision" => recipe.lock_version,
            "method_revision" => method.lock_version,
            "notes" => recipe.notes,
            "cooking_notes" => recipe.cooking_notes,
            "steps" => steps,
            "template_steps" => steps,
            "batch_servings" => method.document["batch_servings"],
            "lines" =>
              Enum.map(rows, fn {id, r} ->
                %{
                  "id" => id,
                  "name" => r.name,
                  "quantity" => Decimal.to_string(r.quantity, :normal),
                  "base_quantity" => base_quantity(recipe, id),
                  "norm_quantity" => to_string(Enum.find(recipe.lines, &(&1.id == id)).quantity),
                  "norm_unit" => Enum.find(recipe.lines, &(&1.id == id)).unit,
                  "position" => Enum.find(recipe.lines, &(&1.id == id)).position,
                  "base_range_max" => base_range_max(recipe, id),
                  "unit" => r.unit,
                  "notes" => r.notes
                }
              end)
          }
        end)

      effective = Decimal.add(adults, Decimal.mult(children, Decimal.new(to_string(factor))))
      components = Enum.map(components, &materialize_component(&1, effective))
      steps = Enum.flat_map(components, & &1["steps"])
      {:ok, planned} = Planner.plan(steps, opts["capacities"] || %{})

      {target_utc, target_offset} = normalize_target(opts["target"], opts["target_offset"] || "0")

      snapshot = %{
        "version" => 1,
        "target_utc" => target_utc,
        "target_offset" => target_offset,
        "components" => components,
        "steps" => planned,
        "adults" => adults,
        "children" => children,
        "factor" => to_string(factor),
        "target" => opts["target"],
        "capacities" => opts["capacities"] || %{},
        "back" => opts["back"],
        "menu_item_id" => opts["menu_item_id"],
        "created_at" => System.system_time(:second)
      }

      Repo.insert!(%Session{
        snapshot: snapshot,
        controller: controller,
        state: %{"phase" => "prepare", "steps" => %{}, "timers" => %{}}
      })
    end)
  end

  defp normalize_target(target, _) when target in [nil, ""], do: {nil, 0}

  defp normalize_target(target, offset) do
    with {minutes, ""} when minutes in -840..840 <- Integer.parse(to_string(offset)),
         {:ok, local} <-
           NaiveDateTime.from_iso8601(target <> if(byte_size(target) == 16, do: ":00", else: "")) do
      utc = local |> NaiveDateTime.add(minutes * 60) |> DateTime.from_naive!("Etc/UTC")
      {DateTime.to_iso8601(utc), minutes}
    else
      _ -> Repo.rollback(:invalid_target)
    end
  end

  def command(session, controller, command, now \\ System.system_time(:second)) do
    Repo.transaction(fn ->
      current = Repo.one!(from s in Session, where: s.id == ^session.id, lock: "FOR UPDATE")
      if current.lock_version != session.lock_version, do: Repo.rollback(:stale)

      if command != :takeover and current.controller != controller,
        do: Repo.rollback(:other_device)

      if not is_nil(current.finished_at) and command != :takeover and
           not match?({:note, _}, command) and not match?({:experience, _, _}, command),
         do: Repo.rollback(:finished)

      attrs =
        case command do
          :takeover -> %{controller: controller}
          {:order, id, direction} -> %{snapshot: reorder(current.snapshot, id, direction)}
          _ -> %{state: apply_command(current, command, now)}
        end

      attrs =
        if command == :finish,
          do: Map.put(attrs, :finished_at, DateTime.from_unix!(now)),
          else: attrs

      saved = current |> change(attrs) |> optimistic_lock(:lock_version) |> Repo.update!()

      saved
    end)
    |> publish()
  end

  defp publish({:ok, %Session{} = session} = result) do
    Phoenix.PubSub.broadcast(
      CozyCheckout.PubSub,
      "cooking:#{session.id}",
      {:cooking_changed, session.id}
    )

    result
  end

  defp publish(result), do: result

  defp reorder(snapshot, id, direction) do
    steps = snapshot["steps"]
    index = Enum.find_index(steps, &(&1["id"] == id)) || Repo.rollback(:invalid_step)

    target =
      case direction do
        "up" -> max(0, index - 1)
        "down" -> min(length(steps) - 1, index + 1)
        _ -> Repo.rollback(:invalid_order)
      end

    ordered =
      steps
      |> List.replace_at(index, Enum.at(steps, target))
      |> List.replace_at(target, Enum.at(steps, index))

    {:ok, planned} = Planner.plan(ordered, snapshot["capacities"])
    Map.put(snapshot, "steps", planned)
  end

  def accept_experiences(session, controller, ids),
    do: CozyCheckout.Cooking.Experience.accept(session, controller, ids) |> publish()

  def review_experiences(session, controller),
    do: CozyCheckout.Cooking.Experience.review(session, controller) |> publish()

  def promote_experience(session, controller, recipe_id) do
    Repo.transaction(fn ->
      current = Repo.one!(from s in Session, where: s.id == ^session.id, lock: "FOR UPDATE")

      if current.lock_version != session.lock_version or current.controller != controller,
        do: Repo.rollback(:stale)

      if not Enum.any?(current.snapshot["components"], &(&1["id"] == recipe_id)),
        do: Repo.rollback(:invalid_recipe)

      note = current.state["experience"] || ""
      if String.trim(note) == "", do: Repo.rollback(:empty_note)
      recipe = Recipes.get_recipe!(recipe_id)
      old = recipe.cooking_notes["experiences"] || []

      if not Enum.any?(old, &(&1["session_id"] == session.id)) do
        notes =
          Map.put(
            recipe.cooking_notes,
            "experiences",
            old ++ [%{"session_id" => session.id, "text" => note}]
          )

        case Recipes.update_recipe(recipe, %{"cooking_notes" => notes}) do
          {:ok, recipe} -> recipe
          {:error, error} -> Repo.rollback(error)
        end
      else
        recipe
      end
    end)
  end

  defp base_quantity(recipe, id) do
    line = Enum.find(recipe.lines, &(&1.id == id))
    {:ok, q} = Recipes.to_base(line.quantity, line.unit, line.ingredient.base_unit)
    to_string(q)
  end

  defp base_range_max(recipe, id) do
    line = Enum.find(recipe.lines, &(&1.id == id))

    case Consumption.source_range_max(line) do
      nil -> nil
      d -> to_string(d)
    end
  end

  defp materialize_component(component, effective) do
    capacity = component["batch_servings"]

    count =
      if capacity,
        do:
          max(
            1,
            effective
            |> Decimal.div(capacity)
            |> Decimal.round(0, :ceiling)
            |> Decimal.to_integer()
          ),
        else: 1

    if count > 100, do: Repo.rollback(:too_many_batches)
    base = Decimal.new(component["base_servings"])

    lines =
      Enum.map(component["lines"], fn line ->
        Map.put(
          line,
          "quantity",
          to_string(
            Decimal.new(line["base_quantity"])
            |> Decimal.mult(effective)
            |> Decimal.div(base)
          )
        )
      end)

    rows = Map.new(lines, &{&1["id"], &1})

    steps =
      Enum.flat_map(1..count, fn batch ->
        portion =
          if capacity,
            do:
              Decimal.min(
                Decimal.new(capacity),
                Decimal.sub(effective, Decimal.mult(capacity, batch - 1))
              ),
            else: effective

        suffix = ":batch:#{batch}"

        Enum.map(component["template_steps"], fn step ->
          ingredients =
            Enum.map(step["ingredients"], fn row ->
              share = Enum.find(step["uses"], &(&1["line_id"] == row["line_id"]))["share"]

              amount =
                Decimal.new(rows[row["line_id"]]["base_quantity"])
                |> Decimal.mult(portion)
                |> Decimal.div(base)
                |> Decimal.mult(Decimal.new(share))

              maximum =
                if rows[row["line_id"]]["base_range_max"],
                  do:
                    Decimal.new(rows[row["line_id"]]["base_range_max"])
                    |> Decimal.mult(portion)
                    |> Decimal.div(base)
                    |> Decimal.mult(Decimal.new(share))
                    |> to_string()

              row |> Map.put("quantity", to_string(amount)) |> Map.put("quantity_max", maximum)
            end)

          step
          |> Map.put("id", step["id"] <> suffix)
          |> Map.put(
            "title",
            step["title"] <> if(count > 1, do: " · várka #{batch}/#{count}", else: "")
          )
          |> Map.put("batch", batch)
          |> Map.put("batches", count)
          |> Map.put("ingredients", ingredients)
          |> Map.update!("after", fn deps ->
            Enum.map(deps, &Map.update!(&1, "id", fn id -> id <> suffix end))
          end)
        end)
      end)

    Map.merge(component, %{"lines" => lines, "steps" => steps, "batches" => count})
  end

  @doc "Replan quantities from immutable base rows; preserve completed work and running timers."
  def replan(session, controller, adults, children, factor) do
    Repo.transaction(fn ->
      current = Repo.one!(from s in Session, where: s.id == ^session.id, lock: "FOR UPDATE")
      if current.lock_version != session.lock_version, do: Repo.rollback(:stale)
      if current.controller != controller, do: Repo.rollback(:other_device)
      if current.finished_at, do: Repo.rollback(:finished)

      if not (is_integer(adults) and adults >= 0 and is_integer(children) and children >= 0 and
                Decimal.compare(factor, 0) != :lt and Decimal.compare(factor, 1) != :gt),
         do: Repo.rollback(:invalid_portions)

      if map_size(current.state["steps"]) > 0 or map_size(current.state["timers"]) > 0,
        do: Repo.rollback(:work_started)

      effective = Decimal.add(adults, Decimal.mult(children, factor))

      components = Enum.map(current.snapshot["components"], &materialize_component(&1, effective))

      {:ok, steps} =
        Planner.plan(Enum.flat_map(components, & &1["steps"]), current.snapshot["capacities"])

      ids = Enum.map(steps, & &1["id"])

      protected =
        (current.state["steps"]
         |> Enum.filter(fn {_, value} -> value["status"] in ~w(started waiting) end)
         |> Enum.map(&elem(&1, 0))) ++ Map.keys(current.state["timers"])

      if Enum.any?(protected, &(&1 not in ids)), do: Repo.rollback(:running_batch_removed)

      previous = Map.take(current.snapshot, ~w(adults children factor))

      snapshot =
        Map.merge(current.snapshot, %{
          "components" => components,
          "steps" => steps,
          "adults" => adults,
          "children" => children,
          "factor" => to_string(factor)
        })

      history =
        (current.state["replans"] || []) ++
          [
            %{
              "previous" => previous,
              "at" => System.system_time(:second),
              "completed" =>
                Enum.filter(
                  current.snapshot["steps"],
                  &(not is_nil(get_in(current.state, ["steps", &1["id"]])))
                )
            }
          ]

      current
      |> change(snapshot: snapshot, state: Map.put(current.state, "replans", history))
      |> optimistic_lock(:lock_version)
      |> Repo.update!()
    end)
    |> publish()
  end

  defp start_timer(state, step, now) do
    timer = %{
      "name" => step["recipe"] <> " · " <> step["title"],
      "duration" => step["timer"],
      "deadline" => now + step["timer"],
      "remaining" => nil
    }

    Map.update!(state, "timers", &Map.put_new(&1, step["id"], timer))
  end

  defp apply_command(session, command, now) do
    state = session.state

    case command do
      :single_step ->
        Map.put(state, "single_step", not (state["single_step"] || false))

      {:phase, phase} when phase in ~w(prepare cook serve) ->
        Map.put(state, "phase", phase)

      action when action in [:pause, :resume] ->
        # Old clients may still send these commands. Real processes never stop globally.
        Map.delete(state, "paused_at")

      {:experience, id, params} ->
        CozyCheckout.Cooking.Experience.record(session, id, params)

      {:note, note} when is_binary(note) and byte_size(note) <= 4000 ->
        Map.put(state, "experience", note)

      :finish ->
        if Enum.any?(
             session.snapshot["steps"],
             &(get_in(state, ["steps", &1["id"], "status"]) not in ~w(done skipped))
           ),
           do: Repo.rollback(:unfinished)

        state |> Map.put("phase", "serve") |> Map.put("timers", %{})

      {:step, id, action} when action in ~w(started waiting done skipped undo) ->
        step =
          Enum.find(session.snapshot["steps"], &(&1["id"] == id)) || Repo.rollback(:invalid_step)

        if action in ~w(started done skipped) and is_nil(get_in(state, ["steps", id])) and
             not Enum.any?(
               Planner.available(
                 session.snapshot["steps"],
                 state,
                 now,
                 session.snapshot["capacities"]
               ),
               &(&1["id"] == id)
             ),
           do: Repo.rollback(:blocked)

        if action == "undo" and
             Enum.any?(session.snapshot["steps"], fn s ->
               not is_nil(get_in(state, ["steps", s["id"]])) and
                 Enum.any?(s["after"], &(&1["id"] == id))
             end),
           do: Repo.rollback(:dependent_started)

        statuses = state["steps"]
        if action == "started" and statuses[id], do: Repo.rollback(:already_started)

        if action != "undo" and get_in(statuses, [id, "status"]) in ~w(done skipped),
          do: Repo.rollback(:invalid_state)

        if action == "waiting" and get_in(statuses, [id, "status"]) != "started",
          do: Repo.rollback(:invalid_state)

        status =
          case action do
            "undo" ->
              nil

            "started" ->
              if is_integer(step["timer"]) and step["timer"] > 0,
                do: %{"status" => "waiting", "at" => now, "passive_at" => now},
                else: %{"status" => action, "at" => now}

            "waiting" ->
              statuses[id] |> Map.put("status", "waiting") |> Map.put("passive_at", now)

            _ ->
              Map.merge(statuses[id] || %{"at" => now}, %{"status" => action, "ended" => now})
          end

        state =
          if action == "started" and is_integer(step["timer"]) and step["timer"] > 0 do
            start_timer(state, step, now)
          else
            state
          end

        state =
          if action in ~w(undo done skipped),
            do: Map.update!(state, "timers", &Map.delete(&1, id)),
            else: state

        Map.put(
          state,
          "steps",
          if(status, do: Map.put(statuses, id, status), else: Map.delete(statuses, id))
        )

      {:timer, id, action} ->
        step =
          Enum.find(session.snapshot["steps"], &(&1["id"] == id)) || Repo.rollback(:invalid_step)

        state =
          if action == :start and not Map.has_key?(state["timers"], id) do
            case get_in(state, ["steps", id, "status"]) do
              nil -> apply_command(session, {:step, id, "started"}, now)
              status when status in ~w(started waiting) -> state
              _ -> Repo.rollback(:invalid_state)
            end
          else
            state
          end

        timers = state["timers"]

        timer =
          timers[id] ||
            %{
              "name" => step["recipe"] <> " · " <> step["title"],
              "duration" => step["timer"] || 0
            }

        duration = step["timer"]
        if action != :start and not Map.has_key?(timers, id), do: Repo.rollback(:invalid_timer)

        timer =
          case action do
            :start when is_integer(duration) and duration > 0 ->
              if Map.has_key?(timers, id),
                do: timer,
                else: Map.merge(timer, %{"deadline" => now + step["timer"], "remaining" => nil})

            :pause ->
              if timer["deadline"],
                do:
                  Map.merge(timer, %{"remaining" => timer["deadline"] - now, "deadline" => nil}),
                else: timer

            :resume ->
              if timer["deadline"],
                do: timer,
                else:
                  Map.merge(timer, %{
                    "deadline" => now + (timer["remaining"] || 0),
                    "remaining" => nil
                  })

            :reset ->
              nil

            {:adjust, seconds} when seconds in [-60, 60] ->
              if timer["deadline"],
                do:
                  Map.update!(
                    timer,
                    "deadline",
                    &(if(seconds > 0, do: max(&1, now), else: &1) + seconds)
                  ),
                else: Map.update(timer, "remaining", seconds, &((&1 || 0) + seconds))

            _ ->
              Repo.rollback(:invalid_timer)
          end

        Map.put(
          state,
          "timers",
          if(timer, do: Map.put(timers, id, timer), else: Map.delete(timers, id))
        )

      _ ->
        Repo.rollback(:invalid_command)
    end
  end
end
