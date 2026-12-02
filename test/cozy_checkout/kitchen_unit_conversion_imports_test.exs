defmodule CozyCheckout.KitchenUnitConversionImportsTest do
  use CozyCheckout.DataCase, async: false
  import CozyCheckout.RecipeFixtures
  import CozyCheckout.PriceImportFixtures

  alias CozyCheckout.KitchenCosts.{
    PriceImports,
    PriceObservation,
    UnitConversionRule,
    UnitConversion,
    Prices
  }

  alias CozyCheckout.QueryRecorder

  defp cross_line(ingredient, attrs \\ %{}) do
    price_line(
      ingredient,
      Map.merge(
        %{
          "unit" => "ks",
          "quantity" => "4",
          "package_count" => nil,
          "package_quantity" => nil,
          "package_unit" => nil,
          "line_total" => "32",
          "selected" => false,
          "conversion" => %{
            "kind" => "piece_weight",
            "factor" => "0.15",
            "measurement" => "estimate",
            "explanation" => "Pracovní odhad hmotnosti cibule"
          }
        },
        attrs
      )
    )
  end

  # The recipe-catalog migration already seeds Vejce in pieces. Reuse it,
  # changing the unit only inside this test's rolled-back sandbox transaction.
  defp egg_ingredient_fixture do
    ingredient =
      Repo.get_by(CozyCheckout.Recipes.Ingredient, name: "Vejce") ||
        ingredient_fixture(%{name: "Vejce", base_unit: "kg"})

    ingredient |> change(base_unit: "kg") |> Repo.update!()
  end

  defp save(lines, header \\ %{}) do
    doc = price_import_fixture()
    {:ok, doc} = PriceImports.save(doc.id, doc.revision, price_draft(lines, header))
    doc
  end

  defp approve(doc, index \\ 0) do
    {:ok, doc} =
      PriceImports.approve_conversion(
        doc.id,
        doc.revision,
        Enum.at(doc.draft["lines"], index)["id"]
      )

    doc
  end

  defp selected(doc) do
    Map.update!(doc.draft, "lines", &Enum.map(&1, fn l -> Map.put(l, "selected", true) end))
  end

  test "missing AI conversion gets an unapproved fallback which can be confirmed and remembered" do
    ingredient = egg_ingredient_fixture()
    doc = save([cross_line(ingredient, %{"conversion" => nil, "remember_conversion" => true})])
    line = hd(doc.draft["lines"])
    assert line["conversion"]["origin"] == "typical_estimate"
    refute line["approval"]
    assert {:error, {:line, 1, _}} = PriceImports.confirm(doc.id, doc.revision, selected(doc))

    approved = approve(doc)
    assert {:ok, _} = PriceImports.confirm(doc.id, approved.revision, selected(approved))
    next = save([cross_line(ingredient, %{"conversion" => nil})])
    next_line = hd(next.draft["lines"])
    assert next_line["conversion"]["origin"] == "remembered"
    refute next_line["approval"]
    assert next_line["conversion"]["measurement"] == "estimate"
  end

  test "a package weight in the receipt name takes priority over an AI estimate" do
    ingredient = ingredient_fixture(%{base_unit: "kg"})
    line = cross_line(ingredient, %{"source_name" => "Máslo značka 250g"})
    line = put_in(line, ["conversion", "origin"], "ai_estimate")
    draft = CozyCheckout.KitchenCosts.UnitConversionRules.prepare(price_draft([line]))
    conversion = hd(draft["lines"])["conversion"]
    assert conversion["origin"] == "document"
    assert Decimal.equal?(Decimal.new(conversion["factor"]), Decimal.new("0.25"))
    refute hd(draft["lines"])["approval"]
  end

  test "manual conversion and explicit rejection are preserved instead of replaced by fallback" do
    ingredient = egg_ingredient_fixture()
    doc = save([cross_line(ingredient)])
    assert hd(doc.draft["lines"])["conversion"]["factor"] == "0.15"

    attrs =
      update_in(doc.draft, ["lines", Access.at(0), "conversion"], fn _ ->
        %{"kind" => "", "factor" => "", "measurement" => "estimate", "explanation" => ""}
      end)

    assert {:ok, rejected} = PriceImports.save(doc.id, doc.revision, attrs)
    conversion = hd(rejected.draft["lines"])["conversion"]
    assert conversion["origin"] == "manual"
    refute conversion["kind"]
    refute conversion["factor"]
  end

  test "approval is server-owned; original input, money and immutable snapshot survive replacement" do
    ingredient = ingredient_fixture(%{base_unit: "kg"})
    doc = save([cross_line(ingredient)])
    assert {:error, {:line, 1, _}} = PriceImports.confirm(doc.id, doc.revision, selected(doc))

    forged =
      update_in(
        selected(doc),
        ["lines"],
        &Enum.map(&1, fn l ->
          Map.put(l, "approval", %{
            "fingerprint" => UnitConversion.fingerprint(l, doc.draft["merchant"], "kg")
          })
        end)
      )

    assert {:error, {:line, 1, _}} = PriceImports.confirm(doc.id, doc.revision, forged)
    approved = approve(doc)
    assert {:ok, confirmed} = PriceImports.confirm(doc.id, approved.revision, selected(approved))
    row = Repo.one!(from p in PriceObservation, where: p.price_import_id == ^doc.id)
    assert row.unit == "ks"
    assert Decimal.equal?(row.quantity, Decimal.new(4))
    assert Decimal.equal?(row.line_total, Decimal.new(32))
    assert Decimal.equal?(row.base_quantity, Decimal.new("0.6"))
    assert row.conversion["factor"] == "0.15"
    assert row.conversion["source_quantity"] == "4"
    assert row.conversion["source_unit"] == "ks"
    assert row.conversion["factor_unit"] == "kg/ks"
    assert row.conversion["measurement"] == "estimate"
    assert row.conversion["approved_at"]
    assert Repo.aggregate(UnitConversionRule, :count) == 0
    price = Prices.for_pairs([{ingredient.id, ~D[2026-11-30]}])[{ingredient.id, ~D[2026-11-30]}]
    assert price.warnings != []
    assert hd(price.lines).conversion == row.conversion
    assert Prices.summaries([ingredient], ~D[2026-11-30])[ingredient.id].warnings != []
    {:ok, replacement} = PriceImports.replace(confirmed.id)
    refute hd(replacement.draft["lines"])["approval"]
    assert hd(replacement.draft["lines"])["conversion"]["factor"] == "0.15"

    assert {:error, {:line, 1, _}} =
             PriceImports.confirm(replacement.id, replacement.revision, selected(replacement))

    assert Repo.get!(PriceObservation, row.id).conversion == row.conversion
  end

  test "changing any relevant input or substituting an ID invalidates approval; reordering does not transfer it" do
    ingredient = ingredient_fixture(%{base_unit: "kg"})
    doc = save([cross_line(ingredient), cross_line(ingredient)]) |> approve()

    for {key, value} <- [
          {"quantity", "5"},
          {"unit", "g"},
          {"source_name", "Jiný výrobek"},
          {"ingredient_id", Ecto.UUID.generate()},
          {"package_quantity", "250"},
          {"id", Ecto.UUID.generate()}
        ] do
      attrs = update_in(doc.draft, ["lines"], fn [a, b] -> [Map.put(a, key, value), b] end)
      {:ok, changed} = PriceImports.save(doc.id, doc.revision, attrs)
      refute hd(changed.draft["lines"])["approval"]
      # Restore the original server-owned approved draft for each independent attempt.
      Repo.update!(Ecto.Changeset.change(changed, draft: doc.draft, revision: doc.revision))
    end

    attrs = Map.put(doc.draft, "merchant", "Jiný obchod")
    {:ok, changed} = PriceImports.save(doc.id, doc.revision, attrs)
    refute hd(changed.draft["lines"])["approval"]
    Repo.update!(Ecto.Changeset.change(changed, draft: doc.draft, revision: doc.revision))
    [a, b] = doc.draft["lines"]

    {:ok, reordered} =
      PriceImports.save(doc.id, doc.revision, Map.put(doc.draft, "lines", [b, a]))

    refute hd(reordered.draft["lines"])["approval"]
    assert List.last(reordered.draft["lines"])["approval"]

    assert {:error, :invalid_conversion} =
             PriceImports.save(
               reordered.id,
               reordered.revision,
               Map.put(reordered.draft, "lines", [a, a])
             )
  end

  test "editing the factor directly during confirmation rolls back the entire selection" do
    ingredient = ingredient_fixture(%{base_unit: "kg"})

    exact =
      price_line(ingredient, %{
        "quantity" => "1",
        "unit" => "kg",
        "package_count" => nil,
        "package_quantity" => nil,
        "package_unit" => nil
      })

    doc = save([cross_line(ingredient), exact]) |> approve()

    attrs =
      update_in(selected(doc), ["lines"], fn [a, b] ->
        [put_in(a, ["conversion", "factor"], "0.2"), b]
      end)

    assert {:error, {:line, 1, _}} = PriceImports.confirm(doc.id, doc.revision, attrs)
    assert Repo.aggregate(PriceObservation, :count) == 0
    assert {:ok, _} = PriceImports.confirm(doc.id, doc.revision, doc.draft)
    assert Repo.aggregate(PriceObservation, :count) == 1
  end

  test "documented packaging is proposed but still needs approval and never uses catalogue package_size" do
    ingredient = ingredient_fixture(%{base_unit: "kg", package_size: "50"})

    packed =
      cross_line(ingredient, %{
        "conversion" => nil,
        "package_count" => "4",
        "package_quantity" => "250",
        "package_unit" => "g"
      })

    doc = save([packed])
    assert hd(doc.draft["lines"])["conversion"]["origin"] == "document"
    assert {:error, {:line, 1, _}} = PriceImports.confirm(doc.id, doc.revision, selected(doc))
    doc = approve(doc)
    assert {:ok, _} = PriceImports.confirm(doc.id, doc.revision, selected(doc))
    assert Decimal.equal?(Repo.one!(PriceObservation).base_quantity, Decimal.new(1))
    no_contents = save([cross_line(ingredient, %{"conversion" => nil})])
    refute hd(no_contents.draft["lines"])["conversion"]
  end

  test "remembering is independent, normalized by dimension, context-bound and never carries approval" do
    ingredient = ingredient_fixture(%{base_unit: "kg"})
    doc = save([cross_line(ingredient, %{"remember_conversion" => true})]) |> approve()
    assert {:ok, _} = PriceImports.confirm(doc.id, doc.revision, selected(doc))
    rule = Repo.one!(UnitConversionRule)
    assert rule.proposal["measurement"] == "estimate"
    assert CozyCheckout.KitchenCosts.list_mappings() == []
    next = save([cross_line(ingredient, %{"conversion" => nil})])
    line = hd(next.draft["lines"])
    assert line["conversion"]["origin"] == "remembered"
    refute line["approval"]
    assert {:error, {:line, 1, _}} = PriceImports.confirm(next.id, next.revision, selected(next))

    for {attrs, header} <- [
          {%{"package_quantity" => "250", "package_unit" => "g", "package_count" => "4"}, %{}},
          {%{}, %{"merchant" => "Jiný obchod"}},
          {%{"source_name" => "Jiný název"}, %{}}
        ] do
      other = save([cross_line(ingredient, Map.put(attrs, "conversion", nil))], header)
      refute get_in(hd(other.draft["lines"]), ["conversion", "rule_id"])
    end

    assert rule.id == line["conversion"]["rule_id"]
    approved = approve(next)
    Repo.update!(Ecto.Changeset.change(rule, lock_version: rule.lock_version + 1))

    assert {:error, :conversion_rule_changed} =
             PriceImports.confirm(next.id, approved.revision, selected(approved))

    assert Repo.aggregate(PriceObservation, :count) == 1
    {:ok, refreshed} = PriceImports.refresh_mappings(next.id, approved.revision)
    refute hd(refreshed.draft["lines"])["approval"]
    refreshed = approve(refreshed)

    attrs =
      update_in(
        selected(refreshed),
        ["lines"],
        &Enum.map(&1, fn l -> Map.put(l, "archive_conversion", true) end)
      )

    assert {:ok, _} = PriceImports.confirm(next.id, refreshed.revision, attrs)
    assert Repo.get!(UnitConversionRule, rule.id).archived_at
    assert Repo.aggregate(PriceObservation, :count) == 2
  end

  test "density memory normalizes ml/l and a one-off measured total cannot be remembered" do
    ingredient = ingredient_fixture(%{base_unit: "kg"})

    density = %{
      "kind" => "density",
      "factor" => "0.92",
      "measurement" => "estimate",
      "explanation" => "Pracovní odhad hustoty oleje"
    }

    first =
      save([
        cross_line(ingredient, %{
          "quantity" => "1000",
          "unit" => "ml",
          "conversion" => density,
          "remember_conversion" => true
        })
      ])
      |> approve()

    assert {:ok, _} = PriceImports.confirm(first.id, first.revision, selected(first))

    next =
      save([cross_line(ingredient, %{"quantity" => "1", "unit" => "l", "conversion" => nil})])

    assert hd(next.draft["lines"])["conversion"]["origin"] == "remembered"
    next = approve(next)
    assert {:ok, _} = PriceImports.confirm(next.id, next.revision, selected(next))

    assert Enum.all?(
             Repo.all(PriceObservation),
             &Decimal.equal?(&1.base_quantity, Decimal.new("0.92"))
           )

    total = %{
      "kind" => "total",
      "target_quantity" => "0.63",
      "measurement" => "measured",
      "explanation" => "Zváženo na váze"
    }

    doc =
      save([
        cross_line(ingredient, %{
          "source_name" => "Jiný výrobek",
          "conversion" => total,
          "remember_conversion" => true
        })
      ])
      |> approve()

    assert {:error, :conversion_total_not_reusable} =
             PriceImports.confirm(doc.id, doc.revision, selected(doc))

    attrs =
      Map.update!(
        selected(doc),
        "lines",
        &Enum.map(&1, fn l -> Map.put(l, "remember_conversion", false) end)
      )

    assert {:ok, _} = PriceImports.confirm(doc.id, doc.revision, attrs)
    measured = Repo.one!(from p in PriceObservation, where: p.price_import_id == ^doc.id)
    assert Decimal.equal?(measured.base_quantity, Decimal.new("0.63"))
    assert measured.conversion["measurement"] == "measured"
  end

  test "conflicting opt-in rules roll back observations and rules together" do
    ingredient = ingredient_fixture(%{base_unit: "kg"})
    first = cross_line(ingredient, %{"remember_conversion" => true})
    second = put_in(first, ["conversion", "factor"], "0.2")
    doc = save([first, second]) |> approve(0) |> approve(1)

    assert {:error, :conversion_rule_conflict} =
             PriceImports.confirm(doc.id, doc.revision, selected(doc))

    assert Repo.aggregate(PriceObservation, :count) == 0
    assert Repo.aggregate(UnitConversionRule, :count) == 0
  end

  test "lookup queries remain bounded for one and fifty different ingredients and rules" do
    ingredients = for _ <- 1..50, do: ingredient_fixture(%{base_unit: "kg"})
    # Seed actual rules through the public, approved path.
    for ingredient <- ingredients do
      doc = save([cross_line(ingredient, %{"remember_conversion" => true})]) |> approve()
      assert {:ok, _} = PriceImports.confirm(doc.id, doc.revision, selected(doc))
    end

    reads = fn entries ->
      {doc, queries} =
        QueryRecorder.record(fn ->
          save(Enum.map(entries, &cross_line(&1, %{"conversion" => nil})))
        end)

      assert Enum.all?(doc.draft["lines"], &get_in(&1, ["conversion", "rule_id"]))

      Enum.count(
        queries,
        &(String.starts_with?(&1, "SELECT") and not String.contains?(&1, "pg_advisory"))
      )
    end

    assert reads.([hd(ingredients)]) == reads.(ingredients)
  end
end
