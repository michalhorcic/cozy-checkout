defmodule CozyCheckoutWeb.ProductLive.Index do
  use CozyCheckoutWeb, :live_view

  alias CozyCheckout.{Catalog, ProductImages}
  alias CozyCheckout.Catalog.Product

  import CozyCheckoutWeb.FlopComponents

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Process.send_after(self(), :image_progress, 3000)

    {:ok,
     assign(socket, selected: MapSet.new(), missing_confirmation: nil, generation_states: %{})}
  end

  @impl true
  def handle_params(params, _url, socket) do
    if socket.assigns.live_action == :index and not has_active_filter?(params) do
      default_params = %{
        "filters" => %{"1" => %{"field" => "active", "op" => "==", "value" => "true"}}
      }

      {:noreply, push_patch(socket, to: ~p"/admin/products?#{Map.merge(params, default_params)}")}
    else
      # Normalize params: convert indexed maps to arrays for Flop
      normalized_params = normalize_flop_params(params)

      socket =
        case Catalog.list_products_with_flop(normalized_params) do
          {:ok, {products, meta}} ->
            socket
            |> assign(:products, products)
            |> assign(:meta, meta)
            |> assign(:current_params, params)

          {:error, meta} ->
            socket
            |> assign(:products, [])
            |> assign(:meta, meta)
            |> assign(:current_params, params)
        end

      socket =
        socket
        |> assign(:selected, MapSet.new())
        |> assign(:missing_confirmation, nil)
        |> image_states()

      {:noreply, apply_action(socket, socket.assigns.live_action, params)}
    end
  end

  defp has_active_filter?(params) do
    case Map.get(params, "filters") do
      nil ->
        false

      filters when is_map(filters) ->
        Enum.any?(filters, fn {_, filter} -> filter["field"] == "active" end)

      _ ->
        false
    end
  end

  defp apply_action(socket, :edit, %{"id" => id}) do
    socket
    |> assign(:page_title, "Edit Product")
    |> assign(:product, Catalog.get_product!(id))
  end

  defp apply_action(socket, :new, _params) do
    socket
    |> assign(:page_title, "New Product")
    |> assign(:product, %Product{})
  end

  defp apply_action(socket, :index, _params) do
    socket
    |> assign(:page_title, "Products")
    |> assign(:product, nil)
  end

  @impl true
  def handle_info({CozyCheckoutWeb.ProductLive.FormComponent, {:saved, _product}}, socket) do
    # Re-fetch products to show updated data, preserving current filters
    {:noreply,
     push_patch(socket,
       to: build_path_with_params(~p"/admin/products", socket.assigns.current_params)
     )}
  end

  def handle_info(:image_progress, socket) do
    Process.send_after(self(), :image_progress, 3000)

    {:noreply,
     if(Map.has_key?(socket.assigns, :products), do: reload_images(socket), else: socket)}
  end

  defp reload_images(socket) do
    ids = Enum.map(socket.assigns.products, & &1.id)
    # Refresh the export fingerprint as well as media, without changing page selection.
    current = Catalog.list_products_by_ids(ids) |> Map.new(&{&1.id, &1})

    products =
      Enum.flat_map(socket.assigns.products, fn p ->
        case current[p.id] do
          nil -> []
          fresh -> [fresh]
        end
      end)

    selected = MapSet.intersection(socket.assigns.selected, MapSet.new(Map.keys(current)))
    socket |> assign(products: products, selected: selected) |> image_states()
  end

  defp image_states(socket) do
    ids = Enum.map(socket.assigns.products, & &1.id)
    assign(socket, :generation_states, ProductImages.generation_states(ids))
  end

  @impl true
  def handle_event("select-image-product", %{"id" => id}, socket) do
    if Enum.any?(socket.assigns.products, &(&1.id == id)) do
      selected = socket.assigns.selected

      cond do
        MapSet.member?(selected, id) ->
          {:noreply,
           assign(socket, selected: MapSet.delete(selected, id), missing_confirmation: nil)}

        MapSet.size(selected) >= 40 ->
          {:noreply, put_flash(socket, :error, "Vyberte nejvýše 40 produktů pro jednu dávku.")}

        true ->
          {:noreply,
           assign(socket, selected: MapSet.put(selected, id), missing_confirmation: nil)}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_event("prepare-missing-images", _, socket) do
    ids = socket.assigns.selected |> MapSet.to_list() |> ProductImages.missing_candidates()
    {:noreply, assign(socket, :missing_confirmation, ids)}
  end

  def handle_event("confirm-missing-images", _, socket) do
    case socket.assigns.missing_confirmation do
      ids when is_list(ids) and length(ids) in 1..40 ->
        results = ProductImages.enqueue_missing(ids)
        count = Enum.count(results, fn {_, result} -> match?({:ok, _}, result) end)

        {:noreply,
         socket
         |> assign(:missing_confirmation, nil)
         |> put_flash(
           :info,
           "Zařazeno #{count} obrázků. Hotové a běžící přeskočeny; AI musí být zapnuté."
         )
         |> reload_images()}

      _ ->
        {:noreply, assign(socket, :missing_confirmation, nil)}
    end
  end

  def handle_event("toggle_active", %{"id" => id}, socket) do
    product = Catalog.get_product!(id)
    {:ok, _} = Catalog.update_product(product, %{active: !product.active})

    {:noreply,
     push_patch(socket,
       to: build_path_with_params(~p"/admin/products", socket.assigns.current_params)
     )}
  end

  @impl true
  def handle_event("toggle_visible_in_pos", %{"id" => id}, socket) do
    product = Catalog.get_product!(id)
    {:ok, _} = Catalog.update_product(product, %{visible_in_pos: !product.visible_in_pos})

    {:noreply,
     push_patch(socket,
       to: build_path_with_params(~p"/admin/products", socket.assigns.current_params)
     )}
  end

  @impl true
  def handle_event("toggle_track_stock", %{"id" => id}, socket) do
    product = Catalog.get_product!(id)
    {:ok, _} = Catalog.update_product(product, %{track_stock: !product.track_stock})

    {:noreply,
     push_patch(socket,
       to: build_path_with_params(~p"/admin/products", socket.assigns.current_params)
     )}
  end

  @impl true
  def handle_event("delete", %{"id" => id}, socket) do
    product = Catalog.get_product!(id)
    {:ok, _} = Catalog.delete_product(product)

    # Re-fetch products after delete, preserving current filters
    {:noreply,
     push_patch(socket,
       to: build_path_with_params(~p"/admin/products", socket.assigns.current_params)
     )}
  end

  @impl true
  def handle_event("filter", params, socket) do
    # Push patch to update URL with filter params
    {:noreply, push_patch(socket, to: ~p"/admin/products?#{build_filter_params(params)}")}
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

    # Preserve existing params including custom filters
    %{
      "filters" => filters,
      "page" => params["page"],
      "page_size" => params["page_size"],
      "product_name" => params["product_name"],
      "without_image" => params["without_image"]
    }
    |> Enum.reject(fn {_k, v} -> is_nil(v) || v == %{} || v == "" end)
    |> Map.new()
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
        <.link patch={build_path_with_params(~p"/admin/products/new", @current_params)}>
          <.button>
            <.icon name="hero-plus" class="w-5 h-5 mr-2" /> New Product
          </.button>
        </.link>
      </div>

      <div class="bg-white shadow-lg rounded-lg overflow-hidden">
        <!-- Filter Form -->
        <.filter_form meta={@meta} path={~p"/admin/products"} id="products-filter">
          <:filter>
            <.input
              type="text"
              name="product_name"
              label="Product Name"
              placeholder="Search by name"
              value={Map.get(@meta.params, "product_name", "")}
            />
          </:filter>
          <:filter>
            <.input
              type="select"
              name="without_image"
              label="Obrázek"
              options={[{"Všechny", ""}, {"Bez obrázku", "true"}]}
              value={Map.get(@meta.params, "without_image", "")}
            />
          </:filter>
          <:filter>
            <input type="hidden" name="filters[0][field]" value="category_id" />
            <input type="hidden" name="filters[0][op]" value="==" />
            <.input
              type="select"
              name="filters[0][value]"
              label="Category"
              options={[{"All", ""} | Enum.map(Catalog.list_categories(), &{&1.name, &1.id})]}
              value={get_filter_value(@meta, :category_id)}
            />
          </:filter>
          <:filter>
            <input type="hidden" name="filters[1][field]" value="active" />
            <input type="hidden" name="filters[1][op]" value="==" />
            <.input
              type="select"
              name="filters[1][value]"
              label="Status"
              options={[
                {"All", ""},
                {"Active", "true"},
                {"Inactive", "false"}
              ]}
              value={get_filter_value(@meta, :active)}
            />
          </:filter>
        </.filter_form>
        <div class="p-4 space-y-3 border-y border-secondary-200" id="product-image-bulk">
          <p>
            Vybráno: {MapSet.size(@selected)}. Výběr platí pro tuto stránku; změna stránky nebo filtru jej vymaže. Nejvýše 40 produktů na export.
          </p>
          <div class="flex flex-wrap gap-4">
            <.button
              id="prepare-missing-images"
              phx-click="prepare-missing-images"
              disabled={MapSet.size(@selected) == 0}
            >Vygenerovat chybějící obrázky vybraným produktům</.button>
            <.link
              :if={MapSet.size(@selected) > 0}
              href={~p"/admin/product-cards?#{%{ids: Enum.join(@selected, ","), format: "preview"}}"}
              target="_blank"
            >Náhled výběru</.link>
            <.link
              :if={MapSet.size(@selected) > 0}
              href={~p"/admin/product-cards?#{%{ids: Enum.join(@selected, ","), per_page: 4}}"}
            >PDF · 4 na A4</.link>
            <.link
              :if={MapSet.size(@selected) > 0}
              href={~p"/admin/product-cards?#{%{ids: Enum.join(@selected, ","), per_page: 6}}"}
            >PDF · 6 na A4 na šířku</.link>
            <.link
              :if={MapSet.size(@selected) > 0}
              href={
                ~p"/admin/product-cards?#{%{ids: Enum.join(@selected, ","), per_page: 6, format: "preview"}}"
              }
              target="_blank"
            >Náhled · 6 na A4 na šířku</.link>
            <.link
              :if={MapSet.size(@selected) > 0}
              href={~p"/admin/product-cards?#{%{ids: Enum.join(@selected, ","), per_page: 2}}"}
            >PDF · 2 na A4</.link>
          </div>
          <div :if={@missing_confirmation != nil} id="missing-image-confirmation" role="status">
            <p>
              Skutečně chybějící obrázky bez běžícího požadavku: {length(@missing_confirmation)}. Generování může být zpoplatněno.
            </p>
            <.button phx-click="confirm-missing-images" disabled={@missing_confirmation == []}>Potvrdit generování {length(
              @missing_confirmation
            )} obrázků</.button>
          </div>
        </div>
        <!-- Table -->
        <div class="overflow-x-auto">
          <table class="min-w-full divide-y divide-gray-200">
            <thead class="bg-secondary-50">
              <tr>
                <th class="px-6 py-3 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                  Name
                </th>
                <th class="px-6 py-3 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                  Category
                </th>
                <th class="px-6 py-3 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                  Unit Tracking
                </th>
                <th class="px-6 py-3 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                  Description
                </th>
                <th class="px-6 py-3 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                  POS Visible
                </th>
                <th class="px-6 py-3 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                  Track Stock
                </th>
                <th class="px-6 py-3 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                  Status
                </th>
                <th class="px-6 py-3 text-right text-xs font-medium text-primary-400 uppercase tracking-wider">
                  Actions
                </th>
              </tr>
            </thead>
            <tbody class="bg-white divide-y divide-gray-200">
              <%= if @products == [] do %>
                <tr>
                  <td colspan="8" class="px-6 py-12 text-center text-primary-400">
                    No products found.
                  </td>
                </tr>
              <% else %>
                <tr :for={product <- @products} class="hover:bg-secondary-50">
                  <td class="px-6 py-4 whitespace-nowrap text-sm font-medium text-primary-500">
                    <div class="flex items-center gap-3">
                      <input
                        type="checkbox"
                        aria-label={"Vybrat #{product.name}"}
                        checked={MapSet.member?(@selected, product.id)}
                        phx-click="select-image-product"
                        phx-value-id={product.id}
                      />
                      <img
                        :if={product.image}
                        src={
                          ~p"/admin/product-images/#{product.id}/#{product.image.version}/thumbnail"
                        }
                        alt=""
                        class="w-12 h-12 object-contain"
                        loading="lazy"
                      />
                      <div>
                        {product.name}
                        <.link
                          navigate={~p"/admin/products/#{product.id}/image"}
                          class="block text-sm link"
                        >Obrázek a kartička</.link>
                        <span :if={@generation_states[product.id]} class="block text-xs">{CozyCheckoutWeb.ProductLive.Image.state_label(
                          @generation_states[product.id]
                        )}</span>
                        <span
                          :if={ProductImages.reprint?(product, product.image)}
                          class="block text-xs text-amber-800"
                        >Změněno od posledního exportu — přetisknout</span>
                      </div>
                    </div>
                  </td>
                  <td class="px-6 py-4 whitespace-nowrap text-sm text-primary-400">
                    {product.category && product.category.name}
                  </td>
                  <td class="px-6 py-4 whitespace-nowrap text-sm text-primary-400">
                    {product.unit || "—"}
                  </td>
                  <td class="px-6 py-4 text-sm text-primary-400">
                    {product.description}
                  </td>
                  <td class="px-6 py-4 whitespace-nowrap">
                    <.link
                      phx-click={JS.push("toggle_visible_in_pos", value: %{id: product.id})}
                      class={[
                        "text-xs font-semibold px-2 py-1 rounded transition-colors",
                        if(product.visible_in_pos,
                          do: "bg-success-light text-success-dark hover:bg-green-200",
                          else: "bg-secondary-100 text-primary-500 hover:bg-secondary-200"
                        )
                      ]}
                    >
                      {if product.visible_in_pos, do: "In POS", else: "Hidden"}
                    </.link>
                  </td>
                  <td class="px-6 py-4 whitespace-nowrap">
                    <.link
                      phx-click={JS.push("toggle_track_stock", value: %{id: product.id})}
                      class={[
                        "text-xs font-semibold px-2 py-1 rounded transition-colors",
                        if(product.track_stock,
                          do: "bg-success-light text-success-dark hover:bg-green-200",
                          else: "bg-secondary-100 text-primary-500 hover:bg-secondary-200"
                        )
                      ]}
                    >
                      {if product.track_stock, do: "Tracked", else: "Untracked"}
                    </.link>
                  </td>
                  <td class="px-6 py-4 whitespace-nowrap">
                    <span class={[
                      "px-2 inline-flex text-xs leading-5 font-semibold rounded-full",
                      if(product.active,
                        do: "bg-success-light text-success-dark",
                        else: "bg-secondary-100 text-primary-500"
                      )
                    ]}>
                      {if product.active, do: "Active", else: "Inactive"}
                    </span>
                  </td>
                  <td class="px-6 py-4 whitespace-nowrap text-right text-sm font-medium">
                    <.link
                      phx-click={JS.push("toggle_active", value: %{id: product.id})}
                      class={[
                        "mr-4 text-xs font-semibold px-2 py-1 rounded transition-colors",
                        if(product.active,
                          do: "bg-secondary-100 text-primary-500 hover:bg-secondary-200",
                          else: "bg-success-light text-success-dark hover:bg-green-200"
                        )
                      ]}
                    >
                      {if product.active, do: "Deactivate", else: "Activate"}
                    </.link>
                    <.link
                      patch={
                        build_path_with_params(~p"/admin/products/#{product}/edit", @current_params)
                      }
                      class="text-tertiary-600 hover:text-white-900 mr-4"
                    >
                      Edit
                    </.link>
                    <.link
                      phx-click={JS.push("delete", value: %{id: product.id})}
                      data-confirm="Are you sure?"
                      class="text-error hover:text-error-dark"
                    >
                      Delete
                    </.link>
                  </td>
                </tr>
              <% end %>
            </tbody>
          </table>
        </div>
        <!-- Pagination -->
        <.pagination meta={@meta} path={~p"/admin/products"} />
      </div>

      <.modal
        :if={@live_action in [:new, :edit]}
        id="product-modal"
        show
        on_cancel={JS.patch(build_path_with_params(~p"/admin/products", @current_params))}
      >
        <.live_component
          module={CozyCheckoutWeb.ProductLive.FormComponent}
          id={@product.id || :new}
          title={@page_title}
          action={@live_action}
          product={@product}
          patch={build_path_with_params(~p"/admin/products", @current_params)}
        />
      </.modal>
    </div>
    """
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
end
