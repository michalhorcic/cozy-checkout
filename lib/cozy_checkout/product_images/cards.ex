defmodule CozyCheckout.ProductImages.Chrome do
  @moduledoc false
  use ChromicPDF.Supervisor
end

defmodule CozyCheckout.ProductImages.Cards do
  @moduledoc "One self-contained 100 × 140 mm SVG template, also embedded verbatim in A4 PDFs."
  @version "jd-card-1"
  @external_resource "priv/static/fonts/inter/inter-latin-wght-normal.woff2"
  @latin Base.encode64(File.read!("priv/static/fonts/inter/inter-latin-wght-normal.woff2"))
  @external_resource "priv/static/fonts/inter/inter-latin-ext-wght-normal.woff2"
  @extended Base.encode64(File.read!("priv/static/fonts/inter/inter-latin-ext-wght-normal.woff2"))
  def version, do: @version

  def svg(snapshot) do
    lines = wrap(snapshot.name)
    size = min(40, 300 / max(length(lines), 1) / 1.25)

    name =
      lines
      |> Enum.with_index()
      |> Enum.map_join(fn {line, i} ->
        ~s(<tspan x="500" y="#{960 + i * size * 1.25}">#{escape(line)}</tspan>)
      end)

    image =
      if snapshot.bytes do
        ~s(<image x="100" y="220" width="800" height="650" preserveAspectRatio="xMidYMid meet" href="data:#{snapshot.mime};base64,#{Base.encode64(snapshot.bytes)}"/>)
      else
        ~s(<g fill="none" stroke="#788178" stroke-width="12"><circle cx="450" cy="540" r="100"/><circle cx="550" cy="540" r="100"/><path d="M350 700h300"/></g>)
      end

    """
    <svg xmlns="http://www.w3.org/2000/svg" width="100mm" height="140mm" viewBox="0 0 1000 1400" role="img" aria-label="#{escape(snapshot.name)}">
    <style>@font-face{font-family:Card;src:url(data:font/woff2;base64,#{@latin}) format('woff2');font-weight:100 900;unicode-range:U+0000-00FF,U+2000-206F}
    @font-face{font-family:Card;src:url(data:font/woff2;base64,#{@extended}) format('woff2');font-weight:100 900;unicode-range:U+0100-024F,U+0300-036F}
    text{font-family:Card,'DejaVu Sans',sans-serif;fill:#26352D;text-anchor:middle}</style>
    <rect width="1000" height="1400" fill="#F6F1E7"/>
    <rect x="35" y="35" width="930" height="1330" rx="12" fill="none" stroke="#B8B5A9" stroke-width="2"/>
    <text x="500" y="113" font-size="28" font-weight="600">Jindřichův dům</text>
    <text x="500" y="163" font-size="25" letter-spacing="3">samoobslužný bar</text>
    #{image}
    <text font-size="#{size}" font-weight="700">#{name}</text>
    <path d="M160 1290h680" stroke="#B8B5A9" stroke-width="2"/>
    <text x="500" y="1330" font-size="28">V tabletu vyber tuto položku</text>
    </svg>
    """
  end

  def html(snapshots, per_page \\ 4) when per_page in [2, 4, 6] do
    layout = layout(per_page)

    pages =
      snapshots
      |> Enum.chunk_every(per_page)
      |> Enum.map_join(fn page ->
        cards =
          page
          |> Enum.with_index()
          |> Enum.map_join(fn {s, i} ->
            x = layout.left + rem(i, layout.columns) * layout.card_width
            y = layout.top + div(i, layout.columns) * layout.card_height

            ~s(<div class="card" style="left:#{x}mm;top:#{y}mm">#{svg(s)}</div>)
          end)

        ~s(<section class="page">#{crop_marks(per_page)}#{cards}</section>)
      end)

    """
    <!doctype html><html lang="cs"><head><meta charset="utf-8"><title>Produktové kartičky</title>
    <style>@page{size:A4 #{layout.orientation};margin:0}*{box-sizing:border-box}html,body{margin:0;padding:0}.page{width:#{layout.width}mm;height:#{layout.height}mm;position:relative;break-after:page}.page:last-child{break-after:auto}@media print{.notice{display:none}}.card{position:absolute;width:#{layout.card_width}mm;height:#{layout.card_height}mm}.card svg{display:block;width:100%;height:100%}</style></head><body>#{pages}</body></html>
    """
  end

  def pdf(snapshots, per_page \\ 4) do
    # One independent renderer with a single session. It shares no queue/profile with billing.
    case CozyCheckout.Billing.PdfBrowser.print_on(
           CozyCheckout.ProductImages.PdfBrowser,
           {:html, html(snapshots, per_page)},
           print_to_pdf: %{printBackground: true, preferCSSPageSize: true}
         ) do
      {:ok, encoded} ->
        case Base.decode64(encoded) do
          {:ok, bytes} -> {:ok, bytes}
          _ -> {:error, "Prohlížeč nevrátil platné PDF."}
        end

      _ ->
        {:error, "PDF nelze vytvořit. Zkontrolujte Chromium a CHROME_EXECUTABLE."}
    end
  rescue
    _ -> {:error, "PDF nelze vytvořit. Zkontrolujte Chromium a CHROME_EXECUTABLE."}
  catch
    :exit, _ -> {:error, "PDF překročilo časový limit. Zkuste menší výběr."}
  end

  defp layout(6) do
    %{
      orientation: "landscape",
      width: 297,
      height: 210,
      columns: 3,
      card_width: 70,
      card_height: 98,
      left: 43.5,
      top: 7
    }
  end

  defp layout(per_page) do
    %{
      orientation: "portrait",
      width: 210,
      height: 297,
      columns: div(per_page, 2),
      card_width: 100,
      card_height: 140,
      left: if(per_page == 4, do: 5, else: 55),
      top: 8.5
    }
  end

  defp crop_marks(per_page) do
    layout = layout(per_page)
    xs = for i <- 0..layout.columns, do: layout.left + i * layout.card_width
    ys = for i <- 0..2, do: layout.top + i * layout.card_height

    lines =
      Enum.map_join(xs, fn x ->
        ~s(<path d="M#{x} 3v3 M#{x} #{layout.height - 6}v3"/>)
      end) <>
        Enum.map_join(ys, fn y ->
          ~s(<path d="M1 #{y}h3 M#{layout.width - 4} #{y}h3"/>)
        end)

    ~s(<svg xmlns="http://www.w3.org/2000/svg" width="#{layout.width}mm" height="#{layout.height}mm" viewBox="0 0 #{layout.width} #{layout.height}" style="position:absolute;inset:0" fill="none" stroke="#788178" stroke-width="0.15">#{lines}</svg>)
  end

  # Bounded by physical space, never removes characters (including unbroken names).
  defp wrap(name), do: wrap_graphemes(String.graphemes(name))
  defp wrap_graphemes([]), do: []
  defp wrap_graphemes(chars) when length(chars) <= 20, do: [Enum.join(chars)]

  defp wrap_graphemes(chars) do
    prefix = Enum.take(chars, 20)

    boundary =
      prefix
      |> Enum.with_index()
      |> Enum.filter(fn {c, _} -> String.trim(c) == "" end)
      |> List.last()

    count =
      case boundary do
        {_, i} when i > 0 -> i + 1
        _ -> 20
      end

    {line, rest} = Enum.split(chars, count)
    [Enum.join(line) | wrap_graphemes(rest)]
  end

  defp escape(s), do: s |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
