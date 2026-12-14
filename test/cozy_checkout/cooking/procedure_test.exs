defmodule CozyCheckout.Cooking.ProcedureTest do
  use ExUnit.Case, async: true
  alias CozyCheckout.Recipes.Procedure
  alias CozyCheckout.Cooking.Planner

  defp step(id, attrs),
    do:
      Map.merge(
        Procedure.step(),
        Map.merge(
          %{"id" => id, "title" => id, "instruction" => "Pokyn", "active" => 60, "wait" => 0},
          attrs
        )
      )

  defp doc(steps), do: Map.put(Procedure.empty(), "steps", steps)
  defp dep(id, event \\ "done", delay \\ 0), do: %{"id" => id, "event" => event, "delay" => delay}
  defp use_line(share), do: %{"line_id" => "line", "share" => share, "preparation" => ""}

  test "validates split quantities and refuses excess, invalid IDs, cycles and HTML" do
    valid =
      doc([
        step("a", %{"uses" => [use_line("0.8")]}),
        step("b", %{"uses" => [use_line("0.2")], "after" => [dep("a")]})
      ])

    assert {:ok, ^valid} = Procedure.validate(valid, ["line"])
    assert {:error, _} = Procedure.validate(valid, [])

    assert {:error, _} =
             Procedure.validate(doc([step("a", %{"uses" => [use_line("1.1")]})]), ["line"])

    assert {:error, _} =
             Procedure.validate(doc([step("a", %{"uses" => [use_line("NaN")]})]), ["line"])

    assert {:error, _} =
             Procedure.validate(
               doc([step("a", %{"after" => [dep("b")]}), step("b", %{"after" => [dep("a")]})]),
               []
             )

    assert {:error, _} = Procedure.validate(doc([step("a", %{"instruction" => "<script>"})]), [])
    assert {:error, _} = Procedure.validate(doc([step("a", %{"active" => -1})]), [])
    assert {:error, _} = Procedure.validate(Map.put(valid, "ingredient_changes", []), ["line"])
  end

  test "optional structured parameters preserve old documents and reject unknown keys" do
    legacy = doc([step("a", %{})])
    assert {:ok, ^legacy} = Procedure.validate(legacy, [])

    document =
      update_in(
        legacy,
        ["steps", Access.at(0)],
        &Map.put(&1, "parameters", %{
          "temperature" => "160",
          "core_temperature" => "75",
          "mode" => "Horký vzduch",
          "humidity" => "20",
          "tip" => "Přilévat na dvakrát"
        })
      )

    assert {:ok, ^document} = Procedure.validate(document, [])

    invalid =
      update_in(document, ["steps", Access.at(0), "parameters"], &Map.put(&1, "invented", "1"))

    assert {:error, _} = Procedure.validate(invalid, [])
  end

  test "unknown times stay unknown and do not invent precision" do
    assert {:ok, [s]} = Planner.plan([step("a", %{"active" => nil, "wait" => nil})])
    assert s["unknown_time"]
  end

  test "one cook can work during waiting but cannot use occupied equipment" do
    simmer = step("simmer", %{"active" => 60, "wait" => 600, "equipment" => ["Sporák"]})
    chop = step("chop", %{"active" => 120})
    pan = step("pan", %{"equipment" => ["Sporák"]})
    assert {:ok, [a, b, c]} = Planner.plan([simmer, chop, pan], %{"Sporák" => 1})
    assert a["finish"] == 660
    assert b["start"] == 60
    assert c["start"] == 660
    state = %{"steps" => %{"simmer" => %{"status" => "started", "at" => 100}}}
    assert Planner.available([simmer, chop, pan], state, 120) == []
    assert Planner.available([simmer, chop, pan], state, 161) == []

    state =
      put_in(state, ["steps", "simmer"], %{
        "status" => "waiting",
        "at" => 100,
        "passive_at" => 160
      })

    assert Enum.map(Planner.available([simmer, chop, pan], state, 161), & &1["id"]) == ["chop"]

    assert Enum.map(
             Planner.available([simmer, chop, pan], state, 161, %{"Sporák" => 2}),
             & &1["id"]
           ) == ["chop", "pan"]
  end

  test "started dependencies use actual starts and elapsed delays" do
    steps = [
      step("a", %{"active" => 0, "wait" => 600}),
      step("b", %{"after" => [dep("a", "started", 120)]})
    ]

    assert {:ok, [_, b]} = Planner.plan(steps)
    assert b["start"] == 120
    state = %{"steps" => %{"a" => %{"status" => "started", "at" => 100}}}
    assert Planner.available(steps, state, 219) == []
    assert Enum.map(Planner.available(steps, state, 220), & &1["id"]) == ["b"]
  end

  test "current card skips blocked earlier steps and equipment remains held after control expires" do
    simmer = step("simmer", %{"active" => 0, "wait" => 600, "equipment" => ["Sporák"]})
    pan = step("pan", %{"equipment" => ["Sporák"]})
    blocked = step("blocked", %{"after" => [dep("simmer")]})
    chop = step("chop", %{})
    steps = [blocked, simmer, pan, chop]

    state = %{
      "steps" => %{"simmer" => %{"status" => "started", "at" => 100}},
      "timers" => %{"simmer" => %{"deadline" => 110}}
    }

    assert Planner.current(steps, state, 120)["id"] == "chop"
    availability = Planner.availability(steps, state, 120)
    assert availability["blocked"] == {:dependency, "simmer", 0}
    assert availability["pan"] == {:equipment, "Sporák"}
    assert availability["chop"] == :ready
  end

  test "missing equipment capacity is explicit and conservative" do
    steps = [
      step("a", %{"equipment" => ["Trouba"], "wait" => 120}),
      step("b", %{"equipment" => ["Trouba"]})
    ]

    assert {:ok, [a, b]} = Planner.plan(steps)
    assert a["unknown_capacity"] and b["unknown_capacity"]
    assert b["start"] == a["finish"]
  end

  test "waiting suggestions fit before the next control and remaining work accounts for completed steps" do
    simmer = step("simmer", %{"active" => 10, "wait" => 600})
    short = step("short", %{"active" => 30})
    long = step("long", %{"active" => 300})

    state = %{
      "steps" => %{"simmer" => %{"status" => "waiting", "at" => 100, "passive_at" => 110}},
      "timers" => %{"simmer" => %{"deadline" => 180}}
    }

    assert Enum.map(Planner.during_wait([simmer, short, long], state, 120), & &1["id"]) == [
             "short"
           ]

    assert Planner.during_wait([simmer, short, long], state, 181) == []

    state = put_in(state, ["steps", "short"], %{"status" => "done", "at" => 110, "ended" => 140})
    assert {:ok, plan} = Planner.remaining([simmer, short, long], state, 150)
    refute Enum.any?(plan, &(&1["id"] == "short"))
    assert hd(plan)["finish"] == 560
  end
end
