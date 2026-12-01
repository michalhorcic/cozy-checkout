defmodule CozyCheckout.KitchenPriceImportConcurrencyTest do
  use ExUnit.Case, async: false
  import Ecto.Query
  import CozyCheckout.PriceImportFixtures
  alias Ecto.Adapters.SQL.Sandbox
  alias CozyCheckout.{Repo, KitchenCosts}

  alias CozyCheckout.KitchenCosts.{
    PriceImport,
    PriceObservation,
    PriceImports,
    Purchase,
    PurchaseLine
  }

  setup do
    marker = "Price race #{Ecto.UUID.generate()}"

    {ingredient, doc} =
      Sandbox.unboxed_run(Repo, fn ->
        ingredient = CozyCheckout.RecipeFixtures.ingredient_fixture(%{base_unit: "l"})
        doc = price_import_fixture()
        Repo.update!(Ecto.Changeset.change(doc, merchant: marker))
        {ingredient, doc}
      end)

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        ids = Repo.all(from p in PriceImport, where: p.merchant == ^marker, select: p.id)
        Repo.delete_all(from l in PriceObservation, where: l.price_import_id in ^ids)

        Repo.delete_all(
          from p in PriceImport,
            where:
              p.id in ^ids and (not is_nil(p.replaces_id) or not is_nil(p.replaces_purchase_id))
        )

        Repo.delete_all(from p in PriceImport, where: p.id in ^ids)
        Repo.delete_all(from l in PurchaseLine, where: l.ingredient_id == ^ingredient.id)

        Repo.delete_all(
          from p in Purchase, where: p.merchant == ^marker and not is_nil(p.replaces_id)
        )

        Repo.delete_all(from p in Purchase, where: p.merchant == ^marker)

        Repo.delete_all(
          from r in CozyCheckout.KitchenCosts.UnitConversionRule,
            where: r.ingredient_id == ^ingredient.id
        )

        Repo.delete_all(from i in CozyCheckout.Recipes.Ingredient, where: i.id == ^ingredient.id)
      end)
    end)

    %{ingredient: ingredient, doc: doc, marker: marker}
  end

  defp race(functions) do
    parent = self()

    tasks =
      Enum.map(functions, fn fun ->
        Task.async(fn ->
          send(parent, {:ready, self()})

          receive do
            :go -> Sandbox.unboxed_run(Repo, fun)
          end
        end)
      end)

    for _ <- tasks do
      receive do
        {:ready, _} -> :ok
      after
        5000 -> flunk("Task did not start")
      end
    end

    Enum.each(tasks, &send(&1.pid, :go))
    Enum.map(tasks, &Task.await(&1, 15_000))
  end

  test "independent DB connections confirm precisely one immutable selection", %{
    ingredient: ingredient,
    doc: doc,
    marker: marker
  } do
    attrs = price_draft([price_line(ingredient)], %{"merchant" => marker})

    [{:ok, first}, {:ok, second}] =
      race([
        fn -> PriceImports.confirm(doc.id, 1, attrs) end,
        fn -> PriceImports.confirm(doc.id, 1, attrs) end
      ])

    assert first.id == second.id

    Sandbox.unboxed_run(Repo, fn ->
      assert Repo.aggregate(
               from(l in PriceObservation, where: l.price_import_id == ^doc.id),
               :count
             ) == 1
    end)
  end

  test "two receipts racing to remember the same conversion publish only one rule and price", %{
    ingredient: ingredient,
    doc: doc,
    marker: marker
  } do
    {first, second} =
      Sandbox.unboxed_run(Repo, fn ->
        {:ok, _} = CozyCheckout.Recipes.update_ingredient(ingredient, %{base_unit: "kg"})
        other = price_import_fixture()
        Repo.update!(Ecto.Changeset.change(other, merchant: marker))

        line =
          price_line(ingredient, %{
            "quantity" => "4",
            "unit" => "ks",
            "package_count" => nil,
            "package_quantity" => nil,
            "package_unit" => nil,
            "selected" => false,
            "remember_conversion" => true,
            "conversion" => %{
              "kind" => "piece_weight",
              "factor" => "0.15",
              "measurement" => "estimate",
              "explanation" => "Odhad hmotnosti"
            }
          })

        docs =
          Enum.map([doc, other], fn receipt ->
            {:ok, saved} =
              PriceImports.save(
                receipt.id,
                receipt.revision,
                price_draft([line], %{"merchant" => marker})
              )

            {:ok, approved} =
              PriceImports.approve_conversion(
                saved.id,
                saved.revision,
                hd(saved.draft["lines"])["id"]
              )

            approved
          end)

        List.to_tuple(docs)
      end)

    functions =
      Enum.map([first, second], fn receipt ->
        fn ->
          attrs =
            Map.update!(
              receipt.draft,
              "lines",
              &Enum.map(&1, fn line -> Map.put(line, "selected", true) end)
            )

          PriceImports.confirm(receipt.id, receipt.revision, attrs)
        end
      end)

    results = race(functions)
    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    assert Enum.count(results, &(&1 == {:error, :conversion_rule_changed})) == 1

    Sandbox.unboxed_run(Repo, fn ->
      assert Repo.aggregate(
               from(r in CozyCheckout.KitchenCosts.UnitConversionRule,
                 where: r.ingredient_id == ^ingredient.id
               ),
               :count
             ) == 1

      assert Repo.aggregate(
               from(p in PriceObservation, where: p.ingredient_id == ^ingredient.id),
               :count
             ) == 1
    end)
  end

  test "concurrent root uploads return the existing receipt", %{doc: doc} do
    source = Sandbox.unboxed_run(Repo, fn -> PriceImports.original!(doc.id) end)

    [{:ok, first}, {:ok, second}] =
      race([
        fn -> PriceImports.upload(source.original, "a.pdf") end,
        fn -> PriceImports.upload(source.original, "b.pdf") end
      ])

    assert first.id == doc.id
    assert second.id == doc.id
  end

  test "old and new replacement writers serialize on the legacy purchase", %{
    ingredient: ingredient,
    marker: marker
  } do
    attrs = %{
      merchant: marker,
      purchased_on: ~D[2026-11-30],
      total_paid: "100",
      lines: [
        %{
          line_number: 1,
          source_name: "Mléko",
          ingredient_id: ingredient.id,
          classification: "ingredient",
          quantity: "1",
          unit: "l",
          line_total: "100"
        }
      ]
    }

    {legacy, correction} =
      Sandbox.unboxed_run(Repo, fn ->
        {:ok, legacy} = KitchenCosts.confirm_purchase(attrs)
        {:ok, correction} = PriceImports.replace(legacy.id, :legacy_purchase)
        Repo.update!(Ecto.Changeset.change(correction, merchant: marker))
        {legacy, correction}
      end)

    results =
      race([
        fn -> KitchenCosts.confirm_purchase(attrs, replaces_id: legacy.id) end,
        fn ->
          PriceImports.confirm(
            correction.id,
            1,
            price_draft([price_line(ingredient)], %{"merchant" => marker})
          )
        end
      ])

    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    assert Enum.count(results, &(&1 == {:error, :already_replaced})) == 1

    Sandbox.unboxed_run(Repo, fn ->
      assert length(KitchenCosts.price_for(ingredient.id, ~D[2026-11-30]).lines) == 1
    end)
  end
end
