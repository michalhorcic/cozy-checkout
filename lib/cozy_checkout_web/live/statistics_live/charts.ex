defmodule CozyCheckoutWeb.StatisticsLive.Charts do
  @moduledoc "Accessible sales comparisons rendered from the statistics already loaded by the page."
  use CozyCheckoutWeb, :html

  alias CozyCheckoutWeb.CurrencyHelper

  def category_rows(categories) do
    categories
    |> Enum.map(fn category ->
      %{
        label: category.category_name,
        value: Enum.reduce(category.products, Decimal.new(0), &Decimal.add(&1.total_revenue, &2))
      }
    end)
    |> Enum.sort_by(& &1.value, {:desc, Decimal})
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :description, :string, required: true
  attr :rows, :list, required: true
  attr :money, :boolean, default: true
  attr :color, :string, default: "bg-emerald-500"

  def bars(assigns) do
    maximum =
      assigns.rows
      |> Enum.map(&Decimal.abs(decimal(&1.value)))
      |> Enum.max(Decimal, fn -> Decimal.new(0) end)

    assigns = assign(assigns, maximum: maximum, signed: signed?(assigns.rows))

    ~H"""
    <section
      id={@id}
      class="min-w-0 rounded-xl bg-white p-5 shadow-sm ring-1 ring-secondary-200"
      aria-labelledby={@id <> "-title"}
    >
      <h2 id={@id <> "-title"} class="text-lg font-semibold text-primary-500">{@title}</h2>
      <p class="mt-1 text-sm text-primary-400">{@description}</p>
      <p :if={@rows == []} class="mt-6 rounded-lg bg-secondary-50 p-4 text-sm text-primary-400">
        Pro zvolené filtry nejsou k dispozici žádné prodeje.
      </p>
      <ol :if={@rows != []} class="mt-5 space-y-4">
        <li :for={row <- @rows}>
          <div class="mb-1 flex items-start justify-between gap-3 text-sm">
            <span class="min-w-0 break-words font-medium text-primary-500">{row.label}</span>
            <span class="shrink-0 tabular-nums text-primary-500">{value_label(row.value, @money)}</span>
          </div>
          <div class="relative h-2 overflow-hidden rounded-full bg-secondary-100" aria-hidden="true">
            <div
              class={["absolute inset-y-0 rounded-full", @color]}
              style={bar_style(row.value, @maximum, @signed)}
            >
            </div>
            <span :if={@signed} class="absolute inset-y-0 left-1/2 border-l border-primary-400"></span>
          </div>
        </li>
      </ol>
      <p :if={@signed} class="mt-4 text-xs text-primary-400">
        Nula je uprostřed; záporné hodnoty směřují doleva.
      </p>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :description, :string, required: true
  attr :rows, :list, required: true

  def pie(assigns) do
    total = Enum.reduce(assigns.rows, Decimal.new(0), &Decimal.add(decimal(&1.value), &2))
    slices = pie_slices(assigns.rows, total)

    assigns =
      assign(assigns,
        total: total,
        slices: slices,
        signed: signed?(assigns.rows),
        background: pie_background(slices)
      )

    ~H"""
    <%= if @signed do %>
      <.bars
        id={@id}
        title={@title}
        description={@description <> " Záporné tržby nelze zobrazit jako podíly koláče; přehled proto zobrazuje sloupce se znaménkem."}
        rows={@rows}
      />
    <% else %>
      <section
        id={@id}
        class="min-w-0 rounded-xl bg-white p-5 shadow-sm ring-1 ring-secondary-200"
        aria-labelledby={@id <> "-title"}
      >
        <div class="flex flex-wrap items-start justify-between gap-3">
          <div>
            <h2 id={@id <> "-title"} class="text-lg font-semibold text-primary-500">{@title}</h2>
            <p class="mt-1 text-sm text-primary-400">{@description}</p>
          </div>
          <p :if={@rows != []} class="text-right text-sm text-primary-400">
            Tržby položek celkem
            <span class="mt-1 block text-lg font-semibold tabular-nums text-primary-500">{CurrencyHelper.format_currency(
              @total
            )}</span>
          </p>
        </div>
        <p :if={@rows == []} class="mt-6 rounded-lg bg-secondary-50 p-4 text-sm text-primary-400">
          Pro zvolené filtry nejsou k dispozici žádné prodeje.
        </p>
        <div
          :if={@rows != []}
          class="mt-6 grid items-center gap-8 md:grid-cols-[minmax(0,1fr)_minmax(0,2fr)]"
        >
          <div class="flex flex-col items-center gap-4 py-2">
            <div
              id={@id <> "-pie"}
              class="aspect-square w-64 max-w-full rounded-full bg-secondary-100 shadow-sm ring-8 ring-secondary-50"
              style={@background}
              role="img"
              aria-label={
                if Decimal.equal?(@total, 0),
                  do: "Nulové tržby – koláč nemá žádné výseče",
                  else: "Koláčový graf podílů tržeb kategorií"
              }
              aria-describedby={@id <> "-legend"}
            >
            </div>
            <p :if={Decimal.equal?(@total, 0)} class="text-center text-sm text-primary-400">
              Při nulových tržbách nelze určit procentní podíly.
            </p>
          </div>
          <ul id={@id <> "-legend"} class="divide-y divide-secondary-100">
            <li :for={slice <- @slices} class="flex items-start gap-3 py-3 text-sm">
              <span
                class="mt-1 h-3 w-3 shrink-0 rounded-full"
                style={"background-color: #{slice.color}"}
                aria-hidden="true"
              ></span>
              <span class="min-w-0 flex-1 break-words font-medium text-primary-500">{slice.label}</span>
              <span class="shrink-0 text-right tabular-nums text-primary-500">
                {CurrencyHelper.format_currency(slice.value)}
                <span class="mt-1 block text-xs text-primary-400">{if Decimal.equal?(@total, 0),
                  do: "—",
                  else:
                    CurrencyHelper.format_number(slice.share, precision: 1, decimal_separator: ",") <>
                      " %"}</span>
              </span>
            </li>
          </ul>
        </div>
      </section>
    <% end %>
    """
  end

  defp pie_slices(rows, total) do
    {slices, _} =
      rows
      |> Enum.with_index()
      |> Enum.map_reduce(Decimal.new(0), fn {row, index}, cumulative ->
        value = decimal(row.value)
        next = Decimal.add(cumulative, value)

        share = percentage(value, total)
        finish = percentage(next, total)
        start = percentage(cumulative, total)

        {%{
           label: row.label,
           value: value,
           share: share,
           color: "hsl(#{rem(150 + index * 137, 360)} 65% 43%)",
           start: start,
           finish: finish
         }, next}
      end)

    slices
  end

  defp percentage(value, total) do
    if Decimal.compare(total, 0) == :gt,
      do: Decimal.mult(Decimal.div(value, total), 100),
      else: Decimal.new(0)
  end

  defp pie_background([]), do: nil

  defp pie_background(slices) do
    if Enum.all?(slices, &Decimal.equal?(&1.value, 0)) do
      nil
    else
      stops =
        Enum.map_join(slices, ", ", fn slice ->
          start = slice.start |> Decimal.round(4) |> Decimal.to_string(:normal)
          finish = slice.finish |> Decimal.round(4) |> Decimal.to_string(:normal)
          "#{slice.color} #{start}% #{finish}%"
        end)

      "background: conic-gradient(#{stops})"
    end
  end

  attr :report, :map, required: true

  def timeline(assigns) do
    maximum =
      assigns.report.points
      |> Enum.map(&Decimal.abs(&1.value))
      |> Enum.max(Decimal, fn -> Decimal.new(0) end)

    assigns =
      assign(assigns,
        maximum: maximum,
        signed: signed?(assigns.report.points),
        interval: interval_label(assigns.report.interval)
      )

    ~H"""
    <section
      id="statistics-timeline-chart"
      class="rounded-xl bg-white p-5 shadow-sm ring-1 ring-secondary-200"
      aria-labelledby="statistics-timeline-title"
    >
      <h2 id="statistics-timeline-title" class="text-lg font-semibold text-primary-500">
        Vývoj tržeb objednávek
      </h2>
      <p class="mt-1 text-sm text-primary-400">
        Součet částek objednávek {@interval}, shodný s celkovými tržbami výše.
        Období bez prodeje mají nulovou hodnotu; první a poslední sloupec zahrnují jen zvolená data.
      </p>
      <p class="mt-3 text-xs text-primary-400">
        Měřítko: {CurrencyHelper.format_currency(@maximum)}{if @signed,
          do: " · nula uprostřed, záporné hodnoty pod osou"}
      </p>
      <div
        class="mt-4 overflow-x-auto rounded focus-visible:outline-2 focus-visible:outline-emerald-600"
        tabindex="0"
        role="region"
        aria-label="Vývoj tržeb – posuvný graf"
      >
        <ol class="flex min-w-full gap-2 pb-2">
          <li :for={point <- @report.points} class="min-w-20 flex-1 text-center">
            <div class="relative h-40 border-b border-secondary-200 bg-secondary-50">
              <div
                class="absolute inset-x-1/4 rounded-sm bg-emerald-500"
                style={column_style(point.value, @maximum, @signed)}
                aria-hidden="true"
              >
              </div>
              <span
                :if={@signed}
                class="absolute inset-x-0 top-1/2 border-t border-primary-400"
                aria-hidden="true"
              ></span>
            </div>
            <p class="mt-2 text-xs font-medium tabular-nums text-primary-500">
              {CurrencyHelper.format_currency(point.value)}
            </p>
            <p class="mt-1 text-xs tabular-nums text-primary-400">
              {Calendar.strftime(point.from, "%d. %m. %Y")}
            </p>
            <p :if={point.from != point.to} class="text-xs tabular-nums text-primary-400">
              – {Calendar.strftime(point.to, "%d. %m. %Y")}
            </p>
          </li>
        </ol>
      </div>
    </section>
    """
  end

  defp interval_label("day"), do: "po dnech"
  defp interval_label("week"), do: "po týdnech"
  defp interval_label("month"), do: "po měsících"

  defp column_style(value, maximum, signed) do
    position =
      if signed and Decimal.negative?(value),
        do: "top: 50%",
        else: "bottom: #{if signed, do: 50, else: 0}%"

    position <> "; height: #{scale(value, maximum, signed)}%"
  end

  defp decimal(%Decimal{} = value), do: value
  defp decimal(value), do: Decimal.new(value)

  defp signed?(rows), do: Enum.any?(rows, &Decimal.negative?(decimal(&1.value)))

  defp value_label(value, true), do: CurrencyHelper.format_currency(decimal(value))
  defp value_label(value, false), do: CurrencyHelper.format_number(value)

  defp bar_style(value, maximum, signed) do
    value = decimal(value)

    position =
      cond do
        not signed -> "left: 0"
        Decimal.negative?(value) -> "right: 50%"
        true -> "left: 50%"
      end

    "#{position}; width: #{scale(value, maximum, signed)}%"
  end

  defp scale(value, maximum, signed) do
    if Decimal.equal?(maximum, 0) do
      "0"
    else
      value
      |> Decimal.abs()
      |> Decimal.div(maximum)
      |> Decimal.mult(if signed, do: 50, else: 100)
      |> Decimal.round(2)
      |> Decimal.to_string(:normal)
    end
  end
end
