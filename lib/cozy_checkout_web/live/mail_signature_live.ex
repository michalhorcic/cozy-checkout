defmodule CozyCheckoutWeb.MailSignatureLive do
  use CozyCheckoutWeb, :live_view
  alias CozyCheckout.Correspondence.Settings

  def mount(_, _, socket) do
    settings = Settings.get!()

    {:ok,
     assign(socket,
       page_title: "Společný podpis",
       settings: settings,
       form: to_form(Settings.changeset(settings, %{})),
       revision: 0,
       recovery: 0,
       sequence: "0",
       conflict: false,
       saved: false
     )}
  end

  def handle_event("validate", %{"settings" => attrs}, socket) do
    cs = Settings.changeset(socket.assigns.settings, attrs)

    {:noreply,
     assign(socket,
       form: to_form(%{cs | action: :validate}),
       saved: false,
       sequence: attrs["signature_html_sequence"] || "0"
     )}
  end

  def handle_event("save", %{"settings" => attrs}, socket) do
    if socket.assigns.conflict do
      {:noreply, socket}
    else
      case Settings.save(socket.assigns.settings, attrs) do
        {:ok, settings} ->
          {:noreply,
           assign(socket,
             settings: settings,
             form: to_form(Settings.changeset(settings, %{})),
             saved: true,
             sequence: attrs["signature_html_sequence"] || "0"
           )}

        {:error, cs} ->
          {:noreply,
           assign(socket,
             form: to_form(%{cs | action: :update}),
             conflict: Keyword.has_key?(cs.errors, :base),
             saved: false
           )}
      end
    end
  end

  def handle_event("recover", %{"settings" => attrs}, socket) do
    socket = assign(socket, recovery: socket.assigns.recovery + 1)

    if attrs["lock_version"] == to_string(socket.assigns.settings.lock_version) do
      handle_event("validate", %{"settings" => attrs}, socket)
    else
      {:noreply,
       assign(socket,
         form: to_form(Settings.changeset(socket.assigns.settings, attrs)),
         conflict: true,
         sequence: attrs["signature_html_sequence"] || "0",
         saved: false
       )}
    end
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="max-w-3xl mx-auto p-4">
        <.link navigate={~p"/admin/correspondence"} class="btn btn-sm mail-action">Zpět na poštu</.link>
        <h1 class="text-2xl font-bold mt-4">Společný podpis</h1>
        <p class="my-3">
          Podpis platí pro celé Cozy Checkout. Předvyplní pouze nové koncepty; existující koncepty a odeslané zprávy se nezmění.
        </p>
        <p :if={@conflict} role="alert" class="text-error">
          Podpis se změnil v jiném okně. Zkopírujte si místní obsah a znovu načtěte nastavení.
        </p>
        <.link
          :if={@conflict}
          href={~p"/admin/correspondence/signature"}
          class="btn btn-sm mail-action"
          data-confirm="Zahodit místní úpravy a načíst aktuální společný podpis?"
        >Znovu načíst</.link>
        <.form
          for={@form}
          id="shared-signature-form"
          phx-change="validate"
          phx-submit="save"
          phx-auto-recover="recover"
        >
          <input type="hidden" name="settings[lock_version]" value={@settings.lock_version} />
          <CozyCheckoutWeb.MailRichText.editor
            id="shared-signature-editor"
            field={@form[:signature_html]}
            label="Podpis"
            recovery={@recovery}
            revision={@revision}
            sequence={@sequence}
          />
          <details class="my-3" open>
            <summary>Náhled</summary>
            <CozyCheckoutWeb.MailRichText.content html={
              Phoenix.HTML.Form.input_value(@form, :signature_html)
            } />
          </details>
          <button class="btn btn-primary" type="submit" disabled={@conflict}>Uložit podpis</button>
          <span :if={@saved} data-draft-saved role="status" class="text-sm">Uloženo</span>
        </.form>
      </div>
    </Layouts.app>
    """
  end
end
