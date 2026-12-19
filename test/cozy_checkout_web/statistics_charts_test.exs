defmodule CozyCheckoutWeb.StatisticsChartsTest do
  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest
  alias CozyCheckoutWeb.StatisticsLive.Charts

  test "category totals use exact decimals and sort by revenue" do
    rows =
      Charts.category_rows([
        %{
          category_name: "Nápoje",
          products: [%{total_revenue: Decimal.new("0.10")}, %{total_revenue: Decimal.new("0.20")}]
        },
        %{category_name: "Jídlo", products: [%{total_revenue: Decimal.new("100")}]}
      ])

    assert Enum.map(rows, & &1.label) == ["Jídlo", "Nápoje"]
    assert Decimal.equal?(List.last(rows).value, Decimal.new("0.30"))
  end

  test "charts show exact values, preserve zero, and distinguish negative values" do
    html =
      render_component(&Charts.bars/1,
        id: "sales",
        title: "Tržby",
        description: "Za období",
        rows: [
          %{label: "Nula", value: Decimal.new(0)},
          %{label: "Prodej", value: Decimal.new(100)},
          %{label: "Oprava", value: Decimal.new(-50)}
        ]
      )

    assert html =~ ~r/width: 0(?:\.0+)?%/
    assert html =~ "left: 50%; width: 50.00%"
    assert html =~ "right: 50%; width: 25.00%"
    assert html =~ "-50.00 CZK"
    assert html =~ "Nula"
  end

  test "empty charts explain the selected filters and quantity charts do not claim currency" do
    empty =
      render_component(&Charts.bars/1, id: "empty", title: "Tržby", description: "", rows: [])

    assert empty =~ "Pro zvolené filtry nejsou k dispozici žádné prodeje."
    refute empty =~ "<ol"

    quantity =
      render_component(&Charts.bars/1,
        id: "quantity",
        title: "Porce",
        description: "",
        money: false,
        rows: [%{label: "Čaj", value: 12}]
      )

    assert quantity =~ "12"
    refute quantity =~ "CZK"
    assert quantity =~ "width: 100.00%"
  end

  test "timeline exposes exact amounts, date ranges and zero-height periods" do
    report = %{
      interval: "week",
      points: [
        %{from: ~D[2026-01-01], to: ~D[2026-01-04], value: Decimal.new("100")},
        %{from: ~D[2026-01-05], to: ~D[2026-01-11], value: Decimal.new("0")}
      ]
    }

    html = render_component(&Charts.timeline/1, report: report)
    assert html =~ "po týdnech"
    assert html =~ "100.00 CZK"
    assert html =~ "01. 01. 2026"
    assert html =~ "04. 01. 2026"
    assert html =~ ~r/height: 0(?:\.0+)?%/
    assert html =~ "height: 100.00%"
  end
end
