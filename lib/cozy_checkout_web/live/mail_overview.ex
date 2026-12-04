defmodule CozyCheckoutWeb.MailOverview do
  use CozyCheckoutWeb, :html
  import Phoenix.LiveView
  alias CozyCheckout.Correspondence
  alias CozyCheckout.Correspondence.Sync

  # Reconstruct the dynamic form before LiveView searches the new DOM for
  # recoverable forms. Identity is untrusted; Drafts.open still checks access.
  def recovered_draft(assigns, owners) do
    case assigns[:mail_editor_recovery] do
      %{"owner" => owner, "source" => source, "scope" => scope} ->
        if owner in owners and scope == to_string(assigns.booking_id) and
             (source == "new" or match?({:ok, _}, Ecto.UUID.cast(source))),
           do: source

      _ ->
        nil
    end
  end

  def mount(socket) do
    if connected?(socket), do: Process.send_after(self(), :refresh_mail, 3_000)

    socket
    |> assign(:mail_editor_recovery, (get_connect_params(socket) || %{})["mail_editor"])
    |> refresh()
    |> attach_hook(:mail_info, :handle_info, fn
      :refresh_mail, socket ->
        Process.send_after(self(), :refresh_mail, 3_000)
        # Reading mail refreshes badges without filtering away the opened body.
        # Scheduled refreshes and explicit contact edits also advance the lists.
        socket = assign(socket, :mail_revision, Map.get(socket.assigns, :mail_revision, 0) + 1)
        {:halt, refresh(socket)}

      :mail_contacts_changed, socket ->
        socket = assign(socket, :mail_revision, Map.get(socket.assigns, :mail_revision, 0) + 1)
        {:halt, refresh(socket)}

      :mail_deleted, socket ->
        socket =
          socket
          |> assign(:mail_revision, Map.get(socket.assigns, :mail_revision, 0) + 1)
          |> put_flash(
            :info,
            "Zpráva je smazaná místně. Průběh smazání na serveru najdete v poště."
          )

        {:halt, refresh(socket)}

      :mail_changed, socket ->
        {:halt, refresh(socket)}

      _, socket ->
        {:cont, socket}
    end)
    |> attach_hook(:mail_events, :handle_event, fn
      "retry-mail-deletion", %{"id" => id}, socket ->
        socket =
          case CozyCheckout.Correspondence.Deletions.retry(id) do
            {:ok, _} -> put_flash(socket, :info, "Opakování smazání na serveru je zařazené.")
            _ -> put_flash(socket, :error, "Smazání už je dokončené nebo není dostupné.")
          end

        {:halt, refresh(socket)}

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
    deletions = CozyCheckout.Correspondence.Deletions.outstanding()
    status = Sync.status(socket.assigns[:show_hidden_errors] || false)

    socket =
      Phoenix.Component.assign(socket,
        mail_deletions: deletions,
        mail_counts: counts,
        mail_sync: status,
        mail_refresh: {status, deletions, Map.get(socket.assigns, :mail_revision, 0)}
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
    <div
      id="mail-overview"
      class="inline-flex shrink-0 items-center gap-1 whitespace-nowrap text-xs text-primary-400"
    >
      <.link
        navigate={~p"/admin/correspondence?scope=all"}
        class="inline-flex h-8 items-center gap-1.5 rounded px-2 hover:bg-secondary-100 hover:text-tertiary-700"
        title="Otevřít celou poštu"
      >
        <.icon name="hero-envelope" class="size-4" />
        <span>Pošta</span>
      </.link>
      <.link
        id="mail-unread"
        navigate={~p"/admin/correspondence?scope=all&unread=true"}
        class={[
          "inline-flex h-8 items-center gap-1 rounded px-2 hover:bg-secondary-100",
          if(@counts.unread > 0, do: "font-semibold text-tertiary-700", else: "text-primary-400")
        ]}
        title={"Nepřečtené příchozí zprávy: #{@counts.unread}"}
        aria-label={"Nepřečtené příchozí zprávy: #{@counts.unread}"}
      >
        <.icon name="hero-envelope-open" class="size-3.5" />
        <span class="sr-only">Nepřečtené: </span>{@counts.unread}
      </.link>
      <.link
        id="mail-unassigned"
        navigate={~p"/admin/correspondence"}
        class="inline-flex h-8 items-center gap-1 rounded px-2 hover:bg-secondary-100 hover:text-tertiary-700"
        title={"Zprávy k přiřazení: #{@counts.unassigned}"}
        aria-label={"Zprávy k přiřazení: #{@counts.unassigned}"}
      >
        <.icon name="hero-inbox" class="size-3.5" />
        <span class="sr-only">Nepřiřazené: </span>{@counts.unassigned}
      </.link>
      <.link
        :for={
          {key, icon, label} <- [
            {:needs_reply, "hero-chat-bubble-left-right", "Čeká na naši odpověď"},
            {:waiting_guest, "hero-clock", "Čekáme na hosta"},
            {:snoozed, "hero-moon", "Odložené"},
            {:due, "hero-bell", "Připomenutí"}
          ]
        }
        navigate={~p"/admin/correspondence?#{%{scope: "all", work: key}}"}
        class="inline-flex h-8 items-center gap-1 rounded px-1 hover:bg-secondary-100"
        title={"#{label}: #{Map.get(@counts, key, 0)} konverzací"}
        aria-label={"#{label}: #{Map.get(@counts, key, 0)} konverzací"}
      >
        <.icon name={icon} class="size-3.5" />{Map.get(@counts, key, 0)}
      </.link>
      <span :if={@quick_sync} class="inline-flex" title={sync_details(@status)}>
        <button
          type="button"
          phx-click="quick-sync"
          disabled={!@status.enabled}
          aria-label={sync_details(@status)}
          class={[
            "inline-flex size-8 items-center justify-center rounded hover:bg-secondary-100 disabled:cursor-default disabled:opacity-40 disabled:pointer-events-none",
            if(Enum.any?(@status.mailboxes, &(&1.activity in [:failed, :retrying] or &1.last_error)),
              do: "text-error",
              else: "text-primary-400"
            )
          ]}
        >
          <.icon
            name="hero-arrow-path"
            class={"size-4" <> if(Enum.any?(@status.mailboxes, &(&1.activity == :running)), do: " animate-spin", else: "")}
          />
          <span class="sr-only">Synchronizovat nyní</span>
        </button>
      </span>
      <span :for={box <- @status.mailboxes} class="sr-only" data-mail-state={box.activity}>
        {box.folder}: {activity(box.activity)} · Poslední úspěšná dávka: {time(box.last_success_at)}
        <span :if={box.last_error}> · Chyba: {box.last_error}</span>
      </span>
    </div>
    """
  end

  defp sync_details(%{enabled: false}), do: "Synchronizace není nakonfigurovaná nebo je vypnutá."

  defp sync_details(status) do
    details =
      Enum.map_join(status.mailboxes, "\n", fn box ->
        "#{box.folder}: #{activity(box.activity)} · Poslední úspěšná dávka: #{time(box.last_success_at)}" <>
          if(box.last_error, do: " · Chyba: #{box.last_error}", else: "")
      end)

    "Synchronizovat nyní\n" <> details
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
