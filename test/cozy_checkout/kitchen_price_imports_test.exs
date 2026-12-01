defmodule CozyCheckout.KitchenPriceImportsTest do
  use CozyCheckout.DataCase, async: true
  import CozyCheckout.RecipeFixtures
  import CozyCheckout.PriceImportFixtures
  alias CozyCheckout.{KitchenCosts, Recipes, QueryRecorder}
  alias CozyCheckout.KitchenCosts.{PriceImports, PriceImport, PriceObservation, Purchase}

  test "only the selected rows are stored, packaging converts to litres, no receipt total is required" do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    doc = price_import_fixture()

    attrs =
      price_draft([
        price_line(ingredient),
        %{"source_name" => "Drogerie / nečitelné", "selected" => false}
      ])

    assert {:ok, saved} = PriceImports.confirm(doc.id, 1, attrs)
    assert saved.state == "confirmed"
    [row] = Repo.all(PriceObservation)
    assert Decimal.equal?(row.base_quantity, "0.5")
    assert Decimal.equal?(row.line_total, "79.8")
    price = KitchenCosts.price_for(ingredient.id, ~D[2026-11-30])
    assert Decimal.equal?(price.unit_price, "159.6")
    assert [%{source_type: "price_import", source_id: id, purchase_id: nil}] = price.lines
    assert id == doc.id
    assert Repo.aggregate(Purchase, :count) == 0
    assert Repo.aggregate(CozyCheckout.IncomingDocuments.Document, :count) == 0
    assert hd(KitchenCosts.price_history(ingredient.id)).source_id == doc.id
  end

  test "invalid selected line rolls back the entire selection; unselected invalid rows do not block" do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    doc = price_import_fixture()
    bad = price_line(ingredient, %{"quantity" => "0"})

    assert {:error, {:line, 2, _}} =
             PriceImports.confirm(doc.id, 1, price_draft([price_line(ingredient), bad]))

    assert Repo.aggregate(PriceObservation, :count) == 0
    assert PriceImports.get!(doc.id).state == "draft"

    assert {:ok, _} =
             PriceImports.confirm(
               doc.id,
               1,
               price_draft([price_line(ingredient), Map.put(bad, "selected", false)])
             )
  end

  test "unknown or archived ingredient, incompatible units, missing amount, negative and unbounded numbers cannot confirm" do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    {:ok, archived} = ingredient_fixture(%{base_unit: "l"}) |> Recipes.archive_ingredient()

    for attrs <- [
          %{"ingredient_id" => Ecto.UUID.generate()},
          %{"ingredient_id" => archived.id},
          %{"unit" => "ks"},
          %{"line_total" => nil},
          %{"line_total" => "-1"},
          %{"quantity" => "1e99"},
          %{"line_total" => "NaN"},
          %{"quantity" => "99999999999"},
          %{"package_count" => "3"}
        ] do
      doc = price_import_fixture()

      assert {:error, _} =
               PriceImports.confirm(doc.id, 1, price_draft([price_line(ingredient, attrs)]))
    end

    assert Repo.aggregate(PriceObservation, :count) == 0
  end

  test "zero documented price is valid; missing date and foreign currency are not defaulted" do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    confirm_price(ingredient, %{"line_total" => "0"})
    assert Decimal.equal?(KitchenCosts.price_for(ingredient.id, ~D[2026-11-30]).unit_price, 0)

    for attrs <- [%{"purchased_on" => nil}, %{"currency" => "EUR"}] do
      doc = price_import_fixture()

      assert {:error, _} =
               PriceImports.confirm(doc.id, 1, price_draft([price_line(ingredient)], attrs))
    end
  end

  test "draft survives reload, stale revisions cannot save or confirm, repeat confirmation is immutable" do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    doc = price_import_fixture()
    attrs = price_draft([price_line(ingredient)])
    assert {:ok, saved} = PriceImports.save(doc.id, 1, attrs)
    assert PriceImports.get!(doc.id).draft["lines"] |> hd() |> Map.get("line_total") == "79.80"
    assert {:error, :stale_revision} = PriceImports.save(doc.id, 1, attrs)
    assert {:error, :stale_revision} = PriceImports.confirm(doc.id, 1, attrs)
    assert {:ok, confirmed} = PriceImports.confirm(doc.id, saved.revision, attrs)
    assert {:ok, repeated} = PriceImports.confirm(doc.id, 1, price_draft([]))
    assert repeated.id == confirmed.id
    assert Repo.aggregate(PriceObservation, :count) == 1
    assert {:error, :not_editable} = PriceImports.save(doc.id, confirmed.revision, attrs)
  end

  test "same bytes return the root even after archiving; replacements share its private original" do
    doc = price_import_fixture()
    source = PriceImports.original!(doc.id)
    assert {:ok, _} = PriceImports.archive(doc.id, 1)
    assert {:ok, same} = PriceImports.upload(source.original, "renamed.pdf")
    assert same.id == doc.id
    assert same.archived_at == nil
    assert Repo.get!(PriceImport, doc.id).original == nil
    ingredient = ingredient_fixture(%{base_unit: "l"})
    {:ok, _} = PriceImports.confirm(doc.id, 2, price_draft([price_line(ingredient)]))
    {:ok, replacement} = PriceImports.replace(doc.id)
    assert PriceImports.original!(replacement.id).original == source.original
    assert PriceImports.get!(replacement.id).original == nil
  end

  test "correction takes effect only when confirmed, cannot branch, and withdrawal removes all prices" do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    original = confirm_price(ingredient)
    {:ok, first} = PriceImports.replace(original.id)
    {:ok, competing} = PriceImports.replace(original.id)

    assert Decimal.equal?(
             KitchenCosts.price_for(ingredient.id, ~D[2026-11-30]).unit_price,
             "159.6"
           )

    attrs = price_draft([price_line(ingredient, %{"line_total" => "50"})])
    assert {:ok, corrected} = PriceImports.confirm(first.id, 1, attrs)
    assert {:error, :already_replaced} = PriceImports.confirm(competing.id, 1, attrs)
    assert Decimal.equal?(KitchenCosts.price_for(ingredient.id, ~D[2026-11-30]).unit_price, "100")
    source = PriceImports.original!(original.id)
    assert {:ok, existing} = PriceImports.upload(source.original, "same.pdf")
    assert existing.id == corrected.id
    assert Repo.aggregate(PriceObservation, :count) == 2
    {:ok, withdrawal} = PriceImports.replace(corrected.id, :price_import, true)
    assert {:ok, _} = PriceImports.confirm(withdrawal.id, 1, price_draft([]))
    assert KitchenCosts.price_for(ingredient.id, ~D[2026-11-30]).source == "missing"
    assert {:error, _} = Recipes.update_ingredient(ingredient, %{base_unit: "kg"})
    assert length(Repo.all(PriceObservation)) == 2
  end

  test "legacy to new replacement excludes the original and blocks old replacement API" do
    ingredient = ingredient_fixture(%{base_unit: "l"})

    attrs = %{
      merchant: "Legacy",
      document_number: "LEGACY-CORRECTION-123",
      purchased_on: ~D[2026-11-30],
      total_paid: "10",
      lines: [
        %{
          line_number: 1,
          source_name: "Mléko",
          classification: "ingredient",
          ingredient_id: ingredient.id,
          quantity: "1",
          unit: "l",
          line_total: "10"
        }
      ]
    }

    {:ok, legacy} = KitchenCosts.confirm_purchase(attrs)
    {:ok, correction} = PriceImports.replace(legacy.id, :legacy_purchase)
    assert Decimal.equal?(KitchenCosts.price_for(ingredient.id, ~D[2026-11-30]).unit_price, "10")

    assert {:ok, _} =
             PriceImports.confirm(
               correction.id,
               1,
               price_draft([price_line(ingredient)], %{
                 "merchant" => "Legacy",
                 "document_number" => "LEGACY-CORRECTION-123"
               })
             )

    assert {:error, :already_replaced} =
             KitchenCosts.confirm_purchase(attrs, replaces_id: legacy.id)

    assert Decimal.equal?(
             KitchenCosts.price_for(ingredient.id, ~D[2026-11-30]).unit_price,
             "159.6"
           )

    assert KitchenCosts.get_purchase!(legacy.id).total_paid == Decimal.new("10")
  end

  test "numbered receipts save without replacement IDs or duplicate options" do
    ingredient = ingredient_fixture(%{base_unit: "l"})

    for opts <- [[], [allow_duplicate: false], [allow_duplicate: nil]] do
      doc = price_import_fixture()
      attrs = price_draft([price_line(ingredient)], %{"document_number" => Ecto.UUID.generate()})
      assert {:ok, saved} = PriceImports.confirm(doc.id, doc.revision, attrs, opts)
      assert saved.state == "confirmed"
      assert saved.replaces_id == nil
      assert saved.replaces_purchase_id == nil
    end

    assert Repo.aggregate(PriceObservation, :count) == 3
  end

  test "numbered receipt corrections bypass duplicate detection for their original source" do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    original = confirm_price(ingredient, %{}, %{"document_number" => "CORRECTION-123"})
    {:ok, correction} = PriceImports.replace(original.id)
    draft = PriceImports.get!(correction.id).draft
    assert {:ok, saved} = PriceImports.confirm(correction.id, correction.revision, draft)
    assert saved.replaces_id == original.id
    assert saved.document_number == original.document_number
    assert length(KitchenCosts.price_for(ingredient.id, ~D[2026-11-30]).lines) == 1
  end

  test "duplicate receipt identity requires explicit acknowledgement" do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    confirm_price(ingredient, %{}, %{"document_number" => "ABC-123"})
    doc = price_import_fixture()
    attrs = price_draft([price_line(ingredient)], %{"document_number" => "ABC-123"})

    for opts <- [[], [allow_duplicate: false], [allow_duplicate: nil]] do
      assert {:error, :possible_duplicate} = PriceImports.confirm(doc.id, 1, attrs, opts)
    end

    assert {:ok, _} = PriceImports.confirm(doc.id, 1, attrs, allow_duplicate: true)
  end

  test "dictionary writes are opt-in and stale versions roll back all observations" do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    previous_ingredient = ingredient_fixture(%{base_unit: "l"})
    doc = price_import_fixture()
    attrs = price_draft([price_line(ingredient, %{"remember" => true})])

    {:ok, mapping} =
      KitchenCosts.set_mapping("Test obchod", "Smetana", previous_ingredient.id, nil)

    assert {:error, :mapping_changed} = PriceImports.confirm(doc.id, 1, attrs)
    assert Repo.aggregate(PriceObservation, :count) == 0

    assert KitchenCosts.mapping_for("Test obchod", "Smetana").ingredient_id ==
             previous_ingredient.id

    {:ok, doc} = PriceImports.refresh_mappings(doc.id, 1)
    assert {:ok, _} = PriceImports.confirm(doc.id, doc.revision, attrs)

    updated = KitchenCosts.mapping_for("Test obchod", "Smetana")
    assert updated.ingredient_id == ingredient.id
    assert updated.lock_version == mapping.lock_version + 1
  end

  test "remembering an unchanged dictionary mapping preserves its version" do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    {:ok, mapping} = KitchenCosts.set_mapping("Test obchod", "Smetana", ingredient.id, nil)
    doc = price_import_fixture()
    {:ok, doc} = PriceImports.refresh_mappings(doc.id, doc.revision)
    attrs = price_draft([price_line(ingredient, %{"remember" => true})])

    assert {:ok, _} = PriceImports.confirm(doc.id, doc.revision, attrs)
    unchanged = KitchenCosts.mapping_for("Test obchod", "Smetana")
    assert unchanged.ingredient_id == ingredient.id
    assert unchanged.lock_version == mapping.lock_version
    assert Repo.aggregate(PriceObservation, :count) == 1
  end

  test "confirmation reads ingredients and aliases in bulk for one versus fifty selected lines" do
    ingredient = ingredient_fixture(%{base_unit: "l"})

    read_queries = fn n ->
      doc = price_import_fixture()

      {result, queries} =
        QueryRecorder.record(fn ->
          PriceImports.confirm(doc.id, 1, price_draft(List.duplicate(price_line(ingredient), n)))
        end)

      assert {:ok, _} = result
      Enum.filter(queries, &String.starts_with?(&1, "SELECT"))
    end

    assert length(read_queries.(1)) == length(read_queries.(50))
  end

  test "list and polling queries exclude originals and proposal JSON" do
    doc = price_import_fixture()

    {_, queries} =
      QueryRecorder.record(fn ->
        PriceImports.list()
        PriceImports.review_queue()
        PriceImports.reconcile(doc.id)
      end)

    for query <- queries do
      refute query =~ ".\"original\""
      refute query =~ ".\"proposal\""
      refute query =~ ".\"draft\""
    end
  end

  test "review queue loads all pending headers in one query and excludes archived and confirmed documents" do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    confirmed = confirm_price(ingredient)
    archived = price_import_fixture()
    {:ok, _} = PriceImports.archive(archived.id, archived.revision)
    pending = for _ <- 1..3, do: price_import_fixture()

    {queue, queries} = QueryRecorder.record(fn -> PriceImports.review_queue() end)
    assert length(queries) == 1
    assert MapSet.new(Enum.map(queue, & &1.id)) == MapSet.new(Enum.map(pending, & &1.id))
    refute Enum.any?(queue, &(&1.id in [confirmed.id, archived.id]))
  end

  test "content detection checks bytes and size, not filename" do
    for {bytes, type} <- [
          {"%PDF-1.7", "application/pdf"},
          {<<255, 216, 255, 0>>, "image/jpeg"},
          {<<137, 80, 78, 71, 13, 10, 26, 10, 0>>, "image/png"}
        ] do
      assert {:ok, doc} = PriceImports.upload(bytes, "wrong.txt")
      assert doc.content_type == type
    end

    assert {:error, _} = PriceImports.upload("not an image", "fake.jpg")
    assert {:error, _} = PriceImports.upload("", "empty.pdf")
    assert {:error, _} = PriceImports.upload(:binary.copy("a", 10_000_001), "big.pdf")
  end
end
