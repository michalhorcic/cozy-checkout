defmodule CozyCheckout.SalesStatisticsTest do
  use CozyCheckout.DataCase, async: true
  alias CozyCheckout.Sales
  import CozyCheckout.SalesFixtures, only: [order_fixture: 0]

  test "daily timeline matches summary filters, fills gaps and ignores cancelled/deleted orders" do
    insert_order(~U[2026-01-01 10:00:00Z], "10.10")
    insert_order(~U[2026-01-01 12:00:00Z], "20.20", status: "paid")
    insert_order(~U[2026-01-03 12:00:00Z], "5.50", is_service_order: true)
    insert_order(~U[2026-01-03 12:00:00Z], "500", status: "cancelled")
    insert_order(~U[2026-01-03 12:00:00Z], "500", deleted_at: ~U[2026-01-04 00:00:00Z])
    insert_order(~U[2025-12-31 23:59:59Z], "500")
    insert_order(~U[2026-01-04 00:00:00Z], "500")
    from = ~U[2026-01-01 00:00:00Z]
    to = ~U[2026-01-03 23:59:59Z]

    report = Sales.get_revenue_timeline(from, to)
    assert report.interval == "day"
    assert Enum.map(report.points, & &1.date) == [~D[2026-01-01], ~D[2026-01-02], ~D[2026-01-03]]

    assert Enum.zip_with(report.points, ["30.30", "0", "5.50"], fn point, amount ->
             Decimal.equal?(point.value, Decimal.new(amount))
           end) == [true, true, true]

    for statuses <- [["paid", "open"], ["paid"], []], service <- ["all", "standard", "service"] do
      timeline = Sales.get_revenue_timeline(from, to, statuses, service)
      sum = Enum.reduce(timeline.points, Decimal.new(0), &Decimal.add(&1.value, &2))
      overall = Sales.get_overall_statistics(from, to, statuses, service)
      assert Decimal.equal?(sum, overall.total_revenue || Decimal.new(0))
    end
  end

  test "weekly and monthly buckets preserve zero periods and clip range boundaries" do
    weekly = Sales.get_revenue_timeline(~U[2026-01-01 00:00:00Z], ~U[2026-03-01 23:59:59Z])
    assert weekly.interval == "week"
    assert hd(weekly.points).date == ~D[2025-12-29]
    assert hd(weekly.points).from == ~D[2026-01-01]
    assert List.last(weekly.points).to == ~D[2026-03-01]
    assert Enum.all?(weekly.points, &Decimal.equal?(&1.value, 0))

    insert_order(~U[2026-02-01 12:00:00Z], "100")
    insert_order(~U[2026-08-03 12:00:00Z], "50")
    monthly = Sales.get_revenue_timeline(~U[2026-01-15 00:00:00Z], ~U[2026-08-03 23:59:59Z])
    assert monthly.interval == "month"
    assert length(monthly.points) == 8
    assert hd(monthly.points).from == ~D[2026-01-15]
    assert List.last(monthly.points).to == ~D[2026-08-03]
    assert Decimal.equal?(Enum.at(monthly.points, 1).value, 100)
    assert Decimal.equal?(List.last(monthly.points).value, 50)
  end

  defp insert_order(date, total, attrs \\ []) do
    order_fixture()
    |> Ecto.Changeset.change(
      Keyword.merge([inserted_at: date, total_amount: Decimal.new(total)], attrs)
    )
    |> Repo.update!()
  end
end
