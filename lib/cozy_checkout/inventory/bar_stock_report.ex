defmodule CozyCheckout.Inventory.BarStockReport do
  @moduledoc "Bar variances aggregated in a fixed number of queries, with historical valuation."
  import Ecto.Query
  alias CozyCheckout.{Catalog.Product, Catalog.Pricelist, Inventory.BarStockMovement, Repo}
  alias CozyCheckout.Inventory.BarStockValuation

  def get(filters \\ %{}) do
    products =
      from(p in Product, where: p.track_bar_stock and is_nil(p.deleted_at), order_by: p.name)
      |> category_filter(filters[:category_id])
      |> Repo.all()

    ids = Enum.map(products, & &1.id)
    products_by_id = Map.new(products, &{&1.id, &1})

    prices =
      from(p in Pricelist,
        where: p.product_id in ^ids and is_nil(p.deleted_at),
        order_by: [desc: p.valid_from, desc: p.inserted_at, desc: p.id]
      )
      |> Repo.all()
      |> Enum.group_by(& &1.product_id)

    groups =
      from(m in BarStockMovement,
        where:
          m.product_id in ^ids and
            m.movement_type in ["sale", "sale_reversal", "count_adjustment", "waste"] and
            (m.movement_type != "waste" or m.quantity < 0),
        group_by: [
          m.product_id,
          fragment("DATE(?)", m.inserted_at),
          m.movement_type,
          fragment("? > 0", m.quantity),
          m.valuation_status,
          m.valuation_price,
          m.valuation_amount
        ],
        select: %{
          product_id: m.product_id,
          date: type(fragment("DATE(?)", m.inserted_at), :date),
          type: m.movement_type,
          quantity: sum(m.quantity),
          count: count(m.id),
          status: m.valuation_status,
          price: m.valuation_price,
          amount: m.valuation_amount
        }
      )
      |> date_filter(filters)
      |> Repo.all()
      |> Enum.map(fn group ->
        product = products_by_id[group.product_id]

        reference =
          case group.status do
            "priced" ->
              %{price: group.price, amount: group.amount}

            "unpriced" ->
              nil

            nil ->
              BarStockValuation.reference(product, Map.get(prices, product.id, []), group.date)
          end

        metric = metric(group)

        value =
          if reference,
            do:
              group.quantity
              |> Decimal.abs()
              |> Decimal.mult(reference.price)
              |> Decimal.div(reference.amount),
            else: Decimal.new(0)

        Map.merge(group, %{
          metric: metric,
          value: value,
          unpriced: metric != :sold and is_nil(reference),
          recomputed: metric != :sold and group.status == nil and not is_nil(reference)
        })
      end)

    by_product = Enum.group_by(groups, & &1.product_id)

    rows =
      Enum.map(products, fn product ->
        data = summarize(Map.get(by_product, product.id, []))
        divisor = if product.unit in ["ml", "L", "cl"], do: 1000, else: 1
        denominator = Decimal.add(data.sold, data.loss)

        quantities =
          Map.new(
            [:sold, :count_loss, :waste, :loss, :surplus, :balance],
            &{&1, Decimal.div(data[&1], divisor)}
          )

        rate =
          if Decimal.positive?(denominator),
            do: data.loss |> Decimal.div(denominator) |> Decimal.mult(100),
            else: Decimal.new(0)

        Map.merge(data, quantities)
        |> Map.merge(%{
          product: product,
          display_unit: if(divisor == 1000, do: "L", else: "ks"),
          loss_rate: rate,
          reference:
            BarStockValuation.reference(
              product,
              Enum.filter(Map.get(prices, product.id, []), & &1.active),
              Date.utc_today()
            )
        })
      end)
      |> Enum.sort_by(& &1.loss_rate, {:desc, Decimal})

    selected = filters[:product_id]

    timeline_groups =
      if selected in [nil, ""],
        do: groups,
        else: Enum.filter(groups, &(&1.product_id == selected))

    period = if filters[:period] == "week", do: :week, else: :month
    timeline = timeline(timeline_groups, filters, period)
    selected_row = Enum.find(rows, &(&1.product.id == selected))

    ranking =
      rows
      |> Enum.sort_by(&Decimal.add(&1.loss_value, &1.surplus_value), {:desc, Decimal})
      |> Enum.filter(&(Decimal.positive?(&1.loss_value) or Decimal.positive?(&1.surplus_value)))
      |> Enum.take(10)

    %{
      rows: rows,
      totals: summarize(groups),
      timeline: timeline,
      ranking: ranking,
      selected: selected_row
    }
  end

  defp summarize(groups) do
    zero = Decimal.new(0)

    initial = %{
      sold: zero,
      count_loss: zero,
      waste: zero,
      surplus: zero,
      count_loss_value: zero,
      waste_value: zero,
      surplus_value: zero,
      unpriced_count: 0,
      recomputed_count: 0
    }

    data =
      Enum.reduce(groups, initial, fn group, acc ->
        quantity =
          if group.metric == :sold,
            do: Decimal.negate(group.quantity),
            else: Decimal.abs(group.quantity)

        acc = Map.update!(acc, group.metric, &Decimal.add(&1, quantity))

        if group.metric == :sold do
          acc
        else
          acc
          |> Map.update!(
            String.to_existing_atom("#{group.metric}_value"),
            &Decimal.add(&1, group.value)
          )
          |> Map.update!(:unpriced_count, &(&1 + if(group.unpriced, do: group.count, else: 0)))
          |> Map.update!(
            :recomputed_count,
            &(&1 + if(group.recomputed, do: group.count, else: 0))
          )
        end
      end)

    loss = Decimal.add(data.count_loss, data.waste)
    loss_value = Decimal.add(data.count_loss_value, data.waste_value)

    Map.merge(data, %{
      sold: Decimal.max(data.sold, zero),
      loss: loss,
      loss_value: loss_value,
      balance: Decimal.sub(data.surplus, loss),
      balance_value: Decimal.sub(data.surplus_value, loss_value)
    })
  end

  defp metric(%{type: type}) when type in ["sale", "sale_reversal"], do: :sold
  defp metric(%{type: "waste"}), do: :waste

  defp metric(%{quantity: quantity}),
    do: if(Decimal.positive?(quantity), do: :surplus, else: :count_loss)

  defp timeline(groups, filters, period) do
    differences = Enum.reject(groups, &(&1.metric == :sold))
    by_period = Enum.group_by(differences, &period_start(&1.date, period))
    dates = Enum.map(differences, & &1.date)
    first = filters[:start_date] || Enum.min(dates, Date, fn -> Date.utc_today() end)
    last = filters[:end_date] || Enum.max(dates, Date, fn -> first end)

    if Date.compare(first, last) == :gt do
      []
    else
      Stream.iterate(period_start(first, period), &next_period(&1, period))
      |> Enum.take_while(&(Date.compare(&1, last) != :gt))
      |> Enum.map(&Map.put(summarize(Map.get(by_period, &1, [])), :date, &1))
    end
  end

  defp period_start(date, :week), do: Date.add(date, 1 - Date.day_of_week(date))
  defp period_start(date, :month), do: %{date | day: 1}
  defp next_period(date, :week), do: Date.add(date, 7)
  defp next_period(date, :month), do: date |> Date.end_of_month() |> Date.add(1)

  defp category_filter(query, id) when id in [nil, ""], do: query
  defp category_filter(query, id), do: where(query, [p], p.category_id == ^id)

  defp date_filter(query, filters) do
    query =
      if filters[:start_date],
        do:
          where(
            query,
            [m],
            m.inserted_at >= ^DateTime.new!(filters.start_date, ~T[00:00:00], "Etc/UTC")
          ),
        else: query

    if filters[:end_date],
      do:
        where(
          query,
          [m],
          m.inserted_at < ^DateTime.new!(Date.add(filters.end_date, 1), ~T[00:00:00], "Etc/UTC")
        ),
      else: query
  end
end
