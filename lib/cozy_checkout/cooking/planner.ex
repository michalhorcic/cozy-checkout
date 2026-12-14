defmodule CozyCheckout.Cooking.Planner do
  @moduledoc "Deterministic resource-constrained plan. Durations are seconds; nil means unknown."

  def plan(steps, capacities \\ %{}, cooks \\ 1) do
    schedule(steps, [], capacities, cooks)
  end

  defp schedule([], planned, _, _), do: {:ok, planned}

  defp schedule(pending, planned, capacities, cooks) do
    known = Map.new(planned, &{&1["id"], &1})

    ready =
      Enum.filter(pending, fn s -> Enum.all?(s["after"], &Map.has_key?(known, &1["id"])) end)

    case ready do
      [] ->
        {:error, :cycle}

      [step | _] ->
        earliest =
          Enum.reduce(step["after"], step["not_before"] || 0, fn d, acc ->
            prev = known[d["id"]]

            max(
              acc,
              if(d["event"] == "started", do: prev["start"], else: prev["finish"]) + d["delay"]
            )
          end)

        active = step["active"] || 0
        wait = step["wait"] || 0
        start = find_slot(earliest, active, wait, step["equipment"], planned, capacities, cooks)

        entry =
          Map.merge(step, %{
            "start" => start,
            "finish" => start + active + wait,
            "unknown_time" => is_nil(step["active"]) or is_nil(step["wait"]),
            "unknown_capacity" =>
              Enum.any?(step["equipment"], &(not Map.has_key?(capacities, &1)))
          })

        schedule(
          Enum.reject(pending, &(&1["id"] == step["id"])),
          planned ++ [entry],
          capacities,
          cooks
        )
    end
  end

  defp find_slot(t, active, wait, equipment, planned, capacities, cooks) do
    work_conflicts =
      Enum.filter(
        planned,
        &overlap?(t, t + active, &1["start"], &1["start"] + (&1["active"] || 0))
      )

    equipment_conflicts =
      Enum.flat_map(equipment, fn name ->
        conflicts =
          Enum.filter(
            planned,
            &(name in &1["equipment"] and
                overlap?(t, t + active + wait, &1["start"], &1["finish"]))
          )

        if length(conflicts) >= Map.get(capacities, name, 1), do: conflicts, else: []
      end)

    blockers =
      if(length(work_conflicts) >= cooks, do: work_conflicts, else: []) ++ equipment_conflicts

    case blockers do
      [] ->
        t

      _ ->
        find_slot(
          Enum.map(blockers, fn s ->
            if s in equipment_conflicts, do: s["finish"], else: s["start"] + (s["active"] || 0)
          end)
          |> Enum.filter(&(&1 > t))
          |> Enum.min(),
          active,
          wait,
          equipment,
          planned,
          capacities,
          cooks
        )
    end
  end

  defp overlap?(a, b, c, d), do: a < d and c < b

  def during_wait(steps, state, now, capacities \\ %{}) do
    states = state["steps"] || %{}

    deadlines =
      (state["timers"] || %{})
      |> Map.values()
      |> Enum.map(& &1["deadline"])
      |> Enum.filter(&(is_integer(&1) and &1 > now))

    waits =
      Enum.flat_map(steps, fn step ->
        if get_in(states, [step["id"], "status"]) in ~w(started waiting) and
             is_integer(step["wait"]) do
          passive_at = get_in(states, [step["id"], "passive_at"])

          finish =
            (passive_at || get_in(states, [step["id"], "at"]) + (step["active"] || 0)) +
              step["wait"]

          if finish > now, do: [finish], else: []
        else
          []
        end
      end)

    overdue? =
      Enum.any?(state["timers"] || %{}, fn {_, timer} ->
        is_integer(timer["deadline"]) and timer["deadline"] <= now
      end)

    windows = if overdue?, do: [], else: deadlines ++ waits

    case windows do
      [] ->
        []

      windows ->
        window = Enum.min(windows) - now

        available(steps, state, now, capacities)
        |> Enum.filter(&(is_integer(&1["active"]) and &1["active"] <= window))
    end
  end

  def remaining(steps, state, now, capacities \\ %{}) do
    states = state["steps"] || %{}

    unfinished =
      steps
      |> Enum.reject(&(get_in(states, [&1["id"], "status"]) in ~w(done skipped)))
      |> Enum.map(fn step ->
        status = states[step["id"]] || %{}

        if status["status"] in ~w(started waiting) do
          elapsed = max(0, now - status["at"])
          active = if is_nil(step["active"]), do: nil, else: max(0, step["active"] - elapsed)
          active = if status["status"] == "waiting", do: 0, else: active

          wait =
            if is_nil(step["wait"]),
              do: nil,
              else:
                if(status["passive_at"],
                  do: max(0, status["passive_at"] + step["wait"] - now),
                  else: max(0, (step["active"] || 0) + step["wait"] - elapsed - (active || 0))
                )

          Map.merge(step, %{
            "active" => active,
            "wait" => wait,
            "after" => [],
            "in_progress" => true
          })
        else
          {deps, not_before} =
            Enum.reduce(step["after"], {[], 0}, fn d, {deps, delay} ->
              prev = states[d["id"]] || %{}

              cond do
                prev["status"] in ~w(done skipped) ->
                  at = if d["event"] == "done", do: prev["ended"], else: prev["at"]
                  {deps, max(delay, max(0, at + d["delay"] - now))}

                prev["status"] in ~w(started waiting) and d["event"] == "started" ->
                  {deps, max(delay, max(0, prev["at"] + d["delay"] - now))}

                true ->
                  {[d | deps], delay}
              end
            end)

          Map.merge(step, %{"after" => deps, "not_before" => not_before, "in_progress" => false})
        end
      end)
      |> Enum.sort_by(&if &1["in_progress"], do: 0, else: 1)

    plan(unfinished, capacities || %{})
  end

  @doc "Shared eligibility for recommendations, cards and server commands."
  def availability(steps, state, now, capacities \\ %{}) do
    capacities = capacities || %{}
    states = state["steps"] || %{}
    running = Enum.filter(steps, &(get_in(states, [&1["id"], "status"]) in ~w(started waiting)))

    active =
      Enum.find(running, fn step ->
        get_in(states, [step["id"], "status"]) == "started" and
          step["active"] != 0
      end)

    Map.new(steps, fn step ->
      dependency =
        Enum.find(step["after"], fn dep ->
          previous = states[dep["id"]] || %{}
          at = if dep["event"] == "done", do: previous["ended"], else: previous["at"]

          eligible =
            if dep["event"] == "done",
              do: previous["status"] in ~w(done skipped),
              else: not is_nil(previous["at"])

          not (eligible and is_integer(at) and at + dep["delay"] <= now)
        end)

      equipment =
        Enum.find(step["equipment"], fn name ->
          Enum.count(running, &(name in &1["equipment"])) >= Map.get(capacities, name, 1)
        end)

      reason =
        cond do
          not is_nil(states[step["id"]]) -> :in_progress_or_finished
          dependency -> {:dependency, dependency["id"], dependency["delay"]}
          active -> {:cook, active["id"]}
          equipment -> {:equipment, equipment}
          true -> :ready
        end

      {step["id"], reason}
    end)
  end

  def available(steps, state, now, capacities \\ %{}) do
    eligibility = availability(steps, state, now, capacities)
    Enum.filter(steps, &(eligibility[&1["id"]] == :ready))
  end

  def current(steps, state, now, capacities \\ %{}) do
    Enum.find(steps, fn step ->
      status = get_in(state, ["steps", step["id"]]) || %{}

      status["status"] == "started" and
        step["active"] != 0
    end) || List.first(available(steps, state, now, capacities)) ||
      Enum.find(steps, &(get_in(state, ["steps", &1["id"], "status"]) in ~w(started waiting)))
  end
end
