defmodule CozyCheckoutWeb.ReplyDraftComponent do
  use CozyCheckoutWeb, :live_component
  alias CozyCheckout.Correspondence.{Draft, Drafts}

  @impl true
  def update(assigns, socket) do
    reset? =
      socket.assigns[:message_id] != assigns.message_id or
        socket.assigns[:booking_id] != assigns.booking_id

    socket = assign(socket, assigns)

    if reset? do
      case Drafts.open(assigns.message_id, assigns.booking_id) do
        {:ok, draft} ->
          recipients =
            case Drafts.reply_recipients(assigns.message_id, assigns.booking_id, false) do
              {:ok, recipients} -> recipients
              _ -> %{headers_available: false}
            end

          {:ok,
           assign(socket,
             draft: draft,
             form: to_form(Draft.changeset(draft, %{})),
             headers_available: recipients.headers_available,
             error: nil,
             saved: true,
             conflict: false
           )}

        {:error, _} ->
          {:ok, assign(socket, draft: nil, error: "Zpráva už není dostupná.")}
      end
    else
      {:ok, socket}
    end
  end

  @impl true
  def handle_event("save-draft", %{"draft" => attrs}, socket), do: {:noreply, save(socket, attrs)}

  def handle_event("recover-draft", %{"draft" => attrs}, socket) do
    if attrs["lock_version"] == to_string(socket.assigns.draft.lock_version) do
      {:noreply, save(socket, attrs)}
    else
      {:noreply,
       assign(socket,
         conflict: true,
         saved: false,
         form: to_form(Draft.changeset(socket.assigns.draft, attrs)),
         error: "Koncept se mezitím změnil. Zkopírujte si rozepsaný text a znovu jej otevřete."
       )}
    end
  end

  def handle_event("reply-all", _, socket) do
    case Drafts.reply_recipients(socket.assigns.message_id, socket.assigns.booking_id, true) do
      {:ok, recipients} -> {:noreply, save(socket, Map.take(recipients, [:to, :cc]))}
      _ -> {:noreply, assign(socket, error: "Zpráva už není dostupná.")}
    end
  end

  def handle_event("use-template", %{"template" => id}, socket) do
    case Drafts.template(id, socket.assigns.message_id, socket.assigns.booking_id) do
      {:ok, body} -> {:noreply, save(socket, %{body: body})}
      _ -> {:noreply, assign(socket, error: "Šablona není dostupná.")}
    end
  end

  def handle_event("discard-draft", _, socket) do
    case Drafts.discard(socket.assigns.draft, socket.assigns.booking_id) do
      {:ok, _} ->
        send_update(CozyCheckoutWeb.CorrespondenceComponent,
          id: socket.assigns.owner_id,
          close_reply: true
        )

        {:noreply, socket}

      _ ->
        {:noreply, assign(socket, error: "Koncept se změnil. Znovu jej otevřete.")}
    end
  end

  defp save(%{assigns: %{conflict: true}} = socket, _attrs), do: socket

  defp save(socket, attrs) do
    case Drafts.save(socket.assigns.draft, socket.assigns.booking_id, attrs) do
      {:ok, draft} ->
        assign(socket,
          draft: draft,
          form: to_form(Draft.changeset(draft, %{})),
          saved: true,
          error: nil
        )

      {:error, %Ecto.Changeset{} = cs} ->
        assign(socket,
          form: to_form(%{cs | action: :update}),
          saved: false,
          conflict: Keyword.has_key?(cs.errors, :base),
          error:
            "Koncept se nepodařilo uložit. Zkontrolujte údaje; při souběžné úpravě jej znovu otevřete."
        )

      _ ->
        assign(socket,
          saved: false,
          error: "Koncept se nepodařilo uložit. Zpráva už není dostupná."
        )
    end
  end

  defp missing_values?(form),
    do: Regex.match?(~r/\{\{[^}]+\}\}/, Phoenix.HTML.Form.input_value(form, :body) || "")

  @impl true
  def render(assigns) do
    ~H"""
    <section id={@id} class="mail-assignment-panel min-w-0" aria-label="Koncept odpovědi">
      <div class="flex items-center justify-between gap-2">
        <h4 class="font-semibold">Koncept odpovědi</h4>
        <button
          type="button"
          class="mail-icon-button"
          phx-click="close-reply"
          phx-target={@owner_target}
          aria-label="Zavřít koncept"
          title="Zavřít koncept"
        ><.icon name="hero-x-mark" class="size-4" /></button>
      </div>
      <p :if={@error} role="alert" class="text-error text-sm">{@error}</p>
      <div :if={@draft}>
        <p :if={!@headers_available} class="text-warning-dark text-xs">
          Starší hlavičky nejsou úplné. Zkontrolujte adresáty.
        </p>
        <.form
          for={@form}
          id={@id <> "-form"}
          phx-change="save-draft"
          phx-auto-recover="recover-draft"
          phx-submit="save-draft"
          phx-target={@myself}
        >
          <input type="hidden" name="draft[lock_version]" value={@draft.lock_version} />
          <.input field={@form[:to]} label="Komu" />
          <.input field={@form[:cc]} label="Kopie" />
          <button
            type="button"
            class="btn btn-sm mail-action"
            phx-click="reply-all"
            phx-target={@myself}
            data-confirm="Nahradit adresáty odpovědí všem?"
          >Odpovědět všem</button>
          <.input field={@form[:subject]} label="Předmět" />
          <details class="my-2">
            <summary class="text-sm cursor-pointer">Šablony</summary>
            <button
              :for={{id, label, _} <- Drafts.templates()}
              type="button"
              class="btn btn-sm mail-action m-1"
              phx-click="use-template"
              phx-value-template={id}
              phx-target={@myself}
              data-confirm="Nahradit text konceptu šablonou?"
            >{label}</button>
          </details>
          <.input field={@form[:body]} type="textarea" label="Text" rows="8" />
          <.input
            field={@form[:signature]}
            type="textarea"
            label="Podpis"
            rows="2"
          />
          <p :if={missing_values?(@form)} class="text-warning-dark text-xs">
            Doplňte označené údaje v textu.
          </p>
          <div class="flex flex-wrap items-center gap-2">
            <button type="submit" class="btn btn-sm mail-action">Uložit koncept</button>
            <span :if={@saved} role="status" class="text-xs text-primary-400">Uloženo · Odesílání zatím není dostupné</span>
            <button
              type="button"
              class="btn btn-sm btn-ghost"
              phx-click="discard-draft"
              phx-target={@myself}
              data-confirm="Zahodit uložený koncept?"
            >Zahodit</button>
          </div>
        </.form>
      </div>
    </section>
    """
  end
end
