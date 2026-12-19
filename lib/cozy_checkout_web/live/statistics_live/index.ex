defmodule CozyCheckoutWeb.StatisticsLive.Index do
  use CozyCheckoutWeb, :live_view

  alias CozyCheckout.Sales
  alias CozyCheckoutWeb.StatisticsLive.Charts

  @impl true
  def mount(_params, _session, socket) do
    # Default to last 30 days
    date_to = Date.utc_today()
    date_from = Date.add(date_to, -30)

    socket =
      socket
      |> assign(:date_from, date_from)
      |> assign(:date_to, date_to)
      |> assign(:status_filter, ["paid", "open"])
      |> assign(:service_filter, "all")
      |> assign(:preset, "last_30_days")
      |> load_statistics()

    {:ok, socket}
  end

  @impl true
  def handle_event("apply_preset", %{"preset" => "custom"}, socket) do
    {:noreply, assign(socket, :preset, "custom")}
  end

  def handle_event("apply_preset", %{"preset" => preset}, socket) do
    date_to = Date.utc_today()

    date_from =
      case preset do
        "last_7_days" -> Date.add(date_to, -7)
        "last_30_days" -> Date.add(date_to, -30)
        "last_90_days" -> Date.add(date_to, -90)
        "this_month" -> Date.beginning_of_month(date_to)
        "last_month" -> Date.beginning_of_month(Date.add(date_to, -30))
        "this_year" -> %{date_to | month: 1, day: 1}
        _ -> Date.add(date_to, -30)
      end

    date_to =
      case preset do
        "last_month" -> Date.end_of_month(Date.add(Date.utc_today(), -30))
        _ -> date_to
      end

    socket =
      socket
      |> assign(:date_from, date_from)
      |> assign(:date_to, date_to)
      |> assign(:preset, preset)
      |> load_statistics()

    {:noreply, socket}
  end

  @impl true
  def handle_event("update_dates", %{"date_from" => date_from, "date_to" => date_to}, socket) do
    with {:ok, from} <- Date.from_iso8601(date_from),
         {:ok, to} <- Date.from_iso8601(date_to) do
      socket =
        socket
        |> assign(:date_from, from)
        |> assign(:date_to, to)
        |> assign(:preset, "custom")
        |> load_statistics()

      {:noreply, socket}
    else
      _ ->
        {:noreply, put_flash(socket, :error, "Neplatný formát data")}
    end
  end

  @impl true
  def handle_event("update_status_filter", %{"status" => status_map}, socket) do
    status_filter =
      status_map
      |> Enum.filter(fn {_k, v} -> v == "true" end)
      |> Enum.map(fn {k, _v} -> k end)

    socket =
      socket
      |> assign(:status_filter, status_filter)
      |> load_statistics()

    {:noreply, socket}
  end

  @impl true
  def handle_event("update_service_filter", %{"service_filter" => service_filter}, socket) do
    socket =
      socket
      |> assign(:service_filter, service_filter)
      |> load_statistics()

    {:noreply, socket}
  end

  def handle_event("download_csv", _params, socket) do
    csv = build_product_statistics_csv(socket.assigns.categories_with_products)
    filename = "sales_statistics_#{socket.assigns.date_from}_#{socket.assigns.date_to}.csv"

    {:noreply, push_event(socket, "download_csv", %{content: csv, filename: filename})}
  end

  defp load_statistics(socket) do
    date_from = socket.assigns.date_from
    date_to = socket.assigns.date_to
    status_filter = socket.assigns.status_filter
    service_filter = socket.assigns.service_filter

    # Convert dates to datetime for database queries
    datetime_from = DateTime.new!(date_from, ~T[00:00:00])
    datetime_to = DateTime.new!(date_to, ~T[23:59:59])

    categories_with_products =
      Sales.get_product_statistics(datetime_from, datetime_to, status_filter, service_filter)

    most_popular =
      Sales.get_most_popular_products(
        datetime_from,
        datetime_to,
        status_filter,
        service_filter,
        10
      )

    top_revenue =
      Sales.get_top_revenue_products(
        datetime_from,
        datetime_to,
        status_filter,
        service_filter,
        10
      )

    overall =
      Sales.get_overall_statistics(datetime_from, datetime_to, status_filter, service_filter)

    socket
    |> assign(:categories_with_products, categories_with_products)
    |> assign(:most_popular, most_popular)
    |> assign(:top_revenue, top_revenue)
    |> assign(:overall, overall)
    |> assign(
      :revenue_timeline,
      Sales.get_revenue_timeline(datetime_from, datetime_to, status_filter, service_filter)
    )
  end

  defp status_options do
    [{"paid", "Zaplacené"}, {"open", "Otevřené"}, {"partially_paid", "Částečně zaplacené"}]
  end

  defp service_options do
    [{"Všechny typy", "all"}, {"Pouze běžné", "standard"}, {"Pouze servisní", "service"}]
  end

  defp filter_summary(statuses, service) do
    status =
      if statuses == [],
        do: "Všechny stavy",
        else:
          status_options()
          |> Enum.filter(fn {value, _} -> value in statuses end)
          |> Enum.map_join(", ", &elem(&1, 1))

    type =
      Enum.find_value(service_options(), fn {label, value} -> if value == service, do: label end)

    status <> " · " <> type
  end

  defp format_unit_display(nil, _), do: "—"

  defp format_unit_display(_total_amount, unit) when is_nil(unit), do: "—"

  defp format_unit_display(total_amount, unit) do
    if Decimal.eq?(total_amount, 0) do
      "—"
    else
      # Convert to appropriate unit
      formatted_amount =
        case unit do
          "ml" ->
            # Convert to L if >= 1000ml
            ml = Decimal.to_float(total_amount)

            if ml >= 1000 do
              l = ml / 1000
              "#{CozyCheckoutWeb.CurrencyHelper.format_number(l)} L"
            else
              "#{CozyCheckoutWeb.CurrencyHelper.format_number(ml)} ml"
            end

          "L" ->
            "#{CozyCheckoutWeb.CurrencyHelper.format_number(Decimal.to_float(total_amount))} L"

          "pcs" ->
            "#{CozyCheckoutWeb.CurrencyHelper.format_number(Decimal.to_float(total_amount))} ks"

          _ ->
            "#{CozyCheckoutWeb.CurrencyHelper.format_number(Decimal.to_float(total_amount))} #{unit}"
        end

      formatted_amount
    end
  end

  defp build_product_statistics_csv(categories) do
    header =
      [
        "Category",
        "Product",
        "Quantity sold",
        "Total amount",
        "Unit",
        "Revenue",
        "Order count"
      ]
      |> Enum.map_join(";", &csv_field/1)

    rows =
      for category <- categories, product <- category.products do
        [
          category.category_name,
          product.product_name,
          Integer.to_string(product.total_quantity),
          format_csv_decimal(product.total_amount),
          product.product_unit || "",
          format_csv_decimal(product.total_revenue),
          Integer.to_string(product.order_count)
        ]
        |> Enum.map_join(";", &csv_field/1)
      end

    <<0xEF, 0xBB, 0xBF>> <> Enum.join([header | rows], "\r\n")
  end

  defp csv_field(value) do
    value = to_string(value)
    value = if Regex.match?(~r/^\s*[=+\-@]/u, value), do: "'" <> value, else: value
    "\"" <> String.replace(value, "\"", "\"\"") <> "\""
  end

  defp format_csv_decimal(nil), do: "0"

  defp format_csv_decimal(decimal) do
    decimal
    |> Decimal.to_string(:normal)
    |> String.replace(".", ",")
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-secondary-50">
      <div class="max-w-7xl mx-auto px-4 py-8 sm:px-6 lg:px-8">
        <!-- Header -->
        <div class="mb-8">
          <div class="flex flex-wrap items-center justify-between gap-3">
            <div>
              <div class="flex flex-wrap items-center gap-3">
                <h1 class="text-3xl font-bold text-primary-500">Statistiky prodeje</h1>
                <%= if @service_filter == "service" do %>
                  <span class="px-3 py-1 inline-flex text-sm leading-5 font-semibold rounded-full bg-purple-100 text-purple-800">
                    <.icon name="hero-wrench-screwdriver" class="w-4 h-4 mr-1" />
                    Pouze servisní objednávky
                  </span>
                <% end %>
                <%= if @service_filter == "standard" do %>
                  <span class="px-3 py-1 inline-flex text-sm leading-5 font-semibold rounded-full bg-gray-100 text-gray-800">
                    Pouze běžné objednávky
                  </span>
                <% end %>
              </div>
              <p class="mt-2 text-sm text-primary-400">
                Přehled prodeje produktů za zvolené období
              </p>
            </div>
            <.link
              navigate={~p"/admin"}
              class="px-4 py-2 bg-gray-800 text-white rounded-md hover:bg-gray-700 transition-colors"
            >
              <.icon name="hero-arrow-left" class="w-4 h-4 inline mr-2" /> Zpět na přehled
            </.link>
            <button
              id="download-statistics-csv"
              phx-click="download_csv"
              class="px-4 py-2 bg-emerald-600 text-white rounded-md hover:bg-emerald-700 transition-colors"
            >
              <.icon name="hero-arrow-down-tray" class="w-4 h-4 inline mr-2" /> Stáhnout CSV
            </button>
          </div>
        </div>

        <section
          id="statistics-filters"
          class="mb-6 rounded-xl bg-white p-4 shadow-sm ring-1 ring-secondary-200"
          aria-label="Filtry statistik"
        >
          <form
            id="statistics-period"
            phx-change="apply_preset"
            class="flex flex-wrap items-end gap-3"
          >
            <div class="w-full sm:w-56">
              <.input
                type="select"
                id="statistics-preset"
                name="preset"
                label="Období"
                value={@preset}
                options={[
                  {"Posledních 7 dní", "last_7_days"},
                  {"Posledních 30 dní", "last_30_days"},
                  {"Posledních 90 dní", "last_90_days"},
                  {"Tento měsíc", "this_month"},
                  {"Minulý měsíc", "last_month"},
                  {"Tento rok", "this_year"},
                  {"Vlastní období", "custom"}
                ]}
              />
            </div>
            <p class="pb-3 text-sm tabular-nums text-primary-400">
              {Calendar.strftime(@date_from, "%d. %m. %Y")} – {Calendar.strftime(
                @date_to,
                "%d. %m. %Y"
              )}
            </p>
          </form>
          <details
            id="statistics-more-filters"
            class="mt-2 border-t border-secondary-200 pt-3"
            open={@preset == "custom"}
          >
            <summary class="cursor-pointer rounded text-sm text-primary-500 focus-visible:outline-2 focus-visible:outline-emerald-600">
              <span class="font-semibold">Další filtry a vlastní období</span>
              <span id="statistics-filter-summary" class="ml-2 text-primary-400">{filter_summary(
                @status_filter,
                @service_filter
              )}</span>
            </summary>
            <div class="mt-4 grid gap-5 lg:grid-cols-3">
              <form
                id="statistics-dates"
                phx-submit="update_dates"
                class="flex flex-wrap items-end gap-2"
              >
                <div class="min-w-0 flex-1">
                  <.input
                    type="date"
                    id="statistics-date-from"
                    name="date_from"
                    label="Od"
                    value={@date_from}
                    required
                  />
                </div>
                <div class="min-w-0 flex-1">
                  <.input
                    type="date"
                    id="statistics-date-to"
                    name="date_to"
                    label="Do"
                    value={@date_to}
                    required
                  />
                </div>
                <button
                  type="submit"
                  class="mb-2 rounded-md bg-emerald-600 px-3 py-2 text-sm font-medium text-white hover:bg-emerald-700"
                >Použít</button>
              </form>
              <form id="statistics-status" phx-change="update_status_filter">
                <fieldset class="space-y-2">
                  <legend class="mb-2 text-sm font-semibold text-primary-500">Stav objednávek</legend>
                  <.input
                    :for={{value, label} <- status_options()}
                    type="checkbox"
                    id={"status_" <> value}
                    name={"status[#{value}]"}
                    label={label}
                    checked={value in @status_filter}
                  />
                </fieldset>
              </form>
              <form id="statistics-service" phx-change="update_service_filter">
                <.input
                  type="select"
                  id="statistics-service-select"
                  name="service_filter"
                  label="Typ objednávek"
                  value={@service_filter}
                  options={service_options()}
                />
              </form>
            </div>
          </details>
        </section>

        <!-- Overall Statistics -->
        <div class="grid grid-cols-1 md:grid-cols-2 gap-6 mb-6">
          <div class="bg-white shadow rounded-lg p-6">
            <div class="flex items-center">
              <div class="flex-shrink-0">
                <.icon name="hero-shopping-bag" class="h-8 w-8 text-emerald-600" />
              </div>
              <div class="ml-4">
                <p class="text-sm font-medium text-primary-400">Počet objednávek</p>
                <p class="text-2xl font-semibold text-primary-500">
                  {CozyCheckoutWeb.CurrencyHelper.format_number(@overall.total_orders)}
                </p>
              </div>
            </div>
          </div>

          <div class="bg-white shadow rounded-lg p-6">
            <div class="flex items-center">
              <div class="flex-shrink-0">
                <.icon name="hero-currency-dollar" class="h-8 w-8 text-emerald-600" />
              </div>
              <div class="ml-4">
                <p class="text-sm font-medium text-primary-400">Celkové tržby</p>
                <p class="text-2xl font-semibold text-primary-500">
                  {CozyCheckoutWeb.CurrencyHelper.format_currency(
                    @overall.total_revenue || Decimal.new("0")
                  )}
                </p>
              </div>
            </div>
          </div>
        </div>

        <div id="statistics-charts" class="mb-6 space-y-4">
          <Charts.timeline report={@revenue_timeline} />
          <p class="text-sm text-primary-400">
            Grafy zobrazují prodej položek ve zvolených filtrech podle data vytvoření objednávky.
            Tržby položek se mohou lišit od celkové částky objednávek po slevách a zaokrouhlení.
          </p>
          <Charts.bars
            id="statistics-category-chart"
            title="Tržby podle kategorií"
            description="Součet tržeb položek v každé kategorii, od nejvyšší hodnoty."
            rows={Charts.category_rows(@categories_with_products)}
          />
          <div class="grid grid-cols-1 gap-6 lg:grid-cols-2">
            <Charts.bars
              id="statistics-revenue-chart"
              title="10 produktů s nejvyššími tržbami"
              description="Které produkty přinášejí nejvyšší tržby z položek."
              rows={Enum.map(@top_revenue, &%{label: &1.product_name, value: &1.total_revenue})}
            />
            <Charts.bars
              id="statistics-quantity-chart"
              title="10 nejprodávanějších produktů"
              description="Počet prodaných porcí / kusů, nikoli součet litrů a kusů."
              rows={Enum.map(@most_popular, &%{label: &1.product_name, value: &1.total_quantity})}
              money={false}
              color="bg-sky-500"
            />
          </div>
        </div>

        <!-- Top Products -->
        <div class="grid grid-cols-1 lg:grid-cols-2 gap-6 mb-6">
          <!-- Nejprodávanější produkty -->
          <div class="bg-white shadow rounded-lg overflow-hidden">
            <div class="px-6 py-4 border-b border-secondary-200">
              <h3 class="text-lg font-medium text-primary-500">Nejprodávanější produkty</h3>
              <p class="mt-1 text-sm text-primary-400">Podle počtu prodaných porcí / kusů</p>
            </div>
            <div class="overflow-x-auto">
              <table class="min-w-full divide-y divide-gray-200">
                <thead class="bg-secondary-50">
                  <tr>
                    <th class="px-6 py-3 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                      Produkt
                    </th>
                    <th class="px-6 py-3 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                      Kategorie
                    </th>
                    <th class="px-6 py-3 text-right text-xs font-medium text-primary-400 uppercase tracking-wider">
                      Porce / kusy
                    </th>
                  </tr>
                </thead>
                <tbody class="bg-white divide-y divide-gray-200">
                  <%= for product <- @most_popular do %>
                    <tr>
                      <td class="px-6 py-4 whitespace-nowrap text-sm font-medium text-primary-500">
                        {product.product_name}
                      </td>
                      <td class="px-6 py-4 whitespace-nowrap text-sm text-primary-400">
                        {product.category_name}
                      </td>
                      <td class="px-6 py-4 whitespace-nowrap text-sm text-primary-500 text-right font-medium">
                        {CozyCheckoutWeb.CurrencyHelper.format_number(product.total_quantity)}
                      </td>
                    </tr>
                  <% end %>
                </tbody>
              </table>
            </div>
          </div>

          <!-- Produkty s nejvyššími tržbami -->
          <div class="bg-white shadow rounded-lg overflow-hidden">
            <div class="px-6 py-4 border-b border-secondary-200">
              <h3 class="text-lg font-medium text-primary-500">Produkty s nejvyššími tržbami</h3>
              <p class="mt-1 text-sm text-primary-400">Podle tržeb z položek</p>
            </div>
            <div class="overflow-x-auto">
              <table class="min-w-full divide-y divide-gray-200">
                <thead class="bg-secondary-50">
                  <tr>
                    <th class="px-6 py-3 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                      Produkt
                    </th>
                    <th class="px-6 py-3 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                      Kategorie
                    </th>
                    <th class="px-6 py-3 text-right text-xs font-medium text-primary-400 uppercase tracking-wider">
                      Tržby
                    </th>
                  </tr>
                </thead>
                <tbody class="bg-white divide-y divide-gray-200">
                  <%= for product <- @top_revenue do %>
                    <tr>
                      <td class="px-6 py-4 whitespace-nowrap text-sm font-medium text-primary-500">
                        {product.product_name}
                      </td>
                      <td class="px-6 py-4 whitespace-nowrap text-sm text-primary-400">
                        {product.category_name}
                      </td>
                      <td class="px-6 py-4 whitespace-nowrap text-sm text-primary-500 text-right font-medium">
                        {CozyCheckoutWeb.CurrencyHelper.format_currency(product.total_revenue)}
                      </td>
                    </tr>
                  <% end %>
                </tbody>
              </table>
            </div>
          </div>
        </div>

        <!-- Products by Category -->
        <div class="bg-white shadow rounded-lg overflow-hidden">
          <div class="px-6 py-4 border-b border-secondary-200">
            <h3 class="text-lg font-medium text-primary-500">
              Všechny produkty – podrobnosti prodeje
            </h3>
            <p class="mt-1 text-sm text-primary-400">Rozděleno podle kategorií</p>
          </div>

          <%= for category <- @categories_with_products do %>
            <div class="border-b border-secondary-200 last:border-b-0">
              <div class="px-6 py-3 bg-secondary-50">
                <h4 class="text-sm font-semibold text-primary-500 uppercase tracking-wider">
                  {category.category_name}
                </h4>
              </div>
              <div class="overflow-x-auto">
                <table class="min-w-full divide-y divide-gray-200">
                  <thead class="bg-secondary-50">
                    <tr>
                      <th class="px-6 py-3 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                        Produkt
                      </th>
                      <th class="px-6 py-3 text-right text-xs font-medium text-primary-400 uppercase tracking-wider">
                        Prodáno porcí / kusů
                      </th>
                      <th class="px-6 py-3 text-right text-xs font-medium text-primary-400 uppercase tracking-wider">
                        Celkové množství
                      </th>
                      <th class="px-6 py-3 text-right text-xs font-medium text-primary-400 uppercase tracking-wider">
                        Celkové tržby
                      </th>
                      <th class="px-6 py-3 text-right text-xs font-medium text-primary-400 uppercase tracking-wider">
                        Objednávky
                      </th>
                    </tr>
                  </thead>
                  <tbody class="bg-white divide-y divide-gray-200">
                    <%= for product <- category.products do %>
                      <tr>
                        <td class="px-6 py-4 whitespace-nowrap text-sm font-medium text-primary-500">
                          {product.product_name}
                        </td>
                        <td class="px-6 py-4 whitespace-nowrap text-sm text-primary-500 text-right">
                          {CozyCheckoutWeb.CurrencyHelper.format_number(product.total_quantity)}
                        </td>
                        <td class="px-6 py-4 whitespace-nowrap text-sm text-primary-500 text-right">
                          {format_unit_display(product.total_amount, product.product_unit)}
                        </td>
                        <td class="px-6 py-4 whitespace-nowrap text-sm text-primary-500 text-right font-medium">
                          {CozyCheckoutWeb.CurrencyHelper.format_currency(product.total_revenue)}
                        </td>
                        <td class="px-6 py-4 whitespace-nowrap text-sm text-primary-400 text-right">
                          {CozyCheckoutWeb.CurrencyHelper.format_number(product.order_count)}
                        </td>
                      </tr>
                    <% end %>
                  </tbody>
                </table>
              </div>
            </div>
          <% end %>
        </div>
      </div>
    </div>
    """
  end
end
