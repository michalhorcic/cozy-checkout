defmodule CozyCheckout.Cooking.SessionsTest do
  use CozyCheckout.DataCase, async: false
  import CozyCheckout.RecipeFixtures
  alias CozyCheckout.{Recipes, Cooking}
  alias CozyCheckout.Recipes.{Procedure, Consumption}

  defp setup_recipe do
    i = ingredient_fixture()

    r =
      recipe_fixture(i, %{
        lines: [
          %{ingredient_id: i.id, quantity: "1", unit: "kg"},
          %{ingredient_id: i.id, quantity: "2", unit: "kg"}
        ]
      })

    [a, b] = r.lines
    uses = fn id, share -> %{"line_id" => id, "share" => share, "preparation" => "Nadrobno"} end

    first =
      Map.merge(Procedure.step(), %{
        "title" => "Základ",
        "instruction" => "Orestovat",
        "active" => 10,
        "wait" => 100,
        "timer" => 30,
        "uses" => [uses.(a.id, "0.8"), uses.(b.id, "1")]
      })

    second =
      Map.merge(Procedure.step(), %{
        "title" => "Dokončení",
        "instruction" => "Vmíchat",
        "active" => 5,
        "wait" => 0,
        "uses" => [uses.(a.id, "0.2")],
        "after" => [%{"id" => first["id"], "event" => "done", "delay" => 0}]
      })

    doc = Map.put(Procedure.empty(), "steps", [first, second])
    {:ok, method} = Recipes.save_method(r, nil, %{"name" => "Sporák", "document" => doc})
    {Recipes.get_recipe!(r.id), method}
  end

  test "20 adults and 6 children preserve repeated rows and ingredient totals exactly" do
    {r, m} = setup_recipe()
    {:ok, s} = Cooking.start([r.id], %{r.id => m.id}, 20, 6, "0.7", "device")

    amount =
      s.snapshot["steps"]
      |> Enum.flat_map(& &1["ingredients"])
      |> Enum.reduce(Decimal.new(0), &Decimal.add(&2, Decimal.new(&1["quantity"])))

    [total] = Consumption.calculate([r], 20, 6, "0.7").quantities
    assert Decimal.equal?(amount, total.quantity)
    assert length(s.snapshot["components"] |> hd() |> Map.fetch!("lines")) == 2
    assert r.notes == Recipes.get_recipe!(r.id).notes
  end

  test "snapshot survives catalogue changes; versions and takeover reject concurrent writes" do
    {r, m} = setup_recipe()
    {:ok, s} = Cooking.start([r.id], %{r.id => m.id}, 10, 0, "0.7", "first")
    assert {:ok, _} = Recipes.update_recipe(r, %{name: "Nový název #{r.id}"})
    assert Cooking.get!(s.id).snapshot == s.snapshot
    assert {:error, :other_device} = Cooking.command(s, "second", :pause)
    assert {:ok, taken} = Cooking.command(s, "second", :takeover)
    assert {:error, :stale} = Cooking.command(s, "first", :pause)
    assert {:error, :other_device} = Cooking.command(taken, "first", :pause)
    assert {:ok, _} = Cooking.command(taken, "second", :pause)
  end

  test "timers start with the process and keep real deadlines across legacy pause commands" do
    {r, m} = setup_recipe()
    {:ok, s} = Cooking.start([r.id], %{r.id => m.id}, 10, 0, "0.7", "device")
    [a, b] = s.snapshot["steps"]
    assert s.state["timers"] == %{}
    assert {:error, :blocked} = Cooking.command(s, "device", {:step, b["id"], "started"}, 100)
    {:ok, s} = Cooking.command(s, "device", {:step, a["id"], "started"}, 100)
    {:ok, s} = Cooking.command(s, "device", {:timer, a["id"], :start}, 100)
    assert get_in(s.state, ["timers", a["id"], "deadline"]) == 130
    {:ok, s} = Cooking.command(s, "device", :pause, 125)
    {:ok, s} = Cooking.command(s, "device", :resume, 225)
    assert get_in(s.state, ["timers", a["id"], "deadline"]) == 130
    assert get_in(s.state, ["steps", a["id"], "status"]) == "waiting"
    {:ok, s} = Cooking.command(s, "device", {:step, a["id"], "done"}, 226)
    assert s.state["timers"] == %{}
    assert {:error, :unfinished} = Cooking.command(s, "device", :finish, 231)
    {:ok, s} = Cooking.command(s, "device", {:step, b["id"], "done"}, 232)

    assert {:error, :dependent_started} =
             Cooking.command(s, "device", {:step, a["id"], "undo"}, 233)

    assert {:ok, finished} = Cooking.command(s, "device", :finish, 234)
    assert finished.finished_at
  end

  test "finished sessions allow notes and takeover while rejecting further cooking commands" do
    {recipe, method} = setup_recipe()
    {:ok, session} = Cooking.start([recipe.id], %{recipe.id => method.id}, 10, 0, "0.7", "first")
    assert is_nil(session.finished_at)
    {:ok, session} = Cooking.command(session, "first", {:phase, "cook"}, 100)

    session =
      Enum.reduce(session.snapshot["steps"], session, fn step, current ->
        {:ok, updated} = Cooking.command(current, "first", {:step, step["id"], "done"}, 110)
        updated
      end)

    {:ok, finished} = Cooking.command(session, "first", :finish, 120)
    assert finished.finished_at == DateTime.from_unix!(120)
    assert {:error, :finished} = Cooking.command(finished, "first", {:phase, "cook"}, 130)
    assert Cooking.get!(finished.id).lock_version == finished.lock_version

    {:ok, noted} = Cooking.command(finished, "first", {:note, "Potřebovalo delší pečení."}, 140)
    assert noted.state["experience"] == "Potřebovalo delší pečení."
    {:ok, taken} = Cooking.command(noted, "second", :takeover, 150)
    assert taken.finished_at == finished.finished_at
    assert taken.controller == "second"

    assert {:error, :other_device} =
             Cooking.command(taken, "first", {:note, "Stará obrazovka"}, 160)

    assert {:error, :finished} = Cooking.command(taken, "second", :pause, 170)

    assert {:ok, _} =
             Cooking.command(taken, "second", {:note, "Ověřeno na druhém zařízení."}, 180)
  end

  test "replan is allowed before work and cannot overwrite quantities after work starts" do
    {r, m} = setup_recipe()
    {:ok, s} = Cooking.start([r.id], %{r.id => m.id}, 10, 0, "0.7", "device")
    {:ok, _} = Recipes.update_recipe(r, %{base_servings: "1000"})
    assert {:ok, replanned} = Cooking.replan(s, "device", 20, 6, Decimal.new("0.7"))
    [a | _] = replanned.snapshot["steps"]
    {:ok, started} = Cooking.command(replanned, "device", {:step, a["id"], "started"}, 100)
    assert {:error, :work_started} = Cooking.replan(started, "device", 30, 0, Decimal.new("0.7"))
    assert Cooking.get!(s.id).snapshot == replanned.snapshot
  end

  test "method alternatives never add two procedures to a session" do
    {r, m} = setup_recipe()

    {:ok, other} =
      Recipes.save_method(r, nil, %{"name" => "Konvektomat", "document" => m.document})

    {:ok, s} = Cooking.start([r.id], %{r.id => other.id}, 10, 0, "0.7", "device")
    assert length(s.snapshot["steps"]) == 2
    assert hd(s.snapshot["components"])["method"] == "Konvektomat"
  end

  test "removing a referenced recipe line is rejected and stale methods cannot overwrite edits" do
    {r, m} = setup_recipe()
    [first | _] = r.lines

    attrs = %{
      lines: [
        %{
          id: first.id,
          ingredient_id: first.ingredient_id,
          quantity: first.quantity,
          unit: first.unit
        }
      ]
    }

    assert {:error, %Ecto.Changeset{}} = Recipes.update_recipe(r, attrs)

    assert {:ok, _} =
             Recipes.save_method(r, m, %{"name" => "Nový postup", "document" => m.document})

    assert {:error, :stale} =
             Recipes.save_method(r, m, %{"name" => "Starý postup", "document" => m.document})
  end

  test "variants copy once with new line references" do
    {r, m} = setup_recipe()
    assert {:ok, variant} = Recipes.create_variant(r, "Varianta #{r.id}")
    variant = Recipes.procedures(variant)
    assert variant.variant_of_id == r.id
    assert hd(variant.methods).document != m.document

    assert {:ok, _} =
             Procedure.validate(hd(variant.methods).document, Enum.map(variant.lines, & &1.id))

    assert {:ok, _} = Recipes.update_recipe(r, %{name: "Původní #{r.id}"})
    assert Recipes.get_recipe!(variant.id).name == variant.name
  end

  test "batch capacity splits large quantities without adding consumption or changing cooking times" do
    {r, m} = setup_recipe()
    document = Map.put(m.document, "batch_servings", 8)
    {:ok, m} = Recipes.save_method(r, m, %{"name" => "GN", "document" => document})
    {:ok, session} = Cooking.start([r.id], %{r.id => m.id}, 20, 6, "0.7", "device")
    assert hd(session.snapshot["components"])["batches"] == 4
    assert length(session.snapshot["steps"]) == 8

    total =
      session.snapshot["steps"]
      |> Enum.flat_map(& &1["ingredients"])
      |> Enum.reduce(Decimal.new(0), &Decimal.add(&2, Decimal.new(&1["quantity"])))

    [expected] = Consumption.calculate([r], 20, 6, "0.7").quantities
    assert Decimal.equal?(total, expected.quantity)
    assert Enum.count(session.snapshot["steps"], &(&1["wait"] == 100)) == 4
  end

  test "source liquid ranges scale visibly while shopping consumption keeps its norm" do
    ingredient = ingredient_fixture(%{base_unit: "l"})

    recipe =
      recipe_fixture(ingredient, %{
        base_servings: "4",
        lines: [
          %{ingredient_id: ingredient.id, quantity: "600", unit: "ml", notes: "600–750 ml vývaru"}
        ]
      })

    [line] = recipe.lines

    step =
      Map.merge(Procedure.step(), %{
        "title" => "Vývar",
        "instruction" => "Přidat podle hustoty",
        "uses" => [%{"line_id" => line.id, "share" => "1", "preparation" => ""}]
      })

    {:ok, method} =
      Recipes.save_method(recipe, nil, %{
        "name" => "Sporák",
        "document" => Map.put(Procedure.empty(), "steps", [step])
      })

    {:ok, session} = Cooking.start([recipe.id], %{recipe.id => method.id}, 20, 6, "0.7", "device")
    [row] = hd(session.snapshot["steps"])["ingredients"]
    assert Decimal.equal?(Decimal.new(row["quantity"]), "3.63")
    assert Decimal.equal?(Decimal.new(row["quantity_max"]), "4.5375")
    [norm] = Consumption.calculate([recipe], 20, 6, "0.7").quantities
    assert Decimal.equal?(norm.quantity, "3.63")
  end

  test "several timers remain independent and reset is explicit" do
    {r, m} = setup_recipe()

    doc =
      m.document
      |> update_in(["steps", Access.at(0)], &Map.put(&1, "active", 0))
      |> update_in(["steps", Access.at(1)], &Map.merge(&1, %{"timer" => 45, "after" => []}))

    {:ok, m} = Recipes.save_method(r, m, %{"name" => m.name, "document" => doc})
    {:ok, session} = Cooking.start([r.id], %{r.id => m.id}, 10, 0, "0.7", "device")
    [a, b] = session.snapshot["steps"]
    {:ok, session} = Cooking.command(session, "device", {:timer, a["id"], :start}, 100)
    {:ok, session} = Cooking.command(session, "device", {:timer, b["id"], :start}, 110)
    assert map_size(session.state["timers"]) == 2
    {:ok, session} = Cooking.command(session, "device", {:timer, a["id"], {:adjust, 60}}, 120)
    assert get_in(session.state, ["timers", a["id"], "deadline"]) == 190
    assert get_in(session.state, ["timers", b["id"], "deadline"]) == 155
    {:ok, session} = Cooking.command(session, "device", {:timer, a["id"], :reset}, 121)
    assert map_size(session.state["timers"]) == 1
    assert Cooking.get!(session.id).state == session.state
  end

  test "blocked timer start is rejected and atomic start holds equipment without resetting on retry" do
    {r, m} = setup_recipe()
    doc = update_in(m.document, ["steps", Access.at(0)], &Map.put(&1, "equipment", ["Trouba"]))
    {:ok, m} = Recipes.save_method(r, m, %{"name" => m.name, "document" => doc})
    {:ok, session} = Cooking.start([r.id], %{r.id => m.id}, 10, 0, "0.7", "device")
    [a, b] = session.snapshot["steps"]
    assert {:error, :blocked} = Cooking.command(session, "device", {:timer, b["id"], :start}, 100)
    assert Cooking.get!(session.id).state["timers"] == %{}
    {:ok, started} = Cooking.command(session, "device", {:timer, a["id"], :start}, 100)
    assert get_in(started.state, ["steps", a["id"], "status"]) == "waiting"
    assert get_in(started.state, ["timers", a["id"], "deadline"]) == 130
    assert {:error, :stale} = Cooking.command(session, "device", {:step, a["id"], "started"}, 101)
    {:ok, retried} = Cooking.command(started, "device", {:timer, a["id"], :start}, 120)
    assert retried.state == started.state
    assert Cooking.get!(session.id).state["steps"][a["id"]]["status"] == "waiting"
    assert {:error, :blocked} = Cooking.command(retried, "device", {:step, b["id"], "done"}, 500)
  end

  test "step improvements require selection, preserve snapshot and appear next time only after acceptance" do
    {r, m} = setup_recipe()
    {:ok, session} = Cooking.start([r.id], %{r.id => m.id}, 10, 0, "0.7", "device")
    [a | _] = session.snapshot["steps"]

    {:ok, session} =
      Cooking.command(
        session,
        "device",
        {:experience, a["id"],
         %{"text" => "Ještě osm minut", "field" => "wait", "value" => "1.8"}}
      )

    [note] = session.state["step_notes"]
    assert note["old"] == 100
    assert note["new"] == 108
    assert hd(Recipes.procedures(Recipes.get_recipe!(r.id)).methods).document == m.document
    assert {:error, :other_device} = Cooking.Experience.accept(session, "other", [note["id"]])
    {:ok, saved} = Cooking.Experience.accept(session, "device", [note["id"]])
    assert saved.snapshot == session.snapshot
    {:ok, saved} = Cooking.Experience.accept(saved, "device", [note["id"]])
    recipe = Recipes.get_recipe!(r.id) |> Recipes.procedures()
    assert length(recipe.cooking_notes["improvements"]) == 1
    assert hd(recipe.methods).status == "reviewed"
    {:ok, next} = Cooking.start([r.id], %{r.id => m.id}, 10, 0, "0.7", "device")
    assert hd(next.snapshot["steps"])["wait"] == 108
    assert hd(saved.snapshot["steps"])["wait"] == 100
  end

  test "catalogue conflict rejects selected improvements without losing notes" do
    {r, m} = setup_recipe()
    {:ok, session} = Cooking.start([r.id], %{r.id => m.id}, 10, 0, "0.7", "device")
    [a | _] = session.snapshot["steps"]

    {:ok, session} =
      Cooking.command(
        session,
        "device",
        {:experience, a["id"],
         %{"text" => "Míchat", "field" => "instruction", "value" => "Míchat dvakrát"}}
      )

    [note] = session.state["step_notes"]
    {:ok, _} = Recipes.update_recipe(Recipes.get_recipe!(r.id), %{name: "Změněný #{r.id}"})
    assert {:error, :recipe_changed} = Cooking.Experience.accept(session, "device", [note["id"]])
    assert Cooking.get!(session.id).state["step_notes"] == [note]
    assert hd(Recipes.procedures(Recipes.get_recipe!(r.id)).methods).document == m.document
  end

  test "a catalogue conflict can be compared again before an explicit selected save" do
    {r, m} = setup_recipe()
    {:ok, session} = Cooking.start([r.id], %{r.id => m.id}, 10, 0, "0.7", "device")
    [a | _] = session.snapshot["steps"]

    {:ok, session} =
      Cooking.command(
        session,
        "device",
        {:experience, a["id"], %{"text" => "Ověřeno", "field" => "wait", "value" => "3"}}
      )

    [note] = session.state["step_notes"]
    document = update_in(m.document, ["steps", Access.at(0)], &Map.put(&1, "wait", 120))
    {:ok, _} = Recipes.save_method(r, m, %{"name" => m.name, "document" => document})
    assert {:error, :recipe_changed} = Cooking.accept_experiences(session, "device", [note["id"]])
    {:ok, compared} = Cooking.review_experiences(session, "device")
    [comparison] = compared.state["step_notes"]
    assert comparison["recorded_old"] == 100
    assert comparison["old"] == 120
    assert comparison["new"] == 180

    assert hd(hd(Recipes.procedures(Recipes.get_recipe!(r.id)).methods).document["steps"])["wait"] ==
             120

    {:ok, _} = Cooking.accept_experiences(compared, "device", [note["id"]])

    assert hd(hd(Recipes.procedures(Recipes.get_recipe!(r.id)).methods).document["steps"])["wait"] ==
             180
  end

  test "a norm improvement changes the selected stable row only and preserves old cooking amounts" do
    {r, m} = setup_recipe()
    {:ok, session} = Cooking.start([r.id], %{r.id => m.id}, 20, 6, "0.7", "device")
    [a | _] = session.snapshot["steps"]
    [first, second] = r.lines

    {:ok, session} =
      Cooking.command(
        session,
        "device",
        {:experience, a["id"],
         %{
           "text" => "Méně v základní dávce",
           "field" => "quantity",
           "line_id" => first.id,
           "value" => "0.9"
         }}
      )

    [note] = session.state["step_notes"]
    {:ok, saved} = Cooking.accept_experiences(session, "device", [note["id"]])
    assert saved.snapshot == session.snapshot
    recipe = Recipes.get_recipe!(r.id)
    assert Enum.map(recipe.lines, & &1.id) == [first.id, second.id]
    assert Decimal.equal?(hd(recipe.lines).quantity, "0.9")
    assert Decimal.equal?(List.last(recipe.lines).quantity, second.quantity)

    assert Enum.all?(
             Recipes.procedures(recipe).methods,
             &(&1.status != "tried" and &1.document["verified_for"] == "")
           )

    {:ok, next} = Cooking.start([r.id], %{r.id => m.id}, 20, 6, "0.7", "device")
    assert hd(next.snapshot["steps"])["ingredients"] != hd(saved.snapshot["steps"])["ingredients"]
  end

  test "unallocated ingredient rows require explanation before starting" do
    {r, m} = setup_recipe()
    document = update_in(m.document, ["steps", Access.at(1)], &Map.put(&1, "uses", []))
    {:ok, m} = Recipes.save_method(r, m, %{"name" => m.name, "document" => document})

    assert {:error, {:incomplete_procedure, _, [_ | _]}} =
             Cooking.start([r.id], %{r.id => m.id}, 10, 0, "0.7", "device")
  end

  test "menu start is idempotent and retains its explicit source for continuation" do
    {r, m} = setup_recipe()

    booking =
      CozyCheckout.MenuFixtures.menu_booking_fixture(%{
        check_in_date: ~D[2027-01-09],
        check_out_date: ~D[2027-01-09],
        first_meal: "lunch",
        last_meal: "lunch"
      })

    {:ok, variant} =
      CozyCheckout.Meals.MenuRecipes.save_variant(%CozyCheckout.Meals.MenuVariant{items: []}, %{
        "name" => "Vaření #{r.id}",
        "days" => 1,
        "meal_plan" => "full_board",
        "first_meal" => "lunch",
        "last_meal" => "lunch",
        "items" => [
          %{
            "day_number" => 1,
            "meal_type" => "lunch",
            "recipe_id" => r.id,
            "supplement_recipe_ids" => [],
            "reviewed" => true
          }
        ]
      })

    {:ok, menu} = CozyCheckout.Meals.MenuPlanning.assign_variant(booking.id, variant.id)
    item = hd(menu.items)
    {:ok, result} = Consumption.for_booking_item(item.id)
    counts = {result.adults, result.children, result.factor}
    version = CozyCheckout.Recipes.Links.version(result.item)

    {:ok, first} =
      Cooking.start_for_menu(
        item.id,
        version,
        counts,
        %{r.id => m.id},
        result.adults,
        result.children,
        result.factor,
        "device",
        %{}
      )

    {:ok, second} =
      Cooking.start_for_menu(
        item.id,
        version,
        counts,
        %{r.id => m.id},
        result.adults,
        result.children,
        result.factor,
        "other",
        %{}
      )

    assert first.id == second.id
    assert second.snapshot["menu_item_id"] == item.id
    assert second.controller == "device"
  end

  test "method creation, edits and archival advance the shared recipe revision" do
    {recipe, method} = setup_recipe()
    attrs = %{"name" => "Další metoda", "document" => method.document}
    {:ok, added} = Recipes.save_method(recipe, nil, attrs)
    after_create = Recipes.get_recipe!(recipe.id)
    assert after_create.lock_version == recipe.lock_version + 1
    assert {:error, :stale} = Recipes.update_recipe(recipe, %{name: "Zastaralý editor"})

    {:ok, edited} =
      Recipes.save_method(after_create, added, Map.put(attrs, "name", "Upravená metoda"))

    after_edit = Recipes.get_recipe!(recipe.id)
    assert after_edit.lock_version == after_create.lock_version + 1
    assert {:error, :stale} = Recipes.archive_method(after_create, edited)

    {:ok, _} = Recipes.archive_method(after_edit, edited)
    after_archive = Recipes.get_recipe!(recipe.id)
    assert after_archive.lock_version == after_edit.lock_version + 1

    assert {:error, :stale} =
             Recipes.update_recipe(after_edit, %{name: "Starší editor po archivaci"})
  end

  test "explicit default method is used next time and rejects stale catalogue changes" do
    {r, m} = setup_recipe()

    {:ok, other} =
      Recipes.save_method(r, nil, %{"name" => "Jiná metoda", "document" => m.document})

    recipe = Recipes.get_recipe!(r.id)
    assert {:ok, saved} = Recipes.make_default_method(recipe, other)
    assert saved.lock_version == recipe.lock_version + 1
    assert {:error, :stale} = Recipes.make_default_method(recipe, m)
    {:ok, session} = Cooking.start([r.id], %{}, 10, 0, "0.7", "device")
    assert hd(session.snapshot["components"])["method_id"] == other.id
  end

  test "target time keeps the local value and stores the browser offset as UTC" do
    {r, m} = setup_recipe()

    {:ok, session} =
      Cooking.start([r.id], %{r.id => m.id}, 10, 0, "0.7", "device", %{
        "target" => "2026-12-14T18:30",
        "target_offset" => "-60"
      })

    assert session.snapshot["target"] == "2026-12-14T18:30"
    assert session.snapshot["target_utc"] == "2026-12-14T17:30:00Z"

    assert {:error, :invalid_target} =
             Cooking.start([r.id], %{r.id => m.id}, 10, 0, "0.7", "device", %{
               "target" => "invalid"
             })
  end
end
