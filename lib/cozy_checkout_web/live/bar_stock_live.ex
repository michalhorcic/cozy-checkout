defmodule CozyCheckoutWeb.BarStockLive do
  use CozyCheckoutWeb, :live_view

  import CozyCheckoutWeb.KitchenComponents, only: [searchable_picker: 1]

  alias CozyCheckout.{Catalog, Inventory}
  alias CozyCheckoutWeb.{CurrencyHelper, BarStockReportComponents}

  @impl true
  def mount(_params, _session, socket) do
    today = Date.utc_today()
    default_start_date = Date.add(today, -30) |> Date.to_iso8601()
    default_end_date = Date.to_iso8601(today)

    {:ok,
     socket
     |> assign(:category_id, "")
     |> assign(:category_query, nil)
     |> assign(:category_open, false)
     |> assign(:category_options, [
       %{id: "", name: "Všechny kategorie", hint: ""}
       | Enum.map(Catalog.list_categories(), &%{id: &1.id, name: &1.name, hint: ""})
     ])
     |> assign(:stock_mode, "restock")
     |> assign(:entry_versions, %{})
     |> assign(:product_search, "")
     |> assign(:product_search_results, [])
     |> assign(:selected_product, nil)
     |> assign(:show_product_results, false)
     |> assign(:variance_period, "month")
     |> assign(:variance_basis, "value")
     |> assign(:variance_product_id, "")
     |> assign(:loss_start_date, default_start_date)
     |> assign(:loss_end_date, default_end_date)
     |> assign(:movement_product_id, "")
     |> assign(:movement_search, "")
     |> assign(:movement_type, "")
     |> assign(:movement_start_date, default_start_date)
     |> assign(:movement_end_date, default_end_date)
     |> assign(:movement_page, 1)
     |> load_stock()}
  end

  @impl true
  def handle_params(_params, _url, socket) do
    {:noreply, assign(socket, :page_title, "Barový sklad")}
  end

  @impl true
  def handle_event("stock_mode", %{"mode" => mode}, socket)
      when mode in ["restock", "count", "loss_summary", "movements"] do
    {:noreply, assign(socket, :stock_mode, mode)}
  end

  def handle_event("open_category", _params, socket),
    do: {:noreply, assign(socket, :category_open, true)}

  def handle_event("close_category", _params, socket),
    do: {:noreply, assign(socket, category_open: false, category_query: nil)}

  def handle_event("search_category", %{"category_search" => %{"0" => query}}, socket),
    do: {:noreply, assign(socket, category_query: query, category_open: true)}

  def handle_event("filter_category", %{"id" => id}, socket) do
    if Enum.any?(socket.assigns.category_options, &(&1.id == id)) do
      {:noreply,
       socket
       |> assign(
         category_id: id,
         category_query: nil,
         category_open: false,
         movement_page: 1,
         movement_product_id: "",
         variance_product_id: ""
       )
       |> assign(
         product_search: "",
         product_search_results: [],
         selected_product: nil,
         show_product_results: false
       )
       |> load_stock()}
    else
      {:noreply, socket}
    end
  end

  def handle_event("add_product", %{"bar_stock" => params}, socket) do
    if socket.assigns.selected_product &&
         params["product_id"] == socket.assigns.selected_product.id do
      case Inventory.add_product_to_bar(params["product_id"], params) do
        {:ok, product} ->
          {:noreply,
           socket
           |> put_flash(:info, "#{product.name}: přidáno do barového skladu")
           |> assign(:selected_product, nil)
           |> assign(:product_search, "")
           |> load_stock()}

        {:error, :already_tracked} ->
          {:noreply, put_flash(socket, :error, "Tento produkt už je v barovém skladu")}

        {:error, :invalid_quantity} ->
          {:noreply, put_flash(socket, :error, "Zadej platná nezáporná množství")}

        {:error, _reason} ->
          {:noreply, put_flash(socket, :error, "Produkt se nepodařilo přidat do barového skladu")}
      end
    else
      {:noreply, put_flash(socket, :error, "Nejdřív vyhledej a vyber produkt")}
    end
  end

  def handle_event("search_products", %{"search" => query}, socket) do
    query_lower = String.downcase(String.trim(query))

    results =
      if query_lower == "" do
        []
      else
        socket.assigns.bar_stock_candidates
        |> Enum.filter(fn product ->
          String.contains?(String.downcase(product.name), query_lower) ||
            (product.category &&
               String.contains?(String.downcase(product.category.name), query_lower))
        end)
        |> Enum.take(10)
      end

    {:noreply,
     socket
     |> assign(:product_search, query)
     |> assign(:product_search_results, results)
     |> assign(:selected_product, nil)
     |> assign(:show_product_results, query_lower != "")}
  end

  def handle_event("select_product", %{"id" => product_id}, socket) do
    product = Enum.find(socket.assigns.bar_stock_candidates, &(&1.id == product_id))

    if product do
      {:noreply,
       socket
       |> assign(:selected_product, product)
       |> assign(:product_search, "")
       |> assign(:product_search_results, [])
       |> assign(:show_product_results, false)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("clear_product", _params, socket) do
    {:noreply, assign(socket, :selected_product, nil)}
  end

  def handle_event("clear_product_search", _params, socket) do
    {:noreply,
     socket
     |> assign(:product_search, "")
     |> assign(:product_search_results, [])
     |> assign(:show_product_results, false)}
  end

  def handle_event("restock", %{"product_id" => product_id, "quantity" => quantity}, socket) do
    case Inventory.restock_bar_stock(product_id, quantity) do
      {:ok, _movement} ->
        {:noreply,
         socket
         |> reset_entry(product_id)
         |> put_flash(:info, "Zásoba baru doplněna")
         |> load_stock()}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Zadej platné kladné množství (u kusů celé číslo)")}
    end
  end

  def handle_event("count", %{"product_id" => product_id, "quantity" => quantity}, socket) do
    case Inventory.count_bar_stock(product_id, quantity) do
      {:ok, difference} ->
        item = Enum.find(socket.assigns.bar_stock_items, &(&1.product.id == product_id))

        difference =
          if item.display_unit == "L", do: Decimal.div(difference, 1000), else: difference

        message =
          cond do
            Decimal.compare(difference, 0) == :eq ->
              "Skutečný stav odpovídá evidované zásobě"

            Decimal.compare(difference, 0) == :lt ->
              "Inventura uložena: chybí #{format_quantity(Decimal.abs(difference))} #{display_unit(item.display_unit)}"

            true ->
              "Inventura uložena: přebytek #{format_quantity(difference)} #{display_unit(item.display_unit)}"
          end

        {:noreply,
         socket
         |> reset_entry(product_id)
         |> put_flash(:info, message)
         |> load_stock()}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Zadej platný nezáporný stav (u kusů celé číslo)")}
    end
  end

  def handle_event(
        "update_threshold",
        %{"product_id" => product_id, "threshold" => threshold},
        socket
      ) do
    case Inventory.update_bar_stock_threshold(product_id, threshold) do
      {:ok, _product} ->
        {:noreply,
         socket
         |> put_flash(:info, "Hranice nízké zásoby upravena")
         |> load_stock()}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Zadej platnou nezápornou hranici")}
    end
  end

  def handle_event(
        "log_waste",
        %{"product_id" => product_id, "quantity" => quantity, "reason" => reason},
        socket
      ) do
    case Inventory.record_bar_stock_waste(product_id, quantity, reason) do
      {:ok, _movement} ->
        {:noreply,
         socket
         |> put_flash(:info, "Ztráta zapsána")
         |> load_stock()}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Zadej platné množství a důvod ztráty")}
    end
  end

  def handle_event("untrack_product", %{"product_id" => product_id}, socket) do
    case Inventory.untrack_bar_stock_product(product_id) do
      {:ok, product} ->
        {:noreply,
         socket
         |> put_flash(:info, "#{product.name}: sledování v baru ukončeno")
         |> load_stock()}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Sledování produktu se nepodařilo ukončit")}
    end
  end

  def handle_event("variance_chart_options", params, socket) do
    {:noreply,
     socket
     |> assign(:variance_period, if(params["period"] == "week", do: "week", else: "month"))
     |> assign(:variance_basis, if(params["basis"] == "quantity", do: "quantity", else: "value"))
     |> load_stock()}
  end

  def handle_event("variance_product", %{"id" => id}, socket) do
    if id == "" or Enum.any?(socket.assigns.variance_report.rows, &(&1.product.id == id)) do
      {:noreply, socket |> assign(:variance_product_id, id) |> load_stock()}
    else
      {:noreply, socket}
    end
  end

  def handle_event("variance_movements", %{"id" => id}, socket) do
    case Enum.find(socket.assigns.variance_report.rows, &(&1.product.id == id)) do
      nil ->
        {:noreply, socket}

      _row ->
        {:noreply,
         socket
         |> assign(
           stock_mode: "movements",
           movement_product_id: id,
           movement_search: "",
           movement_type: "",
           movement_page: 1,
           movement_start_date: socket.assigns.loss_start_date,
           movement_end_date: socket.assigns.loss_end_date
         )
         |> load_stock()}
    end
  end

  def handle_event("bar_reference", %{"product_id" => id, "amount" => amount}, socket) do
    with true <- Enum.any?(socket.assigns.variance_report.rows, &(&1.product.id == id)),
         {:ok, _product} <- Inventory.update_bar_reference_amount(id, amount) do
      {:noreply, socket |> put_flash(:info, "Referenční porce uložena") |> load_stock()}
    else
      _ ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Zadej kladnou porci, pro kterou existuje cena v platném ceníku"
         )}
    end
  end

  def handle_event("filter_loss_summary", params, socket) do
    {:noreply,
     socket
     |> assign(:loss_start_date, params["start_date"] || "")
     |> assign(:loss_end_date, params["end_date"] || "")
     |> load_stock()}
  end

  def handle_event("clear_loss_filter", _params, socket) do
    {:noreply,
     socket
     |> assign(:loss_start_date, "")
     |> assign(:loss_end_date, "")
     |> load_stock()}
  end

  def handle_event("filter_movements", params, socket) do
    {:noreply,
     socket
     |> assign(:movement_search, params["search"] || "")
     |> assign(:movement_type, params["movement_type"] || "")
     |> assign(:movement_start_date, params["start_date"] || "")
     |> assign(:movement_end_date, params["end_date"] || "")
     |> assign(:movement_page, 1)
     |> load_stock()}
  end

  def handle_event("clear_movement_filter", _params, socket) do
    {:noreply,
     socket
     |> assign(:movement_product_id, "")
     |> assign(:movement_search, "")
     |> assign(:movement_type, "")
     |> assign(:movement_start_date, "")
     |> assign(:movement_end_date, "")
     |> assign(:movement_page, 1)
     |> load_stock()}
  end

  def handle_event("movements_page", %{"page" => page_str}, socket) do
    {:noreply,
     socket
     |> assign(:movement_page, String.to_integer(page_str))
     |> load_stock()}
  end

  # Remount only the saved entry, leaving other rows and their draft quantities intact.
  defp reset_entry(socket, product_id) do
    assign(
      socket,
      :entry_versions,
      Map.update(socket.assigns.entry_versions, product_id, 1, &(&1 + 1))
    )
  end

  defp load_stock(socket) do
    movement_filters = movement_filters(socket)
    movement_page_size = 50
    movement_total_count = Inventory.count_bar_stock_movements(movement_filters)
    movement_total_pages = movement_total_pages(movement_total_count, movement_page_size)
    movement_page = clamp(socket.assigns[:movement_page] || 1, 1, movement_total_pages)

    socket
    |> assign(
      :bar_stock_items,
      Inventory.list_bar_stock_products(%{category_id: socket.assigns.category_id})
    )
    |> assign(
      :bar_stock_candidates,
      Enum.filter(Inventory.list_bar_stock_candidates(), fn product ->
        socket.assigns.category_id == "" or product.category_id == socket.assigns.category_id
      end)
    )
    |> assign(:movement_page, movement_page)
    |> assign(:movement_total_pages, movement_total_pages)
    |> assign(:movement_total_count, movement_total_count)
    |> assign(
      :recent_movements,
      Inventory.list_recent_bar_stock_movements(movement_filters,
        page: movement_page,
        page_size: movement_page_size
      )
    )
    |> assign(:variance_report, Inventory.get_bar_stock_variance_report(loss_filters(socket)))
    |> assign(:waste_reasons, Inventory.bar_stock_waste_reasons())
  end

  defp loss_filters(socket) do
    %{
      category_id: socket.assigns.category_id,
      period: socket.assigns.variance_period,
      product_id: socket.assigns.variance_product_id
    }
    |> maybe_put_filter(:start_date, parse_filter_date(socket.assigns[:loss_start_date]))
    |> maybe_put_filter(:end_date, parse_filter_date(socket.assigns[:loss_end_date]))
  end

  defp movement_filters(socket) do
    %{category_id: socket.assigns.category_id}
    |> maybe_put_filter(:product_id, socket.assigns.movement_product_id)
    |> maybe_put_filter(:product_search, String.trim(socket.assigns[:movement_search] || ""))
    |> maybe_put_filter(:movement_type, socket.assigns[:movement_type] || "")
    |> maybe_put_filter(:start_date, parse_filter_date(socket.assigns[:movement_start_date]))
    |> maybe_put_filter(:end_date, parse_filter_date(socket.assigns[:movement_end_date]))
  end

  defp movement_total_pages(0, _page_size), do: 1

  defp movement_total_pages(total_count, page_size),
    do: div(total_count + page_size - 1, page_size)

  defp clamp(value, min, max), do: value |> max(min) |> min(max)

  defp maybe_put_filter(filters, _key, nil), do: filters
  defp maybe_put_filter(filters, _key, ""), do: filters
  defp maybe_put_filter(filters, key, value), do: Map.put(filters, key, value)

  defp movement_type_options do
    [
      {"Všechny typy", ""},
      {"Počáteční stav", "opening"},
      {"Příjem", "restock"},
      {"Zápis na účet", "sale"},
      {"Oprava účtu", "sale_reversal"},
      {"Inventura", "count_adjustment"},
      {"Ztráta zapsána", "waste"}
    ]
  end

  defp parse_filter_date(nil), do: nil
  defp parse_filter_date(""), do: nil

  defp parse_filter_date(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      _ -> nil
    end
  end

  defp format_quantity(quantity),
    do: CurrencyHelper.format_number(quantity, precision: 2, decimal_separator: ",")

  defp format_movement_quantity(quantity, product) do
    quantity =
      if product.unit in ["ml", "L", "cl"], do: Decimal.div(quantity, 1000), else: quantity

    sign = if Decimal.compare(quantity, 0) == :gt, do: "+", else: ""
    unit = if product.unit in ["ml", "L", "cl"], do: "L", else: display_unit(product.unit)

    "#{sign}#{CurrencyHelper.format_number(quantity, precision: 3, decimal_separator: ",")} #{unit}"
  end

  defp product_unit(product) do
    if product.unit in ["ml", "L", "cl"], do: "L", else: display_unit(product.unit)
  end

  defp display_unit(unit) when unit in [nil, "pcs"], do: "ks"
  defp display_unit(unit), do: unit

  defp waste_reason("spillage"), do: "Rozlití"
  defp waste_reason("breakage"), do: "Rozbití"
  defp waste_reason("theft"), do: "Krádež"
  defp waste_reason("spoilage"), do: "Zkažení"
  defp waste_reason("expired"), do: "Prošlé zboží"
  defp waste_reason(_reason), do: "Jiné"

  defp movement_notes(%{movement_type: "waste", reason: reason}), do: waste_reason(reason)
  defp movement_notes(movement), do: String.replace(movement.notes || "", " pcs", " ks")

  defp movement_valuation(%{valuation_status: "priced"} = movement) do
    value =
      movement.quantity
      |> Decimal.abs()
      |> Decimal.mult(movement.valuation_price)
      |> Decimal.div(movement.valuation_amount)

    "Potenciální tržba: #{CurrencyHelper.format_currency(value)}; reference #{format_quantity(movement.valuation_amount)} #{if movement.product.unit in ["ml", "L", "cl"], do: "ml", else: "ks"} za #{CurrencyHelper.format_currency(movement.valuation_price)} (uložená cena)"
  end

  defp movement_valuation(%{valuation_status: "unpriced"}),
    do: "Neoceněno – při zápisu chyběla prodejní cena"

  defp movement_valuation(_movement),
    do: "Historický pohyb – ocenění v přehledu je dopočtené, je-li dostupný ceník"

  defp movement_label("opening"), do: "Počáteční stav"
  defp movement_label("restock"), do: "Příjem"
  defp movement_label("sale"), do: "Zápis na účet"
  defp movement_label("sale_reversal"), do: "Oprava účtu"
  defp movement_label("count_adjustment"), do: "Inventura"
  defp movement_label("waste"), do: "Ztráta zapsána"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      content_class="mx-auto w-full max-w-7xl space-y-6"
      main_class="p-0"
      show_header={false}
      flash_info_class="alert-success"
    >
      <div id="bar-stock-workspace" class="min-w-0 px-4 py-6 sm:px-6 lg:px-8">
        <div class="mb-4">
          <.link
            navigate={~p"/admin"}
            class="text-tertiary-600 hover:text-tertiary-800 mb-2 inline-block"
          >
            ← Zpět na přehled
          </.link>
          <div class="flex flex-wrap items-center justify-between gap-3">
            <h1 class="text-3xl font-bold text-primary-500 sm:text-4xl">Barový sklad</h1>
            <.link
              navigate={~p"/admin/stock"}
              class="inline-flex flex-shrink-0 items-center gap-2 rounded-lg bg-emerald-600 px-4 py-2.5 text-sm font-semibold text-white shadow-sm transition-colors hover:bg-emerald-700"
            >
              <.icon name="hero-archive-box" class="h-4 w-4" /> Celkový sklad
            </.link>
          </div>
        </div>

        <.form
          for={to_form(%{"category_id" => @category_id}, as: :bar_category)}
          id="bar-category-filter"
          class="mb-4 max-w-sm"
        >
          <.searchable_picker
            field={to_form(%{"category_id" => @category_id}, as: :bar_category)[:category_id]}
            options={@category_options}
            query={@category_query}
            open={@category_open}
            required={false}
            label="Kategorie produktů"
            prompt="Všechny kategorie"
            count_label="kategorií"
            empty_message="Žádná kategorie nenalezena."
            search_name="category_search"
            search_event="search_category"
            open_event="open_category"
            close_event="close_category"
            select_event="filter_category"
          />
        </.form>

        <nav id="bar-stock-tabs" class="bar-stock-tabs" aria-label="Panely barového skladu">
          <button
            :for={
              {label, mode} <- [
                {"Příjem", "restock"},
                {"Inventura", "count"},
                {"Ztráty a přebytky", "loss_summary"},
                {"Pohyby", "movements"}
              ]
            }
            id={"bar-mode-#{mode}"}
            type="button"
            phx-click="stock_mode"
            phx-value-mode={mode}
            aria-pressed={if @stock_mode == mode, do: "true", else: "false"}
            aria-controls={
              case mode do
                "loss_summary" -> "bar-loss-summary"
                "movements" -> "bar-movements"
                _ -> "bar-stock-items"
              end
            }
          >
            {label}
          </button>
        </nav>

        <section
          :if={@stock_mode in ["restock", "count"]}
          id="bar-stock-items"
          class="mt-4 mb-6"
          aria-labelledby="bar-stock-items-heading"
        >
          <div class="mb-4 flex flex-wrap items-center justify-between gap-2">
            <div>
              <h2 id="bar-stock-items-heading" class="text-xl font-semibold text-gray-900">
                Položky v baru
              </h2>
            </div>
            <span class="rounded-full bg-white px-3 py-1 text-sm font-medium text-gray-600 ring-1 ring-gray-200">
              {length(@bar_stock_items)} položek
            </span>
          </div>
          <p class="mb-3 text-sm text-gray-600">
            {if @stock_mode == "restock",
              do: "Zadej množství, které přidáváš do baru.",
              else: "Zadej skutečné množství v baru, včetně nuly."}
          </p>
          <div class="divide-y divide-gray-200 overflow-hidden rounded-xl border border-gray-200 bg-white">
            <article
              :for={item <- @bar_stock_items}
              id={"bar-stock-item-#{item.product.id}"}
              class="bar-stock-card min-w-0"
            >
              <div class="bar-stock-row">
                <div class="min-w-0">
                  <h3 class="break-words text-sm font-semibold text-gray-900">{item.product.name}</h3>
                  <p class="text-xs text-gray-500">
                    Evidováno:
                    <strong class="text-gray-800">{format_quantity(item.stock)} {display_unit(
                      item.display_unit
                    )}</strong>
                  </p>
                  <p
                    :if={item.status != :in_stock}
                    class={
                      if item.status == :out_of_stock,
                        do: "text-xs font-medium text-rose-700",
                        else: "text-xs font-medium text-amber-800"
                    }
                  >
                    {if item.status == :out_of_stock, do: "Není skladem", else: "Dochází"}
                  </p>
                </div>
                <.form
                  for={%{}}
                  id={"bar-entry-#{item.product.id}-#{@stock_mode}-#{Map.get(@entry_versions, item.product.id, 0)}"}
                  phx-submit={@stock_mode}
                  class="bar-stock-entry"
                >
                  <input type="hidden" name="product_id" value={item.product.id} />
                  <label
                    for={"bar-quantity-#{item.product.id}-#{@stock_mode}-#{Map.get(@entry_versions, item.product.id, 0)}"}
                    class="sr-only"
                  >
                    {if @stock_mode == "restock", do: "Přidat", else: "Skutečný stav"}: {item.product.name} ({display_unit(
                      item.display_unit
                    )})
                  </label>
                  <input
                    id={"bar-quantity-#{item.product.id}-#{@stock_mode}-#{Map.get(@entry_versions, item.product.id, 0)}"}
                    name="quantity"
                    type="number"
                    inputmode="decimal"
                    min={
                      if @stock_mode == "count",
                        do: "0",
                        else: if(item.display_unit == "L", do: "0.01", else: "1")
                    }
                    step={if item.display_unit == "L", do: "0.01", else: "1"}
                    placeholder={display_unit(item.display_unit)}
                    required
                  />
                  <button
                    type="submit"
                    class="bar-stock-primary"
                    phx-disable-with="…"
                    aria-label={"#{if @stock_mode == "restock", do: "Přidat zásobu", else: "Uložit skutečný stav"}: #{item.product.name}"}
                  >
                    {if @stock_mode == "restock", do: "+", else: "Uložit"}
                  </button>
                </.form>
                <button
                  id={"bar-more-#{item.product.id}"}
                  type="button"
                  class="bar-stock-more"
                  aria-label={"Další možnosti: #{item.product.name}"}
                  aria-expanded="false"
                  aria-controls={"bar-options-#{item.product.id}"}
                  phx-click={
                    JS.toggle_attribute({"hidden", ""}, to: "#bar-options-#{item.product.id}")
                    |> JS.toggle_attribute({"aria-expanded", "true", "false"})
                  }
                >
                  Více <.icon name="hero-chevron-down" class="size-3" />
                </button>
              </div>
              <div
                id={"bar-options-#{item.product.id}"}
                class="bar-stock-options"
                aria-labelledby={"bar-more-#{item.product.id}"}
                hidden
              >
                <.form for={%{}} as={:waste} id={"bar-loss-#{item.product.id}"} phx-submit="log_waste">
                  <input type="hidden" name="product_id" value={item.product.id} />
                  <p class="mb-2 text-sm font-semibold text-gray-800">Zapsat ztrátu</p>
                  <div class="bar-stock-loss-fields">
                    <div>
                      <label
                        for={"loss-#{item.product.id}"}
                        class="mb-1 block text-xs font-medium text-gray-600"
                      >Množství ({display_unit(item.display_unit)})</label>
                      <input
                        id={"loss-#{item.product.id}"}
                        aria-label={"Ztracené množství pro #{item.product.name}"}
                        name="quantity"
                        type="number"
                        inputmode="decimal"
                        min="0.01"
                        step="0.01"
                        placeholder="0"
                        required
                      />
                    </div>
                    <div>
                      <label
                        for={"loss-reason-#{item.product.id}"}
                        class="mb-1 block text-xs font-medium text-gray-600"
                      >Důvod</label>
                      <select
                        id={"loss-reason-#{item.product.id}"}
                        aria-label={"Důvod ztráty pro #{item.product.name}"}
                        name="reason"
                        required
                      >
                        <option value="">Vyber důvod</option>
                        <option :for={reason <- @waste_reasons} value={reason}>
                          {waste_reason(reason)}
                        </option>
                      </select>
                    </div>
                    <button
                      type="submit"
                      aria-label={"Zapsat ztrátu pro #{item.product.name}"}
                      phx-disable-with="…"
                      class="bar-stock-secondary"
                    >Zapsat</button>
                  </div>
                </.form>
                <details id={"bar-settings-#{item.product.id}"} class="bar-stock-settings">
                  <summary class="flex min-h-11 cursor-pointer list-none items-center gap-1 text-xs font-medium text-gray-500">
                    Nastavení zásoby <.icon name="hero-chevron-down" class="size-3" />
                  </summary>
                  <div class="bar-stock-settings-panel">
                    <.form
                      for={%{}}
                      as={:threshold}
                      id={"bar-threshold-#{item.product.id}"}
                      phx-submit="update_threshold"
                    >
                      <input type="hidden" name="product_id" value={item.product.id} />
                      <label
                        for={"threshold-#{item.product.id}"}
                        class="mb-1 block text-xs font-medium text-gray-600"
                      >Upozornit pod ({display_unit(item.display_unit)})</label>
                      <div class="flex gap-2">
                        <input
                          id={"threshold-#{item.product.id}"}
                          aria-label={"Hranice nízké zásoby pro #{item.product.name}"}
                          name="threshold"
                          type="number"
                          inputmode="decimal"
                          min="0"
                          step="0.01"
                          value={Decimal.to_string(item.threshold, :normal)}
                          required
                          class="min-w-0 flex-1"
                        />
                        <button
                          type="submit"
                          aria-label={"Uložit hranici pro #{item.product.name}"}
                          phx-disable-with="Ukládám…"
                          class="bar-stock-secondary"
                        >Uložit</button>
                      </div>
                    </.form>
                    <button
                      type="button"
                      phx-click="untrack_product"
                      phx-value-product_id={item.product.id}
                      data-confirm={"Přestat sledovat #{item.product.name} v baru? Aktuální zásoba (#{format_quantity(item.stock)} #{display_unit(item.display_unit)}) se již nebude sledovat. Historie pohybů zůstane zachována."}
                      aria-label={"Přestat sledovat #{item.product.name}"}
                      class="flex min-h-11 items-center gap-2 text-sm font-medium text-gray-500 hover:text-rose-700"
                    >
                      <.icon name="hero-eye-slash" class="size-4" /> Přestat sledovat produkt
                    </button>
                  </div>
                </details>
              </div>
            </article>
          </div>
          <div
            :if={@bar_stock_items == []}
            class="rounded-2xl border border-dashed border-gray-300 bg-white px-5 py-10 text-center"
          >
            <.icon name="hero-archive-box" class="mx-auto mb-3 size-8 text-gray-400" />
            <h3 class="text-base font-semibold text-gray-900">
              {if @category_id == "",
                do: "Barový sklad je prázdný",
                else: "V této kategorii nejsou žádné produkty"}
            </h3>
            <p class="mt-2 text-sm text-gray-500">
              {if @category_id == "",
                do: "Přidej produkt do evidence níže a zadej jeho množství v baru.",
                else: "Vyber jinou kategorii nebo zobraz všechny kategorie."}
            </p>
          </div>
        </section>

        <section :if={@stock_mode == "loss_summary"} id="bar-loss-summary" class="mt-4 mb-6">
          <div class="mb-3 flex flex-wrap items-end justify-between gap-3">
            <h2 class="text-lg font-semibold text-gray-900">
              Přehled ztrát a přebytků
              <span class="font-normal text-gray-500">
                {if @loss_start_date == "" and @loss_end_date == "",
                  do: "(celé období)",
                  else: "(vybrané období)"}
              </span>
            </h2>
            <form
              id="bar-loss-filter"
              phx-change="filter_loss_summary"
              class="bar-stock-filters grid w-full grid-cols-2 items-end gap-2 sm:w-auto sm:grid-cols-3"
            >
              <div>
                <label class="mb-1 block text-xs font-medium text-gray-600" for="loss-start-date">
                  Od
                </label>
                <input
                  id="loss-start-date"
                  type="date"
                  name="start_date"
                  value={@loss_start_date}
                  class="rounded-md border-gray-300 text-sm shadow-sm"
                />
              </div>
              <div>
                <label class="mb-1 block text-xs font-medium text-gray-600" for="loss-end-date">
                  Do
                </label>
                <input
                  id="loss-end-date"
                  type="date"
                  name="end_date"
                  value={@loss_end_date}
                  class="rounded-md border-gray-300 text-sm shadow-sm"
                />
              </div>
              <button
                type="button"
                phx-click="clear_loss_filter"
                class="rounded-md bg-gray-100 px-3 py-2 text-sm font-medium text-gray-700 hover:bg-gray-200"
              >
                Vymazat
              </button>
            </form>
          </div>
          <BarStockReportComponents.overview
            report={@variance_report}
            period={@variance_period}
            basis={@variance_basis}
          />
        </section>

        <section :if={@stock_mode == "movements"} id="bar-movements" class="mt-4 mb-6">
          <h2 class="mb-3 text-lg font-semibold text-gray-900">Historie pohybů</h2>
          <p
            :if={@movement_product_id != ""}
            id="bar-movement-product-filter"
            class="mb-3 text-sm text-blue-700"
          >
            Vybraný produkt: {Enum.find_value(@variance_report.rows, "", fn row ->
              if row.product.id == @movement_product_id, do: row.product.name
            end)}.
            Tlačítkem Vymazat zrušíš i výběr produktu.
          </p>

          <.form
            for={%{}}
            as={:movement_filter}
            id="bar-movement-filter"
            phx-submit="filter_movements"
            class="bar-stock-filters mb-4 grid gap-3 rounded-xl border border-gray-200 bg-white p-4 sm:grid-cols-2 xl:grid-cols-4"
          >
            <div>
              <label for="movement-search" class="mb-1 block text-xs font-medium text-gray-600">
                Produkt
              </label>
              <input
                id="movement-search"
                type="text"
                name="search"
                value={@movement_search}
                placeholder="Hledat podle názvu produktu…"
                class="w-full rounded-md border-gray-300 text-sm shadow-sm"
              />
            </div>
            <div>
              <label for="movement-type" class="mb-1 block text-xs font-medium text-gray-600">
                Typ pohybu
              </label>
              <select
                id="movement-type"
                name="movement_type"
                class="rounded-md border-gray-300 text-sm shadow-sm"
              >
                <%= for {label, value} <- movement_type_options() do %>
                  <option value={value} selected={@movement_type == value}>{label}</option>
                <% end %>
              </select>
            </div>
            <div>
              <label for="movement-start-date" class="mb-1 block text-xs font-medium text-gray-600">
                Od
              </label>
              <input
                id="movement-start-date"
                type="date"
                name="start_date"
                value={@movement_start_date}
                class="rounded-md border-gray-300 text-sm shadow-sm"
              />
            </div>
            <div>
              <label for="movement-end-date" class="mb-1 block text-xs font-medium text-gray-600">
                Do
              </label>
              <input
                id="movement-end-date"
                type="date"
                name="end_date"
                value={@movement_end_date}
                class="rounded-md border-gray-300 text-sm shadow-sm"
              />
            </div>
            <button
              type="submit"
              class="inline-flex items-center gap-2 rounded-lg bg-tertiary-600 px-4 py-2 text-sm font-semibold text-white shadow-sm transition-colors hover:bg-tertiary-700"
            >
              <.icon name="hero-magnifying-glass" class="h-4 w-4" /> Hledat
            </button>
            <button
              type="button"
              phx-click="clear_movement_filter"
              class="rounded-lg bg-gray-100 px-4 py-2 text-sm font-medium text-gray-700 hover:bg-gray-200"
            >
              Vymazat
            </button>
          </.form>

          <div class="bar-stock-history overflow-hidden rounded-xl border border-gray-200">
            <table class="min-w-full divide-y divide-gray-200 text-sm">
              <thead class="bg-gray-50 text-left text-xs font-semibold uppercase text-gray-500">
                <tr>
                  <th class="px-4 py-3">Kdy</th>
                  <th class="px-4 py-3">Produkt</th>
                  <th class="px-4 py-3">Změna</th>
                  <th class="px-4 py-3">Pohyb</th>
                  <th class="px-4 py-3">Podrobnosti</th>
                </tr>
              </thead>
              <tbody class="divide-y divide-gray-200 bg-white">
                <%= for movement <- @recent_movements do %>
                  <tr>
                    <td data-label="Kdy" class="whitespace-nowrap px-4 py-3 text-gray-500">
                      {Calendar.strftime(movement.local_time, "%d.%m. %Y %H:%M")}
                    </td>
                    <td
                      data-label="Produkt"
                      class="whitespace-nowrap px-4 py-3 font-medium text-gray-900"
                    >
                      {movement.product.name}
                    </td>
                    <td data-label="Změna" class="whitespace-nowrap px-4 py-3 font-semibold">
                      {format_movement_quantity(movement.quantity, movement.product)}
                    </td>
                    <td data-label="Pohyb" class="whitespace-nowrap px-4 py-3 text-gray-700">
                      {movement_label(movement.movement_type)}
                    </td>
                    <td data-label="Podrobnosti" class="px-4 py-3 text-gray-500">
                      <%= if order = movement.order_item && movement.order_item.order do %>
                        <%= if String.trim(order.name || "") == "" do %>
                          Účet {order.order_number}
                        <% else %>
                          <span title={"Účet #{order.order_number}"}>{order.name}</span>
                        <% end %>
                      <% else %>
                        {movement_notes(movement)}
                        <p
                          :if={movement.movement_type in ["count_adjustment", "waste"]}
                          class="mt-1 text-xs"
                        >
                          {movement_valuation(movement)}
                        </p>
                      <% end %>
                    </td>
                  </tr>
                <% end %>
                <%= if @recent_movements == [] do %>
                  <tr>
                    <td colspan="5" class="px-4 py-8 text-center text-gray-500">
                      Žádné pohyby barového skladu.
                    </td>
                  </tr>
                <% end %>
              </tbody>
            </table>
          </div>

          <div class="mt-3 flex flex-wrap items-center justify-between gap-3 text-sm text-gray-600">
            <span>
              Strana {@movement_page} z {@movement_total_pages} · Pohybů: {@movement_total_count}
            </span>
            <div class="flex gap-2">
              <button
                type="button"
                phx-click="movements_page"
                phx-value-page={@movement_page - 1}
                disabled={@movement_page <= 1}
                class="rounded-lg bg-gray-100 px-3 py-1.5 font-medium text-gray-700 hover:bg-gray-200 disabled:cursor-not-allowed disabled:opacity-50"
              >
                ← Předchozí
              </button>
              <button
                type="button"
                phx-click="movements_page"
                phx-value-page={@movement_page + 1}
                disabled={@movement_page >= @movement_total_pages}
                class="rounded-lg bg-gray-100 px-3 py-1.5 font-medium text-gray-700 hover:bg-gray-200 disabled:cursor-not-allowed disabled:opacity-50"
              >
                Další →
              </button>
            </div>
          </div>
        </section>
        <details
          id="bar-add-product"
          class="mb-4 rounded-xl border border-gray-200 bg-white p-3"
          phx-mounted={JS.ignore_attributes("open")}
        >
          <summary class="min-h-11 cursor-pointer content-center text-sm font-semibold">
            Přidat nový produkt do evidence
          </summary>
          <h2 class="mb-3 flex items-center gap-2 text-base font-semibold text-gray-900">
            <.icon name="hero-magnifying-glass" class="h-5 w-5 text-gray-400" />
            Přidat produkt do baru
          </h2>
          <form
            id="bar-stock-search-form"
            phx-change="search_products"
            phx-submit={JS.dispatch("blur", to: "#bar-stock-product-search")}
          >
            <div class="relative">
              <input
                aria-label="Vyhledat produkt pro přidání do baru"
                id="bar-stock-product-search"
                type="text"
                name="search"
                value={@product_search}
                placeholder="Hledat produkt…"
                autocomplete="off"
                phx-debounce="300"
                class="block w-full rounded-lg border-gray-300 pr-10 text-sm shadow-sm focus:border-tertiary-500 focus:ring-tertiary-500"
              />
              <%= if @product_search != "" do %>
                <button
                  type="button"
                  phx-click="clear_product_search"
                  aria-label="Vymazat hledání"
                  class="absolute right-3 top-1/2 -translate-y-1/2 text-gray-400 hover:text-gray-600"
                >
                  <.icon name="hero-x-mark" class="h-4 w-4" />
                </button>
              <% end %>
              <%= if @show_product_results do %>
                <div class="absolute z-20 mt-1 max-h-80 w-full overflow-y-auto rounded-xl border border-gray-200 bg-white shadow-xl">
                  <%= if @product_search_results == [] do %>
                    <div class="px-4 py-6 text-center text-sm text-gray-400">
                      Žádné produkty pro "{@product_search}"
                    </div>
                  <% else %>
                    <ul>
                      <%= for product <- @product_search_results do %>
                        <li class="flex items-center justify-between border-b border-gray-100 px-4 py-3 transition-colors last:border-b-0 hover:bg-gray-50">
                          <div class="min-w-0 flex-1">
                            <div class="truncate text-sm font-medium text-gray-900">
                              {product.name}
                            </div>
                            <div class="mt-0.5 flex items-center gap-2">
                              <%= if product.category do %>
                                <span class="text-xs text-gray-400">{product.category.name}</span>
                              <% end %>
                              <span class="rounded bg-tertiary-100 px-1.5 py-0.5 text-xs font-semibold text-tertiary-800">
                                {product_unit(product)}
                              </span>
                            </div>
                          </div>
                          <button
                            type="button"
                            phx-click="select_product"
                            phx-value-id={product.id}
                            class="ml-4 inline-flex flex-shrink-0 items-center gap-1 rounded-lg bg-emerald-100 px-3 py-1.5 text-xs font-semibold text-emerald-800 transition-colors hover:bg-emerald-200"
                          >
                            <.icon name="hero-plus" class="h-3.5 w-3.5" /> Vybrat
                          </button>
                        </li>
                      <% end %>
                    </ul>
                  <% end %>
                </div>
              <% end %>
            </div>
          </form>

          <%= if @selected_product do %>
            <div class="mt-4 flex flex-wrap items-center justify-between gap-3 rounded-lg border border-emerald-200 bg-emerald-50 p-4">
              <div class="flex min-w-0 items-center gap-3">
                <.icon name="hero-check-circle" class="h-5 w-5 flex-shrink-0 text-emerald-600" />
                <div class="min-w-0">
                  <div class="truncate text-sm font-semibold text-gray-900">
                    {@selected_product.name}
                  </div>
                  <div class="text-xs text-gray-500">
                    {@selected_product.category && @selected_product.category.name} · {product_unit(
                      @selected_product
                    )}
                  </div>
                </div>
              </div>
              <button
                type="button"
                phx-click="clear_product"
                class="text-sm font-medium text-gray-500 hover:text-gray-800"
              >
                Změna
              </button>
            </div>

            <.form
              for={%{}}
              as={:bar_stock}
              id="bar-stock-add-form"
              phx-submit="add_product"
              class="mt-5 grid gap-4 border-t border-gray-100 pt-5 md:grid-cols-3 md:items-end"
            >
              <input type="hidden" name="bar_stock[product_id]" value={@selected_product.id} />
              <div>
                <label for="bar-stock-initial" class="mb-1 block text-sm font-medium text-gray-700">Aktuální množství v baru ({product_unit(
                  @selected_product
                )})</label>
                <input
                  id="bar-stock-initial"
                  name="bar_stock[initial_quantity]"
                  type="number"
                  min="0"
                  inputmode="decimal"
                  step="0.01"
                  value="0"
                  required
                  class="block w-full rounded-lg border-gray-300 text-sm shadow-sm focus:border-tertiary-500 focus:ring-tertiary-500"
                />
              </div>
              <div>
                <label for="bar-stock-threshold" class="mb-1 block text-sm font-medium text-gray-700">Upozornit pod ({product_unit(
                  @selected_product
                )})</label>
                <input
                  id="bar-stock-threshold"
                  name="bar_stock[threshold]"
                  type="number"
                  min="0"
                  inputmode="decimal"
                  step="0.01"
                  value="0"
                  required
                  class="block w-full rounded-lg border-gray-300 text-sm shadow-sm focus:border-tertiary-500 focus:ring-tertiary-500"
                />
              </div>
              <div class="flex items-center justify-between gap-3">
                <button
                  type="submit"
                  class="bar-stock-primary w-full justify-center"
                  phx-disable-with="Přidávám…"
                >
                  <.icon name="hero-plus" class="h-4 w-4" /> Přidat do baru
                </button>
              </div>
            </.form>
          <% end %>
        </details>
      </div>
    </Layouts.app>
    """
  end
end
