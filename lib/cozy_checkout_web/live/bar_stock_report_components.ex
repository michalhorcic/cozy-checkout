defmodule CozyCheckoutWeb.BarStockReportComponents do
  use CozyCheckoutWeb, :html
  alias CozyCheckoutWeb.CurrencyHelper

  attr :report, :map, required: true
  attr :period, :string, required: true
  attr :basis, :string, required: true

  def overview(assigns) do
    selected = assigns.report.selected
    quantity? = assigns.basis == "quantity" and not is_nil(selected)
    divisor = if selected && selected.display_unit == "L", do: 1000, else: 1

    assigns =
      assign(assigns,
        quantity?: quantity?,
        divisor: divisor,
        unit: if(quantity?, do: selected.display_unit, else: "Kč"),
        timeline_max: chart_max(assigns.report.timeline, quantity?, divisor),
        ranking_max: chart_max(assigns.report.ranking, false, 1)
      )

    ~H"""
    <div id="bar-variance-report" class="space-y-5">
      <p class="text-sm text-gray-600">
        Ztráty zahrnují inventurní manka a evidované odpisy. Přebytky jsou kladné inventurní rozdíly.
        Kč vyjadřují potenciální tržbu v prodejních cenách včetně DPH, nikoli zisk.
        Podíl ztrát = ztráty / (prodáno + ztráty). Přebytky ztráty nesnižují.
      </p>
      <div id="bar-variance-totals" class="grid gap-3 sm:grid-cols-3">
        <div
          :for={
            {label, value, color} <- [
              {"Ztráty", @report.totals.loss_value, "text-rose-700"},
              {"Přebytky", @report.totals.surplus_value, "text-blue-700"},
              {"Saldo (přebytky − ztráty)", @report.totals.balance_value, "text-gray-900"}
            ]
          }
          class="rounded-xl border border-gray-200 bg-white p-4"
        >
          <p class="text-sm text-gray-600">{label}</p>
          <p :if={@report.totals.unpriced_count > 0} class="text-xs text-amber-800">
            Pouze oceněná část
          </p>
          <p class={["text-xl font-semibold", color]}>{money(value)}</p>
        </div>
      </div>
      <p
        :if={@report.totals.unpriced_count > 0}
        role="status"
        class="rounded-lg bg-amber-50 p-3 text-sm text-amber-900"
      >
        Neoceněno: {@report.totals.unpriced_count} pohybů. Součty a grafy v Kč jsou neúplné;
        množství zahrnuje i tyto rozdíly. Chybějící cena neznamená nulovou hodnotu.
      </p>
      <p :if={@report.totals.recomputed_count > 0} class="text-sm text-gray-600">
        Dopočtené historické ocenění: {@report.totals.recomputed_count} pohybů podle dostupného ceníku
        platného v den pohybu. Tyto starší pohyby nemají uloženou cenovou kopii.
      </p>

      <div class="rounded-xl border border-gray-200 bg-white p-4">
        <h3 class="font-semibold">Vývoj rozdílů zjištěných v období</h3>
        <p class="mt-1 text-xs text-gray-500">
          Datum inventury určuje okamžik zjištění, ne vzniku rozdílu. Období používá UTC.
          Červeně ztráty vlevo od nuly, modře přebytky vpravo. Hodnoty v {@unit}.
        </p>
        <div class="my-3 flex flex-wrap items-end gap-3">
          <form
            id="bar-chart-options"
            phx-change="variance_chart_options"
            class="flex flex-wrap gap-3"
          >
            <label class="text-sm">
              Seskupení
              <select name="period" class="ml-1 rounded border-gray-300 text-sm">
                <option value="week" selected={@period == "week"}>Týdny</option>
                <option value="month" selected={@period == "month"}>Měsíce</option>
              </select>
            </label>
            <label :if={@report.selected} class="text-sm">
              Zobrazení
              <select name="basis" class="ml-1 rounded border-gray-300 text-sm">
                <option value="value" selected={!@quantity?}>Kč</option>
                <option value="quantity" selected={@quantity?}>Množství</option>
              </select>
            </label>
          </form>
          <button
            :if={@report.selected}
            type="button"
            phx-click="variance_product"
            phx-value-id=""
            class="text-sm text-blue-700 underline"
          >
            Všechny produkty
          </button>
          <span :if={@report.selected} class="text-sm font-semibold">{@report.selected.product.name}</span>
          <button
            :if={@report.selected}
            type="button"
            phx-click="variance_movements"
            phx-value-id={@report.selected.product.id}
            class="text-sm text-blue-700 underline"
          >
            Zobrazit související pohyby
          </button>
        </div>
        <div id="bar-variance-timeline" class="max-h-96 space-y-3 overflow-y-auto">
          <.bars
            :for={row <- @report.timeline}
            row={row}
            label={Calendar.strftime(row.date, "%d.%m.%Y")}
            maximum={@timeline_max}
            quantity?={@quantity?}
            divisor={@divisor}
            unit={@unit}
          />
        </div>
        <p :if={@report.timeline == []} class="py-4 text-sm text-gray-500">
          V tomto období nejsou data.
        </p>
      </div>

      <div class="rounded-xl border border-gray-200 bg-white p-4">
        <h3 class="mb-3 font-semibold">Největší rozdíly podle produktů (Kč)</h3>
        <p class="mb-3 text-xs text-gray-500">
          Seřazeno podle součtu ztrát a přebytků. Kliknutím zobrazíš vývoj produktu.
        </p>
        <div id="bar-variance-ranking" class="space-y-3">
          <button
            :for={row <- @report.ranking}
            type="button"
            phx-click="variance_product"
            phx-value-id={row.product.id}
            class="block w-full rounded p-1 text-left hover:bg-gray-50"
          >
            <.bars row={row} label={row.product.name} maximum={@ranking_max} unit="Kč" />
          </button>
          <p :if={@report.ranking == []} class="text-sm text-gray-500">Žádné oceněné rozdíly.</p>
        </div>
      </div>

      <div class="bar-stock-history overflow-x-auto rounded-xl border border-gray-200">
        <table class="min-w-full divide-y divide-gray-200 text-sm">
          <thead class="bg-gray-50 text-left text-xs font-semibold uppercase text-gray-500">
            <tr>
              <th class="p-3">Produkt</th><th class="p-3">Prodáno</th><th class="p-3">Manko</th><th class="p-3">
                Odpisy
              </th><th class="p-3">Ztráty celkem</th><th class="p-3">Přebytky</th><th class="p-3">
                Saldo
              </th><th class="p-3">Podíl ztrát</th>
            </tr>
          </thead>
          <tbody class="divide-y divide-gray-200 bg-white">
            <tr :for={row <- @report.rows} id={"bar-variance-#{row.product.id}"}>
              <td data-label="Produkt" class="p-3 align-top">
                <button
                  type="button"
                  phx-click="variance_product"
                  phx-value-id={row.product.id}
                  class="font-semibold text-blue-700 underline"
                >{row.product.name}</button>
                <p :if={row.unpriced_count > 0} class="text-xs text-amber-800">
                  Neoceněno: {row.unpriced_count} pohybů
                </p>
                <p :if={row.recomputed_count > 0} class="text-xs text-gray-500">
                  Dopočteno: {row.recomputed_count} pohybů
                </p>
                <details :if={row.product.unit in ["ml", "L", "cl"]} class="mt-2 text-xs">
                  <summary class="cursor-pointer">Referenční porce pro ocenění</summary>
                  <p class="my-1">
                    {if row.reference,
                      do: "#{number(row.reference.amount)} ml za #{money(row.reference.price)}",
                      else: "Chybí cena pro zvolenou porci"}
                  </p>
                  <p class="my-1 text-gray-500">
                    Bez nastavení se použije nejmenší porce ceníku. Změna ovlivní nové a dopočtené pohyby; uložené ocenění zůstane stejné.
                  </p>
                  <form
                    id={"bar-reference-#{row.product.id}"}
                    phx-submit="bar_reference"
                    class="flex flex-wrap items-center gap-2"
                  >
                    <input type="hidden" name="product_id" value={row.product.id} />
                    <input
                      aria-label={"Referenční porce v ml pro #{row.product.name}"}
                      name="amount"
                      type="number"
                      min="0.000001"
                      step="any"
                      required
                      value={
                        row.product.bar_reference_amount || (row.reference && row.reference.amount)
                      }
                      class="w-24 rounded border-gray-300 text-sm"
                    />
                    <span>ml</span><button class="rounded bg-gray-100 p-2" type="submit">Uložit</button>
                  </form>
                </details>
              </td>
              <td data-label="Prodáno" class="whitespace-nowrap p-3 align-top">
                {number(row.sold)} {row.display_unit}
              </td>
              <td
                :for={
                  {label, key} <- [
                    {"Manko", :count_loss},
                    {"Odpisy", :waste},
                    {"Ztráty celkem", :loss},
                    {"Přebytky", :surplus},
                    {"Saldo", :balance}
                  ]
                }
                data-label={label}
                class="whitespace-nowrap p-3 align-top"
              >
                <p>{number(row[key])} {row.display_unit}</p>
                <p class={if key == :surplus, do: "text-blue-700", else: "text-gray-600"}>
                  <span :if={row.unpriced_count > 0}>Oceněná část: </span>
                  {money(row[String.to_existing_atom("#{key}_value")])}
                </p>
              </td>
              <td
                data-label="Podíl ztrát"
                class={[
                  "p-3 align-top",
                  Decimal.compare(row.loss_rate, 5) == :gt && "font-semibold text-rose-700"
                ]}
              >
                {number(row.loss_rate)} %
              </td>
            </tr>
            <tr :if={@report.rows == []}>
              <td colspan="8" class="p-5 text-center text-gray-500">
                Pro zvolené filtry nebyly nalezeny žádné produkty.
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end

  attr :row, :map, required: true
  attr :label, :string, required: true
  attr :maximum, :any, required: true
  attr :quantity?, :boolean, default: false
  attr :divisor, :integer, default: 1
  attr :unit, :string, required: true

  def bars(assigns) do
    assigns =
      assign(assigns,
        loss: amount(assigns.row, :loss, assigns.quantity?, assigns.divisor),
        surplus: amount(assigns.row, :surplus, assigns.quantity?, assigns.divisor)
      )

    ~H"""
    <div class="text-xs">
      <div class="mb-1 flex flex-wrap justify-between gap-1">
        <span class="font-medium">{@label}</span><span>Ztráty {number(@loss)} / přebytky {number(
          @surplus
        )} {@unit}</span>
      </div>
      <div class="grid grid-cols-2" aria-hidden="true">
        <div class="flex h-3 justify-end border-r border-gray-400 bg-gray-50">
          <div class="h-3 bg-rose-500" style={"width: #{percent(@loss, @maximum)}%"}></div>
        </div>
        <div class="h-3 bg-gray-50">
          <div class="h-3 bg-blue-500" style={"width: #{percent(@surplus, @maximum)}%"}></div>
        </div>
      </div>
    </div>
    """
  end

  defp amount(row, key, true, divisor), do: Decimal.div(row[key], divisor)
  defp amount(row, key, false, _divisor), do: row[String.to_existing_atom("#{key}_value")]

  defp chart_max(rows, quantity?, divisor),
    do:
      Enum.reduce(rows, Decimal.new(1), fn row, acc ->
        Decimal.max(
          acc,
          Decimal.max(
            amount(row, :loss, quantity?, divisor),
            amount(row, :surplus, quantity?, divisor)
          )
        )
      end)

  defp percent(value, maximum),
    do:
      value
      |> Decimal.div(maximum)
      |> Decimal.mult(100)
      |> Decimal.round(2)
      |> Decimal.to_string(:normal)

  defp money(value), do: CurrencyHelper.format_currency(value)

  defp number(value),
    do: CurrencyHelper.format_number(value, precision: 2, decimal_separator: ",")
end
