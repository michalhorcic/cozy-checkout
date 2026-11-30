defmodule CozyCheckout.KitchenCosts.PriceTrend do
  @moduledoc "Daily purchase prices and exact 90-day weighted averages from an already loaded history."

  def build(history, last) do
    first = Date.shift(last, month: -12)
    window_start = Date.add(first, -89)

    days =
      history
      |> Enum.filter(
        &(Date.compare(&1.purchased_on, window_start) != :lt and
            Date.compare(&1.purchased_on, last) != :gt)
      )
      |> Enum.group_by(& &1.purchased_on)
      |> Map.new(fn {date, lines} ->
        quantity = Enum.reduce(lines, Decimal.new(0), &Decimal.add(&1.base_quantity, &2))
        total = Enum.reduce(lines, Decimal.new(0), &Decimal.add(&1.line_total, &2))

        {date,
         %{
           quantity: quantity,
           total: total,
           unit_price: Decimal.div(total, quantity),
           lines: lines
         }}
      end)

    initial = {Decimal.new(0), Decimal.new(0)}

    {samples, _} =
      Enum.map_reduce(Date.range(window_start, last), initial, fn date, totals ->
        totals = add(totals, days[date], &Decimal.add/2)
        {quantity, total} = add(totals, days[Date.add(date, -90)], &Decimal.sub/2)
        average = if Decimal.positive?(quantity), do: Decimal.div(total, quantity)
        {%{date: date, purchase: days[date], average: average}, {quantity, total}}
      end)

    %{first: first, last: last, samples: Enum.drop(samples, 89)}
  end

  defp add(totals, nil, _operation), do: totals

  defp add({quantity, total}, day, operation),
    do: {operation.(quantity, day.quantity), operation.(total, day.total)}
end
