defmodule CozyCheckoutWeb.MailOverview do
  use CozyCheckoutWeb, :html
  import Phoenix.LiveView
  alias CozyCheckout.Correspondence
  alias CozyCheckout.Correspondence.Sync

  def mount(socket) do
    if connected?(socket), do: Process.send_after(self(), :refresh_mail, 3_000)

    socket
    |> refresh()
    |> attach_hook(:mail_info, :handle_info, fn
      :refresh_mail, socket ->
        Process.send_after(self(), :refresh_mail, 3_000)
        {:halt, refresh(socket)}

      :mail_changed, socket ->
        {:halt, refresh(socket)}

      _, socket ->
        {:cont, socket}
    end)
    |> attach_hook(:mail_events, :handle_event, fn
      "quick-sync", _, socket ->
        result = Sync.enqueue()

        message =
          if result == :disabled,
            do: "Synchronizace není nakonfigurovaná.",
            else: "Synchronizace zařazena do fronty."

        {:halt, socket |> put_flash(:info, message) |> refresh()}

      _, _, socket ->
        {:cont, socket}
    end)
  end

  def refresh(socket) do
    counts = Correspondence.mail_counts()
    status = Sync.status()

    socket =
      Phoenix.Component.assign(socket,
        mail_counts: counts,
        mail_sync: status,
        mail_refresh: status
      )

    if socket.assigns[:bookings] do
      Phoenix.Component.assign(
        socket,
        :mail_booking_counts,
        Correspondence.unread_counts(Enum.map(socket.assigns.bookings, & &1.id))
      )
    else
      socket
    end
  end

  attr :counts, :map, required: true
  attr :status, :map, required: true

  attr :quick_sync, :boolean, default: true

  def overview(assigns) do
    ~H"""
    <section id="mail-overview" class="rounded-lg border p-3 my-4 space-y-2">
      <div class="flex flex-wrap gap-4 items-center">
        <.link navigate={~p"/admin/correspondence?scope=all"} class="link">Pošta</.link>
        <.link
          id="mail-unread"
          navigate={~p"/admin/correspondence?scope=all&unread=true"}
          class="link"
        >Nepřečtené: {@counts.unread}</.link>
        <.link id="mail-unassigned" navigate={~p"/admin/correspondence"} class="link">Nepřiřazené: {@counts.unassigned}</.link>
        <button
          :if={@quick_sync}
          type="button"
          phx-click="quick-sync"
          disabled={!@status.enabled}
          class="btn btn-sm"
        >Synchronizovat nyní</button>
      </div>
      <p :if={!@status.enabled} class="text-sm">
        Synchronizace není nakonfigurovaná nebo je vypnutá.
      </p>
      <p :for={box <- @status.mailboxes} class="text-sm" data-mail-state={box.activity}>
        {box.folder}: {activity(box.activity)} · Poslední úspěšná dávka: {time(box.last_success_at)}
        <span :if={box.last_error} class="text-error"> · Chyba: {box.last_error}</span>
      </p>
    </section>
    """
  end

  defp activity(:running), do: "Stahuje se…"
  defp activity(:queued), do: "Čeká ve frontě"
  defp activity(:retrying), do: "Čeká na opakování po chybě"
  defp activity(:failed), do: "Synchronizace selhala"
  defp activity(:complete), do: "Import dokončen"
  defp activity(:not_started), do: "Čeká na první import"
  defp activity(_), do: "Čeká na další běh"
  defp time(nil), do: "dosud neproběhla"
  defp time(value), do: Calendar.strftime(value, "%d.%m. %Y %H:%M UTC")
end
