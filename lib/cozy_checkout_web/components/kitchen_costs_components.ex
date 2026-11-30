defmodule CozyCheckoutWeb.KitchenCostsComponents do
  @moduledoc "Shared navigation for receipt imports, ingredient prices and cost reports."
  use CozyCheckoutWeb, :html
  import CozyCheckoutWeb.BillingComponents, only: [billing_info: 1]

  attr :active, :atom, required: true, values: [:history, :upload, :prices, :reports]

  def costs_header(assigns) do
    assigns =
      assign(assigns, :tabs, [
        {:history, "Podklady a historie", ~p"/admin/kitchen-costs"},
        {:upload, "Načíst ceny z účtenky", ~p"/admin/kitchen-costs/new"},
        {:prices, "Ceny a ruční odhady", ~p"/admin/kitchen-costs/prices"},
        {:reports, "Reporty nákladů", ~p"/admin/kitchen-costs/reports"}
      ])

    ~H"""
    <header class="space-y-4">
      <div class="flex items-center gap-2">
        <h1 class="text-2xl font-bold">Nákupy a ceny surovin</h1>
        <.billing_info id="kitchen-costs-info" label="O kalkulovaných nákladech">
          Kalkulované náklady na suroviny včetně DPH. Nezahrnují práci, energie ani skladové výdeje.
        </.billing_info>
      </div>
      <nav
        id="kitchen-costs-navigation"
        aria-label="Nákupy a ceny"
        class="grid grid-cols-2 gap-1 rounded-xl border border-secondary-200 bg-white p-1 sm:flex sm:flex-wrap"
      >
        <.link
          :for={{key, label, path} <- @tabs}
          navigate={path}
          aria-current={if @active == key, do: "page"}
          class={[
            "flex min-h-11 items-center justify-center rounded-lg px-3 py-2 text-center text-sm transition focus-visible:outline-2 focus-visible:outline-tertiary-500",
            if(@active == key,
              do: "bg-tertiary-100 font-semibold text-tertiary-800",
              else: "text-primary-500 hover:bg-secondary-50"
            )
          ]}
        >
          {label}
        </.link>
      </nav>
    </header>
    """
  end

  attr :chart, :map, required: true
  attr :ingredient, :map, required: true

  def price_chart(assigns) do
    geometry = chart_geometry(assigns.chart.samples)

    samples =
      Enum.map(assigns.chart.samples, fn sample ->
        %{
          date: Calendar.strftime(sample.date, "%d. %m. %Y"),
          purchase:
            chart_money(
              sample.purchase && sample.purchase.unit_price,
              assigns.ingredient.base_unit
            ),
          average: chart_money(sample.average, assigns.ingredient.base_unit),
          details:
            if(sample.purchase,
              do:
                Enum.map_join(sample.purchase.lines, " · ", fn line ->
                  "#{line.merchant}: #{CozyCheckoutWeb.KitchenCostsLive.Helpers.number(line.base_quantity)} #{line.base_unit}, #{CozyCheckoutWeb.KitchenCostsLive.Helpers.money(line.line_total)}"
                end),
              else: ""
            )
        }
      end)

    assigns = assigns |> assign(:geometry, geometry) |> assign(:samples, samples)

    ~H"""
    <section id="ingredient-price-chart" class="space-y-3" aria-label="Vývoj ceny">
      <div class="flex flex-wrap items-center gap-2">
        <h3 class="font-bold">Vývoj ceny</h3>
        <span class="text-sm text-primary-400">Posledních 12 měsíců · Kč / {@ingredient.base_unit}</span>
        <.billing_info id="ingredient-price-chart-info" label="Jak číst graf">
          Nákupní cena je množstevně vážená cena nákupů v daný den.
          Průměr zahrnuje daný den a 89 předchozích dní, i nákupy před začátkem grafu.
          Bez nákupů v tomto okně se čára přeruší; starší ceny a ruční odhady do ní nevstupují.
          Klepnutím na graf zobrazíte podrobnosti.
        </.billing_info>
      </div>
      <p :if={!@geometry.has_data?} class="text-sm text-primary-400">
        Za posledních 12 měsíců nejsou nákupní ceny.
      </p>
      <div
        :if={@geometry.has_data?}
        id={"price-trend-#{@ingredient.id}"}
        phx-hook="IngredientPriceChart"
        data-samples={Jason.encode!(@samples)}
        class="relative"
      >
        <div class="flex flex-wrap gap-4 text-xs text-primary-500" aria-hidden="true">
          <span class="inline-flex items-center gap-2"><span class="h-0.5 w-5 bg-tertiary-600"></span>Nákupní cena</span>
          <span class="inline-flex items-center gap-2"><span class="w-5 border-t-2 border-dashed border-amber-600"></span>Vážený průměr za 90 dní</span>
        </div>
        <svg
          viewBox="0 0 800 280"
          class="block w-full"
          tabindex="0"
          role="img"
          aria-label={"Vývoj ceny #{@ingredient.name}: nákupní ceny a vážený průměr za 90 dní"}
          aria-describedby="ingredient-price-chart-controls"
          data-chart-surface
        >
          <desc>
            Nákupní ceny a množstevně vážený průměr včetně DPH. Podrobnosti vyberete klepnutím nebo šipkami vlevo a vpravo.
          </desc>
          <g :for={tick <- @geometry.ticks}>
            <line
              x1="90"
              x2="780"
              y1={tick.y}
              y2={tick.y}
              class="stroke-secondary-200"
              data-chart-grid
            />
            <text x="80" y={tick.y + 4} text-anchor="end" class="fill-primary-400 text-[12px]">
              {tick.label}
            </text>
          </g>
          <path
            d={@geometry.average_path}
            fill="none"
            class="stroke-amber-600"
            stroke-width="2.5"
            stroke-dasharray="6 4"
            data-average-line
            data-chart-path={@geometry.average_path}
          />
          <path
            d={@geometry.purchase_path}
            fill="none"
            class="stroke-tertiary-600"
            stroke-width="2"
            data-purchase-line
            data-chart-path={@geometry.purchase_path}
          />
          <circle
            :for={point <- @geometry.average_markers}
            cx={point.x}
            cy={point.y}
            r="3"
            class="fill-amber-600"
            data-chart-x={point.x}
          />
          <circle
            :for={point <- @geometry.purchases}
            cx={point.x}
            cy={point.y}
            r="4"
            class="fill-tertiary-600"
            data-chart-x={point.x}
            data-purchase-point
          >
            <title>{point.label}</title>
          </circle>
          <line
            x1="90"
            x2="90"
            y1="16"
            y2="242"
            class="hidden stroke-primary-400"
            stroke-dasharray="3 3"
            data-chart-cursor
          />
          <text x="90" y="268" class="fill-primary-400 text-[12px]">
            {Calendar.strftime(@chart.first, "%d. %m. %Y")}
          </text>
          <text x="780" y="268" text-anchor="end" class="fill-primary-400 text-[12px]" data-chart-end>
            {Calendar.strftime(@chart.last, "%d. %m. %Y")}
          </text>
        </svg>
        <span id="ingredient-price-chart-controls" class="sr-only">Podrobnosti vyberete klepnutím na datum nebo šipkami vlevo a vpravo. Klávesa Escape je skryje.</span>
        <div
          data-chart-tooltip
          hidden
          class="pointer-events-none absolute left-0 top-6 z-10 max-w-full rounded-lg border border-secondary-200 bg-white p-3 text-xs text-primary-500 shadow-lg"
          aria-live="off"
        >
          <p data-chart-date class="font-semibold"></p>
          <p>Nákup: <span data-chart-purchase></span></p>
          <p>Průměr za 90 dní: <span data-chart-average></span></p>
          <p data-chart-details class="mt-1 max-w-80"></p>
        </div>
      </div>
    </section>
    """
  end

  defp chart_money(nil, _unit), do: "—"

  defp chart_money(value, unit),
    do: CozyCheckoutWeb.KitchenCostsLive.Helpers.money(value) <> " / " <> unit

  defp chart_geometry(samples) do
    values =
      Enum.flat_map(samples, fn sample ->
        [sample.average, sample.purchase && sample.purchase.unit_price]
      end)
      |> Enum.reject(&is_nil/1)

    if values == [] do
      %{has_data?: false}
    else
      floats = Enum.map(values, &Decimal.to_float/1)
      low = Enum.min(floats)
      high = Enum.max(floats)
      padding = if high == 0, do: 1.0, else: max((high - low) * 0.1, max(high * 0.05, 0.01))
      bottom = max(0, low - padding)
      top = high + padding
      y = fn value -> 242 - (Decimal.to_float(value) - bottom) / (top - bottom) * 226 end
      intervals = max(length(samples) - 1, 1)

      points =
        Enum.with_index(samples)
        |> Enum.map(fn {sample, index} ->
          %{sample: sample, x: 90 + index / intervals * 690}
        end)

      purchases =
        for point <- points, point.sample.purchase do
          %{
            x: point.x,
            y: y.(point.sample.purchase.unit_price),
            label:
              Calendar.strftime(point.sample.date, "%d. %m. %Y") <>
                " · " <>
                CozyCheckoutWeb.KitchenCostsLive.Helpers.money(point.sample.purchase.unit_price)
          }
        end

      purchase_path =
        purchases
        |> Enum.with_index()
        |> Enum.map_join(" ", fn {p, i} -> "#{if i == 0, do: "M", else: "L"} #{p.x} #{p.y}" end)

      {average, _} =
        Enum.map_reduce(points, false, fn point, connected ->
          if point.sample.average do
            {"#{if connected, do: "L", else: "M"} #{point.x} #{y.(point.sample.average)}", true}
          else
            {"", false}
          end
        end)

      average_markers =
        ([nil | points] ++ [nil])
        |> Enum.chunk_every(3, 1, :discard)
        |> Enum.flat_map(fn [previous, point, following] ->
          if point.sample.average &&
               (is_nil(previous) || is_nil(previous.sample.average)) &&
               (is_nil(following) || is_nil(following.sample.average)),
             do: [%{x: point.x, y: y.(point.sample.average)}],
             else: []
        end)

      ticks =
        for n <- 0..4 do
          value = bottom + (top - bottom) * n / 4

          %{
            y: 242 - n / 4 * 226,
            label:
              CozyCheckoutWeb.CurrencyHelper.format_number(Decimal.from_float(value),
                precision: 2,
                decimal_separator: ","
              )
          }
        end

      %{
        has_data?: true,
        average_markers: average_markers,
        ticks: ticks,
        purchases: purchases,
        purchase_path: purchase_path,
        average_path: Enum.join(average, " ")
      }
    end
  end
end
