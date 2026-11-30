defmodule CozyCheckout.KitchenCosts.PriceTrendTest do
  use ExUnit.Case, async: true
  alias CozyCheckout.KitchenCosts.PriceTrend

  defp line(date, quantity, total) do
    %{purchased_on: date, base_quantity: Decimal.new(quantity), line_total: Decimal.new(total)}
  end

  defp sample(chart, date), do: Enum.find(chart.samples, &(&1.date == date))

  test "daily prices and the 90-day line use quantities, not an average of unit prices" do
    last = ~D[2026-11-30]

    history = [
      line(last, "1", "100"),
      line(last, "3", "600"),
      line(Date.add(last, -89), "2", "100"),
      line(Date.add(last, -90), "10", "999"),
      line(Date.add(last, 1), "10", "999")
    ]

    chart = PriceTrend.build(history, last)
    today = sample(chart, last)
    assert Decimal.equal?(today.purchase.unit_price, "175")
    assert Decimal.equal?(today.purchase.quantity, "4")
    assert Decimal.equal?(today.purchase.total, "700")
    assert length(today.purchase.lines) == 2
    assert Decimal.equal?(today.average, Decimal.div(Decimal.new(800), Decimal.new(6)))
    assert chart.last == last
    assert length(chart.samples) == Date.diff(last, chart.first) + 1
  end

  test "the start of the chart includes 89 preceding days and drops prices on day 90" do
    last = ~D[2026-11-30]
    first = ~D[2025-11-30]

    chart =
      PriceTrend.build(
        [line(Date.add(first, -89), "1", "100"), line(Date.add(first, -90), "1", "999")],
        last
      )

    assert chart.first == first
    assert sample(chart, first).purchase == nil
    assert Decimal.equal?(sample(chart, first).average, "100")
    assert sample(chart, Date.add(first, 1)).average == nil
  end

  test "gaps do not carry older purchase prices forward and later purchases start a new window" do
    last = ~D[2026-11-30]
    date = Date.add(last, -200)
    chart = PriceTrend.build([line(date, "1", "100"), line(last, "1", "200")], last)
    assert Decimal.equal?(sample(chart, Date.add(date, 89)).average, "100")
    assert sample(chart, Date.add(date, 90)).average == nil
    assert sample(chart, Date.add(last, -1)).average == nil
    assert Decimal.equal?(sample(chart, last).average, "200")
  end

  test "zero documented prices remain zero and empty histories do not invent prices" do
    last = ~D[2026-11-30]
    chart = PriceTrend.build([line(last, "0.5", "0")], last)
    assert Decimal.equal?(sample(chart, last).average, 0)
    assert Decimal.equal?(sample(chart, last).purchase.unit_price, 0)
    assert Enum.all?(PriceTrend.build([], last).samples, &is_nil(&1.average))

    assert Enum.all?(
             PriceTrend.build([line(Date.add(last, 1), "1", "100")], last).samples,
             &is_nil(&1.purchase)
           )
  end

  test "twelve calendar months clamp leap days to a valid date" do
    chart = PriceTrend.build([], ~D[2024-02-29])
    assert chart.first == ~D[2023-02-28]
    assert hd(chart.samples).date == chart.first
    assert List.last(chart.samples).date == ~D[2024-02-29]
  end
end
