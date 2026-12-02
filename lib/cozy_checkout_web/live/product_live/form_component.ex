defmodule CozyCheckoutWeb.ProductLive.FormComponent do
  use CozyCheckoutWeb, :live_component

  alias CozyCheckout.Catalog

  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <.header>
        {@title}
      </.header>

      <.form
        for={@form}
        id="product-form"
        phx-target={@myself}
        phx-change="validate"
        phx-submit="save"
      >
        <.input field={@form[:name]} type="text" label="Name" required />

        <.input
          field={@form[:category_id]}
          type="select"
          label="Category"
          prompt="Select a category"
          options={Enum.map(@categories, &{&1.name, &1.id})}
        />

        <.input field={@form[:description]} type="textarea" label="Description" />
        <section class="my-6 rounded-lg border border-secondary-200 p-4 space-y-3">
          <h2 class="text-lg font-semibold">Obrázek a kartička</h2>
          <.input
            field={@form[:image_description]}
            type="textarea"
            label="Popis pro obrázek"
            maxlength="2000"
          />
          <p class="text-sm">Název a upřesnění určují motiv. Uložení produktu obrázek negeneruje.</p>
          <img
            :if={@product.id && @product.image}
            src={~p"/admin/product-images/#{@product.id}/#{@product.image.version}/thumbnail"}
            alt={@product.name}
            class="h-24 w-24 rounded-lg object-contain bg-[#F6F1E7]"
          />
          <div :if={@product.id} class="flex flex-wrap gap-4 text-sm">
            <.link href={~p"/admin/products/#{@product.id}/card/preview"} target="_blank">Náhled uložené kartičky</.link>
            <.link href={~p"/admin/products/#{@product.id}/card/pdf"}>Stáhnout PDF</.link>
            <.link href={~p"/admin/products/#{@product.id}/card/svg"}>Stáhnout SVG</.link>
          </div>
          <.link :if={@product.id} navigate={~p"/admin/products/#{@product.id}/image"} class="link">Spravovat obrázek a tisk kartičky (nejprve uložte změny)</.link>
          <p :if={!@product.id} class="text-sm">
            Po uložení produktu můžete nahrát či vygenerovat obrázek a stáhnout kartičku.
          </p>
        </section>

        <.input
          field={@form[:unit]}
          type="select"
          label="Unit (for accounting tracking)"
          prompt="No tracking"
          options={[{"Milliliters (ml)", "ml"}, {"Liters (L)", "L"}, {"Pieces", "pcs"}]}
        />

        <div>
          <.input
            field={@form[:default_unit_amounts]}
            type="text"
            label="Default Unit Amounts (optional)"
            placeholder="e.g., [300, 500, 1000] for preset portions"
            phx-debounce="500"
          />
          <p class="mt-1 text-sm text-primary-400">
            Enter preset portion sizes as a JSON array (e.g., [300, 500, 1000] for 300ml, 500ml, 1000ml). Leave empty to allow free-form entry when ordering.
          </p>
        </div>

        <div>
          <.input
            field={@form[:low_stock_threshold]}
            type="number"
            label="Low Stock Threshold"
            placeholder="0"
            min="0"
            step="1"
          />
          <p class="mt-1 text-sm text-primary-400">
            Set the minimum stock quantity before showing a low stock alert. Set to 0 to disable alerts.
          </p>
        </div>

        <.input field={@form[:active]} type="checkbox" label="Active" />
        <.input field={@form[:visible_in_pos]} type="checkbox" label="Visible in POS" />
        <.input field={@form[:track_stock]} type="checkbox" label="Track stock" />

        <div class="mt-6 flex items-center justify-end gap-x-6">
          <.button type="submit" phx-disable-with="Saving...">Save Product</.button>
        </div>
      </.form>
    </div>
    """
  end

  @impl true
  def update(%{product: product} = assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign(:categories, Catalog.list_categories())
     |> assign_new(:form, fn ->
       to_form(Catalog.change_product(product))
     end)}
  end

  @impl true
  def handle_event("validate", %{"product" => product_params}, socket) do
    changeset = Catalog.change_product(socket.assigns.product, product_params)
    {:noreply, assign(socket, form: to_form(changeset, action: :validate))}
  end

  def handle_event("save", %{"product" => product_params}, socket) do
    save_product(socket, socket.assigns.action, product_params)
  end

  defp save_product(socket, :edit, product_params) do
    case Catalog.update_product(socket.assigns.product, product_params) do
      {:ok, product} ->
        notify_parent({:saved, product})

        {:noreply,
         socket
         |> put_flash(:info, "Product updated successfully")
         |> push_patch(to: socket.assigns.patch)}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  defp save_product(socket, :new, product_params) do
    case Catalog.create_product(product_params) do
      {:ok, product} ->
        notify_parent({:saved, product})

        {:noreply,
         socket
         |> put_flash(:info, "Product created successfully")
         |> push_patch(to: socket.assigns.patch)}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  defp notify_parent(msg), do: send(self(), {__MODULE__, msg})
end
