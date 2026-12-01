defmodule CozyCheckoutWeb.OrderLive.Index do
  use CozyCheckoutWeb, :live_view

  alias CozyCheckout.Sales

  import CozyCheckoutWeb.FlopComponents

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Phoenix.PubSub.subscribe(CozyCheckout.PubSub, "abra_sync")
    {:ok, socket}
  end

  @impl true
  def handle_params(params, _url, socket) do
    # Normalize params: convert indexed maps to arrays for Flop
    normalized_params = normalize_flop_params(params)

    socket =
      case Sales.list_orders_with_flop(normalized_params) do
        {:ok, {orders, meta}} ->
          socket
          |> assign(:orders, orders)
          |> assign(:meta, meta)

        {:error, meta} ->
          socket
          |> assign(:orders, [])
          |> assign(:meta, meta)
      end

    total_sum = Sales.sum_orders_total(normalized_params)
    raw_filter_values = parse_raw_filter_values(params)

    {:noreply,
     socket
     |> assign(:total_sum, total_sum)
     |> assign(:raw_filter_values, raw_filter_values)
     |> assign(:current_params, params)
     |> apply_action(socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :index, _params) do
    socket
    |> assign(:page_title, "Orders")
  end

  @impl true
  def handle_event("retry_abra_sync", %{"id" => id}, socket) do
    order = Sales.get_order!(id)

    case Sales.retry_abra_sync(order) do
      {:ok, _job} ->
        updated_orders =
          Enum.map(socket.assigns.orders, fn o ->
            if o.id == id, do: %{o | abra_sync_status: nil}, else: o
          end)

        {:noreply,
         socket
         |> assign(:orders, updated_orders)
         |> put_flash(:info, "Sync to Abra queued.")}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Failed to queue Abra sync.")}
    end
  end

  @impl true
  def handle_event("delete", %{"id" => id}, socket) do
    order = Sales.get_order!(id)

    # Prevent deletion of paid orders - they serve as accounting history
    if order.status == "paid" do
      {:noreply,
       put_flash(socket, :error, "Cannot delete paid orders. They serve as accounting history.")}
    else
      {:ok, _} = Sales.delete_order(order)
      # Re-fetch orders after delete
      {:noreply, push_patch(socket, to: ~p"/admin/orders")}
    end
  end

  @impl true
  def handle_event("filter", params, socket) do
    # Push patch to update URL with filter params
    {:noreply, push_patch(socket, to: ~p"/admin/orders?#{build_filter_params(params)}")}
  end

  @impl true
  def handle_info({:abra_sync_updated, order_id}, socket) do
    updated_orders =
      Enum.map(socket.assigns.orders, fn o ->
        if o.id == order_id, do: Sales.get_order!(order_id), else: o
      end)

    {:noreply, assign(socket, :orders, updated_orders)}
  end

  # Helper to build filter params from form
  defp build_filter_params(params) do
    filters =
      case params["filters"] do
        nil ->
          []

        filters_map ->
          filters_map
          |> Enum.map(fn {_idx, filter} ->
            # Only include filters with non-empty values
            if filter["value"] && filter["value"] != "" do
              %{
                "field" => filter["field"],
                "op" => filter["op"] || "==",
                "value" => filter["value"]
              }
            else
              nil
            end
          end)
          |> Enum.reject(&is_nil/1)
          |> Enum.with_index()
          |> Enum.into(%{}, fn {filter, idx} ->
            {to_string(idx), filter}
          end)
      end

    # Preserve existing params
    %{
      "filters" => filters,
      "page" => params["page"],
      "page_size" => params["page_size"]
    }
    |> Enum.reject(fn {_k, v} -> is_nil(v) || v == %{} end)
    |> Map.new()
  end

  # Extracts raw filter values keyed by "field_op" so non-Flop filters (dates, guest_name,
  # payment_method) can repopulate their inputs after a re-render without relying on
  # @meta.flop.filters (which never contains those fields).
  defp parse_raw_filter_values(params) do
    filters = params["filters"] || %{}

    Enum.reduce(filters, %{}, fn {_idx, filter}, acc ->
      field = filter["field"] || ""
      op = filter["op"] || "=="
      value = filter["value"] || ""
      Map.put(acc, "#{field}_#{op}", value)
    end)
  end

  # Convert Phoenix indexed map params (e.g., %{"0" => "value"}) to arrays for Flop
  defp normalize_flop_params(params) do
    params
    |> normalize_array_param("order_by")
    |> normalize_array_param("order_directions")
  end

  defp normalize_array_param(params, key) do
    case Map.get(params, key) do
      # If it's a map with string keys "0", "1", etc., convert to array
      value when is_map(value) ->
        array =
          value
          |> Enum.sort_by(fn {k, _v} -> String.to_integer(k) end)
          |> Enum.map(fn {_k, v} -> v end)

        Map.put(params, key, array)

      # Otherwise, leave it as is
      _ ->
        params
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-7xl mx-auto px-4 py-8">
      <div class="mb-8 flex items-center justify-between">
        <div>
          <.link
            navigate={~p"/admin"}
            class="text-tertiary-600 hover:text-tertiary-800 mb-2 inline-block"
          >
            ← Back to Dashboard
          </.link>
          <h1 class="text-4xl font-bold text-primary-500">{@page_title}</h1>
        </div>
        <.link navigate={~p"/admin/orders/new"}>
          <.button>
            <.icon name="hero-plus" class="w-5 h-5 mr-2" /> New Order
          </.button>
        </.link>
      </div>

      <div class="bg-white shadow-lg rounded-lg overflow-hidden">
        <!-- Filter Form -->
        <.filter_form meta={@meta} path={~p"/admin/orders"} id="orders-filter">
          <:filter>
            <input type="hidden" name="filters[0][field]" value="status" />
            <input type="hidden" name="filters[0][op]" value="==" />
            <.input
              type="select"
              name="filters[0][value]"
              label="Status"
              options={[
                {"All", ""},
                {"Open", "open"},
                {"Paid", "paid"},
                {"Partially Paid", "partially_paid"},
                {"Cancelled", "cancelled"}
              ]}
              value={get_filter_value(@meta, :status)}
            />
          </:filter>
          <:filter>
            <input type="hidden" name="filters[1][field]" value="inserted_at" />
            <input type="hidden" name="filters[1][op]" value=">=" />
            <.input
              type="date"
              name="filters[1][value]"
              label="Date From"
              value={Map.get(@raw_filter_values, "inserted_at_>=", "")}
            />
          </:filter>
          <:filter>
            <input type="hidden" name="filters[2][field]" value="inserted_at" />
            <input type="hidden" name="filters[2][op]" value="<=" />
            <.input
              type="date"
              name="filters[2][value]"
              label="Date To"
              value={Map.get(@raw_filter_values, "inserted_at_<=", "")}
            />
          </:filter>
          <:filter>
            <input type="hidden" name="filters[3][field]" value="order_number" />
            <input type="hidden" name="filters[3][op]" value="ilike_and" />
            <.input
              type="text"
              name="filters[3][value]"
              label="Order Number"
              value={get_filter_value(@meta, :order_number)}
            />
          </:filter>
          <:filter>
            <input type="hidden" name="filters[4][field]" value="name" />
            <input type="hidden" name="filters[4][op]" value="ilike_and" />
            <.input
              type="text"
              name="filters[4][value]"
              label="Order Name"
              value={get_filter_value(@meta, :name)}
            />
          </:filter>
          <:filter>
            <input type="hidden" name="filters[5][field]" value="guest_name" />
            <input type="hidden" name="filters[5][op]" value="ilike_and" />
            <.input
              type="text"
              name="filters[5][value]"
              label="Guest Name"
              value={Map.get(@raw_filter_values, "guest_name_ilike_and", "")}
            />
          </:filter>
          <:filter>
            <input type="hidden" name="filters[6][field]" value="payment_method" />
            <input type="hidden" name="filters[6][op]" value="==" />
            <.input
              type="select"
              name="filters[6][value]"
              label="Payment Method"
              options={[
                {"All", ""},
                {"Cash", "cash"},
                {"QR Code", "qr_code"}
              ]}
              value={Map.get(@raw_filter_values, "payment_method_==", "")}
            />
          </:filter>
        </.filter_form>
        <!-- Table -->
        <div class="overflow-x-auto">
          <table class="min-w-full divide-y divide-gray-200">
            <thead class="bg-secondary-50">
              <tr>
                <th class="px-6 py-3 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                  Order #
                </th>
                <th class="px-6 py-3 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                  Guest / Name
                </th>
                <th class="px-6 py-3 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                  Total
                </th>
                <.sortable_header
                  meta={@meta}
                  field={:status}
                  path={~p"/admin/orders"}
                  raw_params={@current_params}
                >
                  Status
                </.sortable_header>
                <.sortable_header
                  meta={@meta}
                  field={:inserted_at}
                  path={~p"/admin/orders"}
                  raw_params={@current_params}
                >
                  Date
                </.sortable_header>
                <th class="px-6 py-3 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                  Abra
                </th>
                <th class="px-6 py-3 text-right text-xs font-medium text-primary-400 uppercase tracking-wider">
                  Actions
                </th>
              </tr>
            </thead>
            <tbody class="bg-white divide-y divide-gray-200">
              <%= if @orders == [] do %>
                <tr>
                  <td colspan="7" class="px-6 py-12 text-center text-primary-400">
                    No orders found.
                  </td>
                </tr>
              <% else %>
                <tr :for={order <- @orders} class="hover:bg-secondary-50">
                  <td class="px-6 py-4 whitespace-nowrap text-sm font-medium text-primary-500">
                    {order.order_number}
                  </td>
                  <td class="px-6 py-4 text-sm text-primary-400">
                    <%= if order.booking_id do %>
                      {if order.guest, do: order.guest.name, else: "Unknown"}
                    <% else %>
                      <span class="flex items-center gap-2">
                        <span class="px-2 inline-flex text-xs leading-5 font-semibold rounded-full bg-info-light text-info-dark">
                          Standalone
                        </span>
                        <span class="font-medium text-primary-500">{order.name}</span>
                      </span>
                    <% end %>
                  </td>
                  <td class="px-6 py-4 whitespace-nowrap text-sm text-primary-500">
                    {format_currency(order.total_amount)}
                  </td>
                  <td class="px-6 py-4 whitespace-nowrap">
                    <span class={[
                      "px-2 inline-flex text-xs leading-5 font-semibold rounded-full",
                      case order.status do
                        "paid" -> "bg-success-light text-success-dark"
                        "partially_paid" -> "bg-warning-light text-warning-dark"
                        "open" -> "bg-tertiary-100 text-tertiary-800"
                        "cancelled" -> "bg-error-light text-error-dark"
                        _ -> "bg-secondary-100 text-primary-500"
                      end
                    ]}>
                      {String.replace(order.status, "_", " ") |> String.capitalize()}
                    </span>
                  </td>
                  <td class="px-6 py-4 whitespace-nowrap text-sm text-primary-400">
                    {Calendar.strftime(order.inserted_at, "%d.%m. %Y %H:%M")}
                  </td>
                  <td class="px-6 py-4 whitespace-nowrap text-sm">
                    <div class="flex flex-col gap-1">
                      <%= cond do %>
                        <% order.abra_sync_status == "synced" -> %>
                          <span class="px-2 inline-flex items-center gap-1 text-xs font-semibold rounded-full bg-green-100 text-green-800">
                            <.icon name="hero-check-circle" class="w-3 h-3" /> Synced
                          </span>
                        <% order.abra_sync_status == "failed" -> %>
                          <span class="px-2 inline-flex items-center gap-1 text-xs font-semibold rounded-full bg-red-100 text-red-800">
                            <.icon name="hero-x-circle" class="w-3 h-3" /> Failed
                          </span>
                        <% order.status == "paid" -> %>
                          <span class="px-2 inline-flex items-center gap-1 text-xs font-semibold rounded-full bg-amber-100 text-amber-800">
                            <.icon name="hero-clock" class="w-3 h-3" /> Pending
                          </span>
                        <% true -> %>
                          <span class="text-primary-300">—</span>
                      <% end %>
                      <%= if order.status == "paid" and order.abra_sync_status != "synced" do %>
                        <button
                          phx-click="retry_abra_sync"
                          phx-value-id={order.id}
                          class="px-2 py-0.5 inline-flex items-center gap-1 text-xs font-medium rounded bg-amber-50 hover:bg-amber-100 text-amber-700 border border-amber-200 transition-colors"
                        >
                          <.icon name="hero-arrow-path" class="w-3 h-3" /> Sync
                        </button>
                      <% end %>
                    </div>
                  </td>
                  <td class="px-6 py-4 whitespace-nowrap text-right text-sm font-medium">
                    <.link
                      navigate={~p"/admin/orders/#{order}"}
                      class="text-tertiary-600 hover:text-blue-900 mr-4"
                    >
                      View
                    </.link>
                    <%= if order.status != "paid" do %>
                      <.link
                        phx-click={JS.push("delete", value: %{id: order.id})}
                        data-confirm="Are you sure?"
                        class="text-error hover:text-error-dark"
                      >
                        Delete
                      </.link>
                    <% else %>
                      <span
                        class="text-primary-300 italic text-xs"
                        title="Paid orders cannot be deleted"
                      >
                        <.icon name="hero-lock-closed" class="w-4 h-4 inline" /> Locked
                      </span>
                    <% end %>
                  </td>
                </tr>
              <% end %>
            </tbody>
          </table>
        </div>
        <!-- Summary Bar -->
        <div class="px-6 py-3 bg-secondary-50 border-t border-gray-200 flex items-center justify-between">
          <span class="text-sm text-primary-400">
            {if @meta.total_count,
              do: "#{@meta.total_count} orders",
              else: "#{length(@orders)} orders"}
          </span>
          <div class="flex items-center gap-2">
            <span class="text-sm font-medium text-primary-400">Total (all filtered):</span>
            <span class="text-base font-bold text-primary-600">{format_currency(@total_sum)}</span>
          </div>
        </div>
        <!-- Pagination -->
        <.pagination meta={@meta} path={~p"/admin/orders"} raw_params={@current_params} />
      </div>
    </div>
    """
  end
end
