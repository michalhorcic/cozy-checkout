defmodule CozyCheckout.KitchenCosts.Prices do
  @moduledoc "Shared price projection; bulk requests are bounded to 500 ingredient/date pairs per batch."
  import Ecto.Query
  alias CozyCheckout.{Repo, Recipes}
  alias CozyCheckout.KitchenCosts.{PriceSource, ManualPrice}

  def history(id) do
    Repo.all(
      from p in PriceSource,
        where: p.ingredient_id == ^id,
        order_by: [desc: p.purchased_on, asc: p.line_number, asc: p.id]
    )
    |> Enum.map(fn p ->
      p
      |> Map.from_struct()
      |> Map.put(:purchase_id, if(p.source_type == "legacy_purchase", do: p.source_id))
      |> Map.put(:purchase, %{purchased_on: p.purchased_on, merchant: p.merchant})
    end)
  end

  def for_pairs(pairs) do
    pairs
    |> Enum.uniq()
    |> Enum.chunk_every(500)
    |> Enum.reduce(%{}, fn batch, acc -> Map.merge(acc, batch_prices(batch)) end)
  end

  defp batch_prices(pairs) do
    ids = pairs |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    ingredients =
      Repo.all(from i in Recipes.Ingredient, where: i.id in ^ids) |> Map.new(&{&1.id, &1})

    requests =
      Enum.map(pairs, fn {id, date} ->
        %{ingredient_id: id, date: date, first: Date.add(date, -89)}
      end)

    latest =
      from p in PriceSource,
        where:
          p.ingredient_id == parent_as(:request).ingredient_id and
            p.purchased_on < parent_as(:request).first,
        select: %{date: max(p.purchased_on)}

    lines =
      Repo.all(
        from r in values(requests, %{ingredient_id: Ecto.UUID, date: :date, first: :date}),
          as: :request,
          left_lateral_join: older in subquery(latest),
          on: true,
          join: p in PriceSource,
          on: p.ingredient_id == r.ingredient_id and p.purchased_on <= r.date,
          where: p.purchased_on >= r.first or p.purchased_on == older.date,
          order_by: [asc: p.purchased_on, asc: p.id],
          select: {r.ingredient_id, r.date, p}
      )
      |> Enum.group_by(fn {id, date, _} -> {id, date} end, &elem(&1, 2))

    manuals =
      Repo.all(
        from r in values(requests, %{ingredient_id: Ecto.UUID, date: :date, first: :date}),
          join: m in ManualPrice,
          on: m.ingredient_id == r.ingredient_id and m.valid_from <= r.date,
          where: is_nil(m.archived_at),
          distinct: [r.ingredient_id, r.date],
          order_by: [r.ingredient_id, r.date, desc: m.valid_from],
          select: {r.ingredient_id, r.date, m}
      )
      |> Map.new(fn {id, date, m} -> {{id, date}, m} end)

    Map.new(pairs, fn {id, date} = key ->
      ingredient = Map.fetch!(ingredients, id)
      available = Map.get(lines, key, [])

      recent =
        Enum.filter(available, &(Date.compare(&1.purchased_on, Date.add(date, -89)) != :lt))

      price =
        cond do
          recent != [] -> purchase(recent, "weighted_average", [])
          available != [] -> purchase(available, "older_purchase", older_warning(ingredient))
          true -> manual(manuals[key], ingredient)
        end

      {key, price}
    end)
  end

  def summaries([], _date), do: %{}

  def summaries(ingredients, date) do
    ids = Enum.map(ingredients, & &1.id)
    first = Date.add(date, -89)

    recent =
      totals(ids)
      |> where([p], p.purchased_on >= ^first and p.purchased_on <= ^date)
      |> Repo.all()
      |> Map.new(&{&1.ingredient_id, &1})

    older_ids = Enum.reject(ids, &Map.has_key?(recent, &1))
    older = if older_ids == [], do: %{}, else: older_totals(older_ids, first)
    manual_ids = Enum.reject(older_ids, &Map.has_key?(older, &1))

    estimates =
      if manual_ids == [],
        do: %{},
        else:
          Repo.all(
            from m in ManualPrice,
              where:
                m.ingredient_id in ^manual_ids and m.valid_from <= ^date and is_nil(m.archived_at),
              distinct: m.ingredient_id,
              order_by: [m.ingredient_id, desc: m.valid_from]
          )
          |> Map.new(&{&1.ingredient_id, &1})

    Map.new(ingredients, fn ingredient ->
      id = ingredient.id

      price =
        cond do
          recent[id] -> summary(recent[id], ingredient, "weighted_average", [])
          older[id] -> summary(older[id], ingredient, "older_purchase", older_warning(ingredient))
          true -> manual(estimates[id], ingredient) |> Map.delete(:lines)
        end

      {id, price}
    end)
  end

  defp totals(ids),
    do:
      from(p in PriceSource,
        where: p.ingredient_id in ^ids,
        group_by: p.ingredient_id,
        select: %{
          ingredient_id: p.ingredient_id,
          quantity: sum(p.base_quantity),
          total: sum(p.line_total),
          estimated:
            fragment("bool_or(coalesce(?->>'measurement', '') = 'estimate')", p.conversion)
        }
      )

  defp older_totals(ids, first) do
    latest =
      from p in PriceSource,
        where: p.ingredient_id in ^ids and p.purchased_on < ^first,
        group_by: p.ingredient_id,
        select: %{ingredient_id: p.ingredient_id, date: max(p.purchased_on)}

    totals(ids)
    |> join(:inner, [p], l in subquery(latest),
      on: p.ingredient_id == l.ingredient_id and p.purchased_on == l.date
    )
    |> Repo.all()
    |> Map.new(&{&1.ingredient_id, &1})
  end

  defp summary(t, i, source, warnings),
    do: %{
      unit_price: Decimal.div(t.total, t.quantity),
      quantity: t.quantity,
      total: t.total,
      unit: i.base_unit,
      source: source,
      warnings: warnings ++ if(t.estimated, do: ["Množství odhadnuto: #{i.name}"], else: [])
    }

  defp older_warning(i), do: ["Cena #{i.name} pochází z nákupu staršího než 90 dní"]

  defp manual(nil, i),
    do: %{
      unit_price: nil,
      unit: i.base_unit,
      source: "missing",
      lines: [],
      warnings: ["Chybí cena: #{i.name}"]
    }

  defp manual(m, i),
    do: %{
      unit_price: m.unit_price,
      unit: m.base_unit,
      source: "manual_estimate",
      valid_from: m.valid_from,
      manual_price_id: m.id,
      lines: [],
      warnings: ["Ruční odhad ceny: #{i.name}"]
    }

  defp purchase(sources, source, warnings) do
    quantity = Enum.reduce(sources, Decimal.new(0), &Decimal.add(&1.base_quantity, &2))
    total = Enum.reduce(sources, Decimal.new(0), &Decimal.add(&1.line_total, &2))

    lines =
      Enum.map(sources, fn p ->
        %{
          line_id: p.id,
          purchase_id: if(p.source_type == "legacy_purchase", do: p.source_id),
          source_type: p.source_type,
          source_id: p.source_id,
          conversion: p.conversion,
          purchased_on: p.purchased_on,
          quantity: p.base_quantity,
          total: p.line_total,
          unit: p.base_unit
        }
      end)

    %{
      unit_price: Decimal.div(total, quantity),
      unit: hd(sources).base_unit,
      source: source,
      quantity: quantity,
      total: total,
      lines: lines,
      warnings:
        warnings ++
          if(Enum.any?(sources, &(get_in(&1.conversion || %{}, ["measurement"]) == "estimate")),
            do: ["Množství odhadnuto u nákupního zdroje"],
            else: []
          )
    }
  end
end
