defmodule CozyCheckoutWeb.CorrespondenceLive do
  use CozyCheckoutWeb, :live_view
  alias CozyCheckout.Correspondence.Sync

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket |> assign(:page_title, "Nepřiřazené zprávy") |> CozyCheckoutWeb.MailOverview.mount()}
  end

  @impl true
  def handle_params(params, _, socket) do
    {:noreply,
     assign(socket,
       scope: if(params["scope"] == "all", do: :all, else: nil),
       unread_only: params["unread"] == "true",
       work_filter: params["work"] || "all",
       thread_view: params["view"] != "messages"
     )}
  end

  @impl true
  def handle_info(:refresh_sync, socket) do
    {:noreply, CozyCheckoutWeb.MailOverview.refresh(socket)}
  end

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
     |> CozyCheckoutWeb.MailOverview.refresh()}
  end

  def handle_event("refresh-status", _, socket),
    do: {:noreply, CozyCheckoutWeb.MailOverview.refresh(socket)}

  def handle_event("backfill-headers", _, socket) do
    result = Sync.enqueue_header_backfill()

    message =
      if result == :disabled,
        do: "Synchronizace není nakonfigurovaná.",
        else: "Doplnění hlaviček zařazeno: nejvýše 20 starších zpráv v každé složce."

    {:noreply, socket |> put_flash(:info, message) |> CozyCheckoutWeb.MailOverview.refresh()}
  end

  def handle_event("retry-headers", _, socket) do
    Sync.retry_header_backfill()

    {:noreply,
     socket
     |> put_flash(:info, "Opakování doplnění hlaviček zařazeno.")
     |> CozyCheckoutWeb.MailOverview.refresh()}
  end

  def handle_event("retry-message", %{"id" => id}, socket) do
    case Sync.retry(id) do
      {:ok, _} -> {:noreply, put_flash(socket, :info, "Opakované načtení zařazeno do fronty.")}
      _ -> {:noreply, put_flash(socket, :error, "Zprávu nyní nelze načíst znovu.")}
    end
  end

  defp activity_label(:running), do: "Stahuje se…"
  defp activity_label(:queued), do: "Čeká ve frontě"
  defp activity_label(:retrying), do: "Čeká na opakování po chybě"
  defp activity_label(:complete), do: "Import dokončen"
  defp activity_label(:failed), do: "Synchronizace selhala"
  defp activity_label(:not_started), do: "Čeká na první import"
  defp activity_label(_), do: "Čeká na další běh"

  defp error_label("message_too_large"), do: "Zpráva přesahuje limit velikosti"
  defp error_label("message_unavailable"), do: "Zpráva už není dostupná ve složce"
  defp error_label("unsupported_charset"), do: "Nepodporovaná znaková sada"
  defp error_label("invalid_encoding"), do: "Text neodpovídá deklarované znakové sadě"
  defp error_label("invalid_headers"), do: "Chybí nebo je neplatná hlavička odesílatele či data"
  defp error_label(_), do: "Nelze dekódovat zprávu"

  defp format_time(nil), do: "dosud neproběhla"
  defp format_time(value), do: Calendar.strftime(value, "%d.%m. %Y %H:%M UTC")

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <h1 class="text-2xl font-bold">{if @scope == :all, do: "Pošta", else: "Nepřiřazené zprávy"}</h1>
      <CozyCheckoutWeb.MailOverview.overview
        counts={@mail_counts}
        status={@mail_sync}
        quick_sync={false}
      />
      <.link
        patch={
          ~p"/admin/correspondence?#{%{scope: if(@scope == :all, do: "all", else: "unassigned"), unread: !@unread_only, work: @work_filter}}"
        }
        class="link"
      >{if @unread_only, do: "Zobrazit i přečtené", else: "Jen nepřečtené"}</.link>
      <.link navigate={~p"/admin/bookings"} class="link">Rezervace</.link>
      <section id="mailbox-sync-status" class="rounded-lg border p-4 my-4 space-y-2">
        <h2 class="font-semibold">Synchronizace schránky</h2>
        <p :if={!@mail_sync.enabled}>Synchronizace není nakonfigurovaná nebo je vypnutá.</p>
        <div :if={@mail_sync.enabled}>
          <p>Počátek historie: {Calendar.strftime(@mail_sync.since, "%d.%m. %Y")}</p>
          <p :if={@mail_sync.mailboxes == []}>První import čeká na spuštění.</p>
          <p>Průběh i nové zprávy se obnovují automaticky každé 3 sekundy.</p>
          <div
            :for={mailbox <- @mail_sync.mailboxes}
            data-folder={mailbox.folder}
            data-state={mailbox.activity}
            class="rounded border p-3 my-2"
            role="status"
            aria-live="polite"
          >
            <p class="font-semibold">
              <span
                :if={mailbox.activity == :running}
                class="loading loading-spinner loading-sm"
                aria-hidden="true"
              ></span>
              {mailbox.folder}: {activity_label(mailbox.activity)}
            </p>
            <p :if={
              mailbox.imported_count == 0 and mailbox.error_count == 0 and mailbox.last_uid > 0 and
                not mailbox.caught_up
            }>
              Prohledávání historie pokračuje; v dosud prohledané části nebyly nalezeny zprávy od nastaveného data.
            </p>
            <details :if={mailbox.last_uid > 0}>
              <summary class="cursor-pointer text-sm">Podrobnosti průchodu</summary>
              <p>
                Prohledáno po UID {mailbox.last_uid}. UID není počet zpráv; může obsahovat mezery.
              </p>
            </details>
            <p>Načteno zpráv: {mailbox.imported_count} · Chybných výskytů: {mailbox.error_count}</p>
            <p :if={mailbox.next_attempt_at && mailbox.activity in [:queued, :retrying]}>
              Naplánováno: {format_time(mailbox.next_attempt_at)}
            </p>
            <p>Poslední úspěšná dávka: {format_time(mailbox.last_success_at)}</p>
            <p :if={mailbox.last_error} class="text-error">
              Poslední chyba: {mailbox.last_error}. Ověřte připojení a nastavení.
            </p>
          </div>
          <button type="button" phx-click="sync" class="btn btn-sm">Synchronizovat nyní</button>
          <button type="button" phx-click="refresh-status" class="btn btn-sm">Obnovit stav</button>
          <details class="my-2">
            <summary class="cursor-pointer">Doplnit vlákna starší pošty</summary>
            <p>
              Zprávy se seskupují i podle předmětu a kontaktu. Doplnění hlaviček může propojit další odpovědi: nejvýše 20 zpráv na složku a spuštění. Čte pouze výskyty v aktuální generaci schránky a ověří shodu obsahu. Obsah, přiřazení, irelevance a přečtenost se nemění. Chyby se přeskočí do výslovného opakování. Pro další dávku spusťte znovu.
            </p>
            <button type="button" phx-click="backfill-headers" class="btn btn-sm">Doplnit hlavičky starší pošty</button>
            <button type="button" phx-click="retry-headers" class="btn btn-sm">Zkusit nedostupné hlavičky znovu</button>
          </details>
          <p>
            Počty se aktualizují po uložení každé dávky. Celkový počet zbývajících zpráv zatím není známý.
          </p>
          <div :if={@mail_sync.errors != []}>
            <h3 class="font-semibold">Chyby zpráv (nejvýše 30 posledních)</h3>
            <p :for={error <- @mail_sync.errors}>
              <span class="block break-words">Od: {if error.sender in [nil, ""],
                do: "Odesílatel není dostupný",
                else: error.sender}</span>
              <span class="block break-words">Předmět: {if error.subject in [nil, ""],
                do: "Předmět není dostupný",
                else: error.subject}</span>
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
      <.link
        patch={
          ~p"/admin/correspondence?#{%{scope: if(@scope == :all, do: "all", else: "unassigned"), unread: @unread_only, work: @work_filter, view: if(@thread_view, do: "messages", else: "threads")}}"
        }
        class="link"
      >{if @thread_view, do: "Zprávy jednotlivě a návrhy přiřazení", else: "Konverzační vlákna"}</.link>
      <.live_component
        :if={@thread_view}
        module={CozyCheckoutWeb.ConversationBrowser}
        id="mail-conversations"
        work_filter={@work_filter}
        booking_id={@scope}
        unread_only={@unread_only}
        refresh_token={@mail_refresh}
      />
      <.live_component
        :if={!@thread_view}
        module={CozyCheckoutWeb.CorrespondenceComponent}
        id="unassigned-messages"
        booking_id={@scope}
        unread_only={@unread_only}
        refresh_token={
          {@mail_refresh,
           Enum.map(
             @mail_sync.mailboxes,
             &{&1.folder, &1.last_success_at, &1.imported_count, &1.error_count}
           )}
        }
      />
    </Layouts.app>
    """
  end
end
