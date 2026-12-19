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

  test "category pie shows revenue shares, exact amounts and an accessible legend" do
    html =
      render_component(&Charts.pie/1,
        id: "categories",
        title: "Tržby podle kategorií",
        description: "Podíly tržeb",
        rows: [
          %{label: "Nápoje", value: Decimal.new("0.75")},
          %{label: "Jídlo", value: Decimal.new("0.25")}
        ]
      )

    assert html =~ "conic-gradient("
    assert html =~ ~r/0(?:\.0+)?% 75(?:\.0+)?%/
    assert html =~ ~r/75(?:\.0+)?% 100(?:\.0+)?%/
    assert html =~ "75,0 %"
    assert html =~ "25,0 %"
    assert html =~ "0.75 CZK"
    assert html =~ "0.25 CZK"
    assert html =~ "1.00 CZK"
    assert html =~ "Nápoje"
    assert html =~ "Jídlo"
    assert html =~ ~s(role="img")
    assert html =~ ~s(aria-describedby="categories-legend")
  end

  test "pie fills a complete circle for a single category and closes fractional shares" do
    for rows <- [
          [%{label: "Jídlo", value: Decimal.new("5")}],
          Enum.map(["A", "B", "C"], &%{label: &1, value: Decimal.new("0.1")})
        ] do
      html =
        render_component(&Charts.pie/1,
          id: "categories",
          title: "Kategorie",
          description: "",
          rows: rows
        )

      assert html =~ "conic-gradient("
      assert html =~ ~r/100(?:\.0+)?%\)/
    end
  end

  test "empty and zero revenue do not invent pie shares" do
    empty =
      render_component(&Charts.pie/1,
        id: "categories",
        title: "Kategorie",
        description: "",
        rows: []
      )

    assert empty =~ "Pro zvolené filtry nejsou k dispozici žádné prodeje."
    refute empty =~ "conic-gradient"
    refute empty =~ ~s(role="img")

    zero =
      render_component(&Charts.pie/1,
        id: "categories",
        title: "Kategorie",
        description: "",
        rows: [%{label: "Nápoje", value: Decimal.new(0)}]
      )

    assert zero =~ "Při nulových tržbách nelze určit procentní podíly."
    assert zero =~ "Nápoje"
    assert zero =~ "0.00 CZK"
    refute zero =~ "conic-gradient"
    refute zero =~ "100,0 %"
  end

  test "negative category revenue falls back to signed bars instead of misleading pie shares" do
    html =
      render_component(&Charts.pie/1,
        id: "categories",
        title: "Kategorie",
        description: "",
        rows: [
          %{label: "Prodej", value: Decimal.new(100)},
          %{label: "Oprava", value: Decimal.new(-25)}
        ]
      )

    assert html =~ "Záporné tržby nelze zobrazit jako podíly koláče"
    assert html =~ "Oprava"
    assert html =~ "-25.00 CZK"
    assert html =~ "right: 50%"
    refute html =~ "conic-gradient"
  end
end
