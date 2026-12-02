defmodule CozyCheckoutWeb.CorrespondenceLive do
  use CozyCheckoutWeb, :live_view
  alias CozyCheckout.Correspondence.Sync

  @impl true
  def mount(_params, _session, socket),
    do:
      {:ok,
       socket |> assign(:page_title, "Nepřiřazené zprávy") |> assign(:sync_status, Sync.status())}

  @impl true
  def handle_event("sync", _, socket) do
    result = Sync.enqueue()

    message =
      if result == :disabled,
        do: "Synchronizace není nakonfigurovaná.",
        else: "Synchronizace zařazena do fronty."

    {:noreply,
     socket
     |> put_flash(:info, message)
     |> assign(:sync_status, Sync.status())}
  end

  def handle_event("refresh-status", _, socket),
    do: {:noreply, assign(socket, :sync_status, Sync.status())}

  def handle_event("retry-message", %{"id" => id}, socket) do
    case Sync.retry(id) do
      {:ok, _} -> {:noreply, put_flash(socket, :info, "Opakované načtení zařazeno do fronty.")}
      _ -> {:noreply, put_flash(socket, :error, "Zprávu nyní nelze načíst znovu.")}
    end
  end

  defp error_label("message_too_large"), do: "Zpráva přesahuje limit velikosti"
  defp error_label("message_unavailable"), do: "Zpráva už není dostupná ve složce"
  defp error_label(_), do: "Nelze dekódovat zprávu"

  defp format_time(nil), do: "dosud neproběhla"
  defp format_time(value), do: Calendar.strftime(value, "%d.%m. %Y %H:%M UTC")

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <h1 class="text-2xl font-bold">Nepřiřazené zprávy</h1>
      <.link navigate={~p"/admin/bookings"} class="link">Rezervace</.link>
      <section id="mailbox-sync-status" class="rounded-lg border p-4 my-4 space-y-2">
        <h2 class="font-semibold">Synchronizace schránky</h2>
        <p :if={!@sync_status.enabled}>Synchronizace není nakonfigurovaná nebo je vypnutá.</p>
        <div :if={@sync_status.enabled}>
          <p>Počátek historie: {Calendar.strftime(@sync_status.since, "%d.%m. %Y")}</p>
          <p :if={@sync_status.mailboxes == []}>První import čeká na spuštění.</p>
          <div :for={mailbox <- @sync_status.mailboxes}>
            <p>
              {mailbox.folder}: {if mailbox.caught_up and mailbox.import_since == @sync_status.since,
                do: "Import dokončen",
                else: "První import / další dávka čeká"}
            </p>
            <p>Poslední úspěšná dávka: {format_time(mailbox.last_success_at)}</p>
            <p :if={mailbox.last_error} class="text-error">
              Načtení se nezdařilo ({mailbox.last_error}). Úloha bude opakována; ověřte připojení a nastavení.
            </p>
          </div>
          <button type="button" phx-click="sync" class="btn btn-sm">Synchronizovat nyní</button>
          <button type="button" phx-click="refresh-status" class="btn btn-sm">Obnovit stav</button>
          <p>Po dokončení importu obnovte stránku pro načtení nových zpráv.</p>
          <div :if={@sync_status.errors != []}>
            <h3 class="font-semibold">Chyby zpráv (nejvýše 30 posledních)</h3>
            <p :for={error <- @sync_status.errors}>
              {error.folder} · UID {error.uid} · {error_label(error.category)}
              <button
                type="button"
                phx-click="retry-message"
                phx-value-id={error.id}
                class="btn btn-sm"
              >Zkusit znovu</button>
            </p>
          </div>
        </div>
      </section>
      <.live_component
        module={CozyCheckoutWeb.CorrespondenceComponent}
        id="unassigned-messages"
        booking_id={nil}
      />
    </Layouts.app>
    """
  end
end
