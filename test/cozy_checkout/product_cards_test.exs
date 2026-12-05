defmodule CozyCheckout.ProductCardsTest do
  use ExUnit.Case, async: true
  alias CozyCheckout.ProductImages.Cards

  defp snapshot(name),
    do: %{name: name, id: Ecto.UUID.generate(), image_version: nil, bytes: nil, mime: nil}

  test "self-contained SVG uses exact Czech name, physical size, no price or fictional portion" do
    name = "Nealkoholické pivo & <světlé> \"speciál\""
    svg = Cards.svg(snapshot(name))
    assert svg =~ "width=\"100mm\" height=\"140mm\""
    refute svg =~ "V tabletu vyber tuto položku"
    refute svg =~ "Jindřichův dům"
    refute svg =~ "samoobslužný bar"
    assert svg =~ "&amp;"
    assert svg =~ "&lt;světlé&gt;"
    assert svg =~ "data:font/woff2;base64,"
    refute svg =~ "<světlé>"
    refute svg =~ "Kč"
    refute svg =~ "1 kus"
    parsed = LazyHTML.from_document(svg)
    title = parsed |> LazyHTML.query("text") |> Enum.at(0) |> LazyHTML.text()
    assert title == name
  end

  test "long and unbroken names wrap without removing characters" do
    for name <- [
          "Dlouhý český název s diakritikou a rozlišením nealkoholického nápoje",
          String.duplicate("W", 150)
        ] do
      svg = Cards.svg(snapshot(name))

      lines =
        Regex.scan(~r/<tspan[^>]*>(.*?)<\/tspan>/s, svg, capture: :all_but_first)
        |> List.flatten()

      assert Enum.join(lines) == name
      assert length(lines) > 1
    end
  end

  test "names use identical large bold type, including Exkluzivní panák and long names" do
    for name <- [
          "Čaj",
          "Exkluzivní panák",
          "Nealkoholické pivo světlé",
          String.duplicate("W", 150)
        ] do
      svg = Cards.svg(snapshot(name))
      [_, font_size] = Regex.run(~r/<text font-size="([\d.]+)" font-weight="700">/, svg)
      size = String.to_integer(font_size)
      assert size == 72

      for [y, line] <-
            Regex.scan(~r/<tspan x="500" y="([\d.]+)">(.*?)<\/tspan>/s, svg,
              capture: :all_but_first
            ) do
        assert String.to_integer(y) - size >= 60
        assert String.to_integer(y) + size * 0.25 < 1340
        assert String.length(line) * size * 1.05 <= 840.001
      end
    end

    assert Cards.svg(snapshot("Exkluzivní panák")) =~ "font-size=\"72\""
  end

  test "A4 pagination preserves explicit selection and offers four or two actual-size cards" do
    snapshots = Enum.map(1..5, &snapshot("Produkt #{&1}"))
    html = Cards.html(snapshots)
    assert length(Regex.scan(~r/<section class="page">/, html)) == 2
    assert length(Regex.scan(~r/class="card"/, html)) == 5
    assert html =~ "@page{size:A4 portrait;margin:0}"
    assert html =~ "width:100mm;height:140mm"
    two = Cards.html(snapshots, 2)
    assert length(Regex.scan(~r/<section class="page">/, two)) == 3
    assert two =~ "left:55mm"
    refute two =~ "left:105mm"
  end

  test "six cards use a centered three by two grid on landscape A4 and paginate" do
    snapshots = Enum.map(1..7, &snapshot("Produkt #{&1}"))
    html = Cards.html(snapshots, 6)
    assert length(Regex.scan(~r/<section class="page">/, html)) == 2
    assert length(Regex.scan(~r/class="card"/, html)) == 7
    assert html =~ "@page{size:A4 landscape;margin:0}"
    assert html =~ "width:297mm;height:210mm"
    assert html =~ "width:70mm;height:98mm"

    for x <- [43.5, 113.5, 183.5], y <- [7, 105] do
      assert html =~ "left:#{x}mm;top:#{y}mm"
    end

    assert html =~ "M253.5 3v3"
    assert html =~ "M1 203h3 M293 203h3"
    for snapshot <- snapshots, do: assert(html =~ Cards.svg(snapshot))
  end
end
