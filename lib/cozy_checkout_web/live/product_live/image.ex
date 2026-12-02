defmodule CozyCheckoutWeb.ProductLive.Image do
  use CozyCheckoutWeb, :live_view
  alias CozyCheckout.{Catalog, ProductImages}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    if connected?(socket), do: Process.send_after(self(), :refresh_image, 2000)

    {:ok,
     socket
     |> assign(:product_id, id)
     |> assign(:page_title, "Obrázek a kartička")
     |> allow_upload(:image,
       accept: ~w(.png .jpg .jpeg .webp),
       max_entries: 1,
       max_file_size: ProductImages.Media.max_bytes()
     )
     |> refresh()}
  end

  defp refresh(socket) do
    product = Catalog.get_product!(socket.assigns.product_id)

    socket
    |> assign(:product, product)
    |> assign(:image, product.image)
    |> assign(:generation, ProductImages.status(product.id))
    |> assign(:enabled, ProductImages.enabled?())
  end

  @impl true
  def handle_info(:refresh_image, socket) do
    Process.send_after(self(), :refresh_image, 2000)
    {:noreply, refresh(socket)}
  end

  @impl true
  def handle_event("generate", _, socket) do
    result =
      ProductImages.enqueue(socket.assigns.product.id, missing_only: is_nil(socket.assigns.image))

    message =
      case result do
        {:ok, _} ->
          "Generování zařazeno. Obrázek se po uložení použije automaticky."

        {:error, :already_running} ->
          "Generování už probíhá."

        {:error, :already_present} ->
          "Produkt už obrázek má."

        {:error, :disabled} ->
          "Generování je vypnuté nebo chybí API klíč. Upload i tisk fungují dál."

        _ ->
          "Generování nelze zařadit."
      end

    {:noreply, socket |> put_flash(:info, message) |> refresh()}
  end

  def handle_event("validate-upload", _, socket), do: {:noreply, socket}

  def handle_event("cancel-upload", %{"ref" => ref}, socket),
    do: {:noreply, cancel_upload(socket, :image, ref)}

  def handle_event("upload", _, socket) do
    results =
      consume_uploaded_entries(socket, :image, fn %{path: path}, _entry ->
        result =
          with {:ok, bytes} <- File.read(path),
               do: ProductImages.upload(socket.assigns.product.id, bytes)

        {:ok, result}
      end)

    case results do
      [{:ok, _}] ->
        {:noreply, socket |> put_flash(:info, "Obrázek uložen.") |> refresh()}

      [{:error, message}] when is_binary(message) ->
        {:noreply, put_flash(socket, :error, message)}

      _ ->
        {:noreply, put_flash(socket, :error, "Vyberte jeden platný obrázek.")}
    end
  end

  defp running?(%{state: state}), do: state in ~w(queued generating)
  defp running?(_), do: false
  def state_label("queued"), do: "Čeká ve frontě"
  def state_label("generating"), do: "Generuje se"
  def state_label("ready"), do: "Obrázek uložen"
  def state_label("failed"), do: "Generování selhalo"
  def state_label("needs_attention"), do: "Výsledek vyžaduje ruční kontrolu"
  def state_label("superseded"), do: "Požadavek nahrazen změnou produktu nebo uploadem"

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto max-w-3xl p-6 space-y-6">
      <.link navigate={~p"/admin/products"}>← Produkty</.link>
      <.header>
        Obrázek a kartička
        <:subtitle>{@product.name}</:subtitle>
      </.header>
      <div class="rounded-xl bg-white p-6 shadow space-y-4">
        <p>
          <strong>Popis pro obrázek:</strong> {@product.image_description ||
            "Není vyplněn; použije se název produktu."}
        </p>
        <.link navigate={~p"/admin/products/#{@product.id}/edit"} class="link">Upravit název a popis pro obrázek</.link>
        <img
          :if={@image}
          id="product-image-preview"
          src={~p"/admin/product-images/#{@product.id}/#{@image.version}/original"}
          alt={@product.name}
          class="h-64 w-full object-contain rounded-lg bg-[#F6F1E7]"
        />
        <p :if={is_nil(@image)} id="missing-image">
          Produkt zatím nemá obrázek. Kartička použije neutrální zástupný motiv.
        </p>
        <p :if={ProductImages.stale?(@product, @image)} id="stale-image" class="text-amber-800">
          Zadání obrázku se změnilo. Uložený obrázek zůstává; případné obnovení spusťte ručně.
        </p>
        <p :if={ProductImages.reprint?(@product, @image)} id="reprint-needed" class="text-amber-800">
          Změněno od posledního exportu — přetisknout.
        </p>
        <div :if={@generation} id="generation-state" role="status">
          <p>{state_label(@generation.state)}</p>
          <p :if={@generation.error} class="text-amber-800">{@generation.error}</p>
        </div>
        <p :if={!@enabled} id="generation-disabled">
          AI generování je vypnuté nebo chybí API klíč. Vlastní upload a tisk jsou dostupné.
        </p>
        <.button
          id="generate-image"
          phx-click="generate"
          disabled={!@enabled or running?(@generation)}
          data-confirm={
            if @image || (@generation && @generation.state == "needs_attention"),
              do:
                "Spustit nový placený požadavek? Předchozí pokus mohl být zpoplatněn. Původní obrázek zůstane do úspěšného uložení náhrady."
          }
        >
          {if @image, do: "Vygenerovat znovu", else: "Vygenerovat obrázek"}
        </.button>
      </div>
      <.form
        for={%{}}
        id="product-image-upload"
        phx-change="validate-upload"
        phx-submit="upload"
        class="rounded-xl bg-white p-6 shadow space-y-4"
      >
        <h2 class="text-lg font-semibold">Nahrát vlastní obrázek</h2>
        <p>PNG, JPEG nebo WebP, nejvýše 8 MB a 16 megapixelů. Animace a SVG nejsou podporované.</p>
        <.live_file_input upload={@uploads.image} />
        <p :for={error <- upload_errors(@uploads.image)} class="text-error">{upload_error(error)}</p>
        <div :for={entry <- @uploads.image.entries}>
          <span>{entry.client_name} · {entry.progress} %</span>
          <p :for={error <- upload_errors(@uploads.image, entry)} class="text-error">
            {upload_error(error)}
          </p>
          <button type="button" phx-click="cancel-upload" phx-value-ref={entry.ref}>Zrušit</button>
        </div>
        <.button type="submit" phx-disable-with="Ukládám…">Nahrát vlastní obrázek</.button>
      </.form>
      <div class="rounded-xl bg-white p-6 shadow space-y-4">
        <h2 class="text-lg font-semibold">Kartička 100 × 140 mm</h2>
        <p>Přesný aktuální název, bez ceny. Tiskněte v měřítku 100 % / skutečná velikost.</p>
        <div class="flex flex-wrap gap-4">
          <.link href={~p"/admin/products/#{@product.id}/card/preview"} target="_blank">Náhled kartičky</.link>
          <.link href={~p"/admin/products/#{@product.id}/card/svg"}>Stáhnout SVG</.link>
          <.link href={~p"/admin/products/#{@product.id}/card/pdf"}>Stáhnout PDF</.link>
          <.link href={~p"/admin/products/#{@product.id}/card/pdf?per_page=2"}>PDF s většími bočními okraji</.link>
        </div>
        <p class="text-sm">Export není potvrzením fyzického tisku.</p>
      </div>
    </div>
    """
  end

  defp upload_error(:too_large), do: "Soubor překračuje 8 MB."
  defp upload_error(:not_accepted), do: "Použijte PNG, JPEG nebo WebP."
  defp upload_error(:too_many_files), do: "Vyberte jen jeden soubor."
  defp upload_error(_), do: "Nahrávání se nezdařilo."
end
