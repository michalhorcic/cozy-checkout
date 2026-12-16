defmodule CozyCheckoutWeb.CorrespondenceLive do
  use CozyCheckoutWeb, :live_view
  alias CozyCheckout.Correspondence.Sync

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: "Pošta",
       show_hidden_errors: false,
       irrelevant_page: 1,
       irrelevant_messages: nil
     )
     |> CozyCheckoutWeb.MailOverview.mount()}
  end

  @impl true
  def handle_params(params, _, socket) do
    {:noreply,
     assign(socket,
       scope: if(params["scope"] == "all", do: :all, else: nil),
       unread_only: params["unread"] == "true",
       work_filter: params["work"] || "all",
       show_done: params["show_done"] == "true",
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

  def handle_event("toggle-irrelevant", _, socket) do
    rows =
      if socket.assigns.irrelevant_messages,
        do: nil,
        else: CozyCheckout.Correspondence.Deletions.irrelevant_page(1)

    {:noreply, assign(socket, irrelevant_messages: rows, irrelevant_page: 1)}
  end

  def handle_event("irrelevant-page", %{"step" => step}, socket) do
    page = max(1, socket.assigns.irrelevant_page + if(step == "next", do: 1, else: -1))

    {:noreply,
     assign(socket,
       irrelevant_page: page,
       irrelevant_messages: CozyCheckout.Correspondence.Deletions.irrelevant_page(page)
     )}
  end

  def handle_event("delete-irrelevant", %{"id" => id}, socket) do
    if socket.assigns.irrelevant_messages &&
         Enum.any?(socket.assigns.irrelevant_messages.entries, &(&1.id == id)) do
      case CozyCheckout.Correspondence.Deletions.request(id, :all) do
        {:ok, _} ->
          send(self(), :mail_deleted)

          {:noreply,
           assign(socket,
             irrelevant_messages:
               CozyCheckout.Correspondence.Deletions.irrelevant_page(
                 socket.assigns.irrelevant_page
               )
           )}

        _ ->
          {:noreply,
           put_flash(
             socket,
             :error,
             "Zpráva už není dostupná nebo stále probíhá odesílání či ověřování jeho výsledku/kopie."
           )}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_event("retry-message", %{"id" => id}, socket) do
    case Sync.retry(id) do
      {:ok, _} -> {:noreply, put_flash(socket, :info, "Opakované načtení zařazeno do fronty.")}
      _ -> {:noreply, put_flash(socket, :error, "Zprávu nyní nelze načíst znovu.")}
    end
  end

  def handle_event("toggle-hidden-errors", _, socket) do
    {:noreply,
     socket
     |> assign(show_hidden_errors: !socket.assigns.show_hidden_errors)
     |> CozyCheckoutWeb.MailOverview.refresh()}
  end

  def handle_event("set-error-hidden", %{"id" => id, "hidden" => hidden}, socket)
      when hidden in ["true", "false"] do
    Sync.set_errors_hidden([id], hidden == "true")
    {:noreply, CozyCheckoutWeb.MailOverview.refresh(socket)}
  end

  def handle_event("hide-errors", _, socket) do
    Sync.set_errors_hidden(:all, true)
    {:noreply, CozyCheckoutWeb.MailOverview.refresh(socket)}
  end

  def handle_event("restore-errors", _, socket) do
    Sync.set_errors_hidden(:all, false)

    {:noreply,
     socket |> assign(show_hidden_errors: false) |> CozyCheckoutWeb.MailOverview.refresh()}
  end

  defp activity_label(:running), do: "Stahuje se…"
  defp activity_label(:queued), do: "Čeká ve frontě"
  defp activity_label(:retrying), do: "Čeká na opakování po chybě"
  defp activity_label(:complete), do: "Import dokončen"
  defp activity_label(:failed), do: "Synchronizace selhala"
  defp activity_label(:not_started), do: "Čeká na první import"
  defp activity_label(_), do: "Čeká na další běh"

  defp error_label("attachment_limit"),
    do: "Přílohy překračují součet 15 MB nebo počet 20 souborů"

  defp error_label("text_limit"), do: "Text zprávy přesahuje 500 000 bajtů"
  defp error_label("mime_structure_limit"), do: "Zpráva má příliš složitou MIME strukturu"
  defp error_label("mime_headers_limit"), do: "MIME hlavičky přesahují povolenou velikost"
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
    <Layouts.app
      flash={@flash}
      main_class="px-3 py-3 sm:px-5 lg:px-6"
      content_class="mail-page mx-auto max-w-[1600px] space-y-3"
    >
      <div class="mail-page-controls">
        <header class="flex flex-wrap items-center justify-between gap-2">
          <div class="flex items-center gap-3">
            <span class="flex size-8 items-center justify-center rounded-lg bg-secondary-100 text-tertiary-700"><.icon
              name="hero-envelope"
              class="size-5"
            /></span>
            <h1 class="text-xl font-bold">Pošta</h1>
          </div>
          <div class="flex items-center gap-2">
            <details id="mail-page-more" phx-hook="ReservationDisclosure" class="mail-more">
              <summary class="btn btn-sm mail-action">
                <.icon name="hero-ellipsis-horizontal" class="size-4" />Další
              </summary>
              <div class="mail-more-panel">
                <.link navigate={~p"/admin/correspondence/signature"} class="btn btn-sm mail-action">Společný podpis</.link>
                <.link
                  patch={
                    ~p"/admin/correspondence?#{%{scope: if(@scope == :all, do: "all", else: "unassigned"), unread: @unread_only, work: @work_filter, show_done: @show_done, view: if(@thread_view, do: "messages", else: "threads")}}"
                  }
                  class="btn btn-sm mail-action"
                  title={
                    if @thread_view,
                      do: "Zprávy jednotlivě a návrhy přiřazení",
                      else: "Konverzační vlákna"
                  }
                ><.icon
                  name={if @thread_view, do: "hero-list-bullet", else: "hero-rectangle-group"}
                  class="size-4"
                />{if @thread_view, do: "Jednotlivé zprávy", else: "Konverzace"}</.link>
                <button
                  type="button"
                  phx-click="sync"
                  disabled={!@mail_sync.enabled}
                  class="btn btn-sm mail-action"
                  title="Synchronizovat nyní"
                ><.icon name="hero-arrow-path" class="size-4" /><span>Synchronizovat nyní</span></button>
                <.link
                  navigate={~p"/admin/bookings"}
                  class="btn btn-sm mail-action"
                  title="Rezervace"
                  aria-label="Rezervace"
                ><.icon
                  name="hero-calendar-days"
                  class="size-4"
                />Rezervace</.link>
              </div>
            </details>
            <button
              type="button"
              class="btn btn-sm btn-primary"
              phx-click="compose"
              phx-target={if @thread_view, do: "#mail-conversations", else: "#unassigned-messages"}
            ><.icon name="hero-pencil-square" class="size-4" />Nový e-mail</button>
          </div>
        </header>
        <nav class="mail-navigation" aria-label="Přehled pošty">
          <div class="flex flex-wrap items-center gap-2">
            <.link
              patch={
                ~p"/admin/correspondence?#{%{scope: "all", unread: @unread_only, work: @work_filter, show_done: @show_done, view: if(@thread_view, do: "threads", else: "messages")}}"
              }
              class={["btn btn-sm", if(@scope == :all, do: "btn-primary", else: "mail-action")]}
              aria-current={if @scope == :all, do: "page", else: "false"}
            ><.icon name="hero-inbox-stack" class="size-4" />Všechna pošta</.link>
            <.link
              patch={
                ~p"/admin/correspondence?#{%{unread: @unread_only, work: @work_filter, show_done: @show_done, view: if(@thread_view, do: "threads", else: "messages")}}"
              }
              class={["btn btn-sm", if(@scope != :all, do: "btn-primary", else: "mail-action")]}
              aria-current={if @scope != :all, do: "page", else: "false"}
            ><.icon name="hero-folder" class="size-4" />K přiřazení
            <span class="badge badge-sm">{@mail_counts.unassigned}</span></.link>
            <.link
              id="mail-unread"
              patch={
                ~p"/admin/correspondence?#{%{scope: if(@scope == :all, do: "all", else: "unassigned"), unread: !@unread_only, work: @work_filter, show_done: @show_done, view: if(@thread_view, do: "threads", else: "messages")}}"
              }
              class={["btn btn-sm", if(@unread_only, do: "btn-primary", else: "mail-action")]}
              aria-label={"Nepřečtené příchozí zprávy: #{@mail_counts.unread}"}
            ><.icon name="hero-envelope" class="size-4" />Nepřečtené:
            <span class="badge badge-sm">{@mail_counts.unread}</span></.link>
          </div>
          <div class="flex flex-wrap items-center gap-2">
            <.link
              :if={@thread_view}
              id="mail-show-done"
              patch={
                ~p"/admin/correspondence?#{%{scope: if(@scope == :all, do: "all", else: "unassigned"), unread: @unread_only, work: @work_filter, show_done: !@show_done}}"
              }
              class={["btn btn-sm", if(@show_done, do: "btn-primary", else: "mail-action")]}
              aria-label="Zobrazit vyřízené"
              aria-pressed={to_string(@show_done)}
            ><.icon name="hero-check-circle" class="size-4" />Zobrazit vyřízené</.link>
          </div>
        </nav>
      </div>
      <.live_component
        :if={@thread_view}
        module={CozyCheckoutWeb.ConversationBrowser}
        mail_editor_recovery={@mail_editor_recovery}
        id="mail-conversations"
        work_filter={@work_filter}
        show_done={@show_done}
        work_counts={@mail_counts}
        booking_id={@scope}
        unread_only={@unread_only}
        refresh_token={@mail_refresh}
      />
      <.live_component
        :if={!@thread_view}
        module={CozyCheckoutWeb.CorrespondenceComponent}
        mail_editor_recovery={@mail_editor_recovery}
        id="unassigned-messages"
        booking_id={@scope}
        unread_only={@unread_only}
        refresh_token={@mail_refresh}
      />
      <details id="mailbox-sync-status" phx-hook="ReservationDisclosure" class="mail-service-panel">
        <summary>
          <.icon name="hero-cog-6-tooth" class="size-4" />Schránka a synchronizace
          <span :if={!@mail_sync.enabled} class="badge badge-sm">Vypnuto</span><span
            :if={Enum.any?(@mail_sync.mailboxes, &(&1.error_count > &1.hidden_error_count))}
            class="badge badge-warning badge-sm"
          >Chyby zpráv</span>
          <span :if={@mail_deletions != []} class="badge badge-warning badge-sm">
            Mazání k ověření: {hd(@mail_deletions).total}
          </span>
        </summary>
        <div class="space-y-4 border-t border-secondary-200 p-4">
          <div
            :if={@mail_deletions != []}
            id="mail-deletions"
            class="space-y-2 border-b border-secondary-200 pb-4"
          >
            <h3 class="font-semibold text-sm">
              Smazáno místně · na serveru zbývá {hd(@mail_deletions).total}
            </h3>
            <p class="text-xs text-primary-400">
              Zobrazeno nejvýše 10 posledních. Obsah zpráv už v místní databázi není.
            </p>
            <div :for={item <- @mail_deletions} class="flex flex-wrap gap-2 items-center p-2 text-sm">
              <span>Smazání {String.slice(item.id, 0, 8)} · {if item.state == "pending",
                do: "čeká",
                else: "vyžaduje kontrolu"}</span>
              <span :if={item.error}>{CozyCheckout.Correspondence.Deletions.error_label(item.error)}</span>
              <button
                type="button"
                class="btn btn-sm mail-action"
                phx-click="retry-mail-deletion"
                phx-value-id={item.id}
              >Zkusit smazání znovu</button>
            </div>
          </div>
          <button type="button" class="btn btn-sm mail-action" phx-click="toggle-irrelevant">Dříve označené irelevantní zprávy</button>
          <section :if={@irrelevant_messages} id="irrelevant-mail" class="mail-service-panel p-3">
            <p class="text-sm">
              Tyto zprávy jsou skryté z běžné pošty. Smažte jen ty, které už nechcete uchovávat.
            </p>
            <p :if={@irrelevant_messages.entries == []}>Žádné irelevantní zprávy.</p>
            <div
              :for={item <- @irrelevant_messages.entries}
              class="flex flex-wrap gap-2 items-center py-2 text-sm"
            >
              <.link
                href={~p"/admin/correspondence/messages/#{item.id}"}
                target="_blank"
                rel="noopener"
                class="underline break-words"
              >{item.subject}</.link>
              <button
                type="button"
                class="btn btn-sm mail-action text-error"
                phx-click="delete-irrelevant"
                phx-value-id={item.id}
                data-confirm="Trvale smazat tento e-mail z Cozy Checkoutu i všechny jeho známé kopie na serveru?"
              >Smazat</button>
            </div>
            <div class="flex items-center gap-2">
              <button
                type="button"
                class="btn btn-sm"
                phx-click="irrelevant-page"
                phx-value-step="previous"
                disabled={@irrelevant_page == 1}
              >Předchozí</button>
              <span>Strana {@irrelevant_page}</span>
              <button
                type="button"
                class="btn btn-sm"
                phx-click="irrelevant-page"
                phx-value-step="next"
                disabled={!@irrelevant_messages.has_more}
              >Další</button>
            </div>
          </section>
          <p :if={!@mail_sync.enabled} class="text-sm text-primary-400">
            Synchronizace není nakonfigurovaná.
          </p>
          <div :if={@mail_sync.enabled} class="space-y-4">
            <div class="flex flex-wrap items-center justify-between gap-2 text-sm">
              <span>Počátek historie: {Calendar.strftime(@mail_sync.since, "%d.%m. %Y")}</span>
              <button
                type="button"
                phx-click="refresh-status"
                class="mail-icon-button"
                title="Obnovit stav"
                aria-label="Obnovit stav"
              ><.icon name="hero-arrow-path" class="size-4" /></button>
            </div>
            <div class="grid gap-3 sm:grid-cols-2">
              <div
                :for={mailbox <- @mail_sync.mailboxes}
                data-folder={mailbox.folder}
                data-state={mailbox.activity}
                class="rounded-lg border border-secondary-200 p-3 text-sm space-y-1"
                role="status"
              >
                <p class="font-semibold">
                  <span
                    :if={mailbox.activity == :running}
                    class="loading loading-spinner loading-xs"
                    aria-hidden="true"
                  ></span>{mailbox.folder}: {activity_label(mailbox.activity)}
                </p>
                <p class="text-primary-400">
                  Načteno zpráv: {mailbox.imported_count} · Chyby: {mailbox.error_count}
                </p>
                <p class="text-xs text-primary-400">
                  Poslední dávka: {format_time(mailbox.last_success_at)}
                </p>
                <p :if={mailbox.last_error} class="text-error">{mailbox.last_error}</p>
              </div>
            </div>
            <div class="flex flex-wrap gap-2">
              <button type="button" phx-click="backfill-headers" class="btn btn-sm mail-action"><.icon
                name="hero-link"
                class="size-4"
              />Doplnit hlavičky starší pošty</button>
              <button type="button" phx-click="retry-headers" class="btn btn-sm mail-action"><.icon
                name="hero-arrow-path"
                class="size-4"
              />Zkusit nedostupné hlavičky znovu</button>
            </div>
            <details id="mail-errors" phx-hook="ReservationDisclosure" class="mail-service-panel">
              <summary><.icon name="hero-exclamation-triangle" class="size-4" />Chyby zpráv</summary>
              <div class="border-t border-secondary-200 p-3">
                <div class="flex flex-wrap justify-between items-center gap-2 pb-2">
                  <button
                    type="button"
                    phx-click="toggle-hidden-errors"
                    class="btn btn-sm mail-action"
                  >{if @show_hidden_errors,
                    do: "Zobrazit aktuální chyby",
                    else: "Zobrazit skryté chyby (#{@mail_sync.hidden_error_count})"}</button>
                  <button
                    :if={!@show_hidden_errors && @mail_sync.errors != []}
                    type="button"
                    phx-click="hide-errors"
                    class="btn btn-sm mail-action"
                  ><.icon name="hero-eye-slash" class="size-4" />Skrýt všechny chyby</button>
                  <button
                    :if={@show_hidden_errors && @mail_sync.hidden_error_count > 0}
                    type="button"
                    phx-click="restore-errors"
                    class="btn btn-sm mail-action"
                  ><.icon name="hero-eye" class="size-4" />Obnovit všechny chyby</button>
                </div>
                <p :if={@mail_sync.errors == []} class="py-3 text-sm text-primary-400">
                  {if @show_hidden_errors, do: "Žádné skryté chyby.", else: "Žádné chyby k zobrazení."}
                </p>
                <article
                  :for={error <- @mail_sync.errors}
                  id={"mail-error-#{error.id}"}
                  class="mail-error-row"
                >
                  <div class="min-w-0 space-y-1 text-sm">
                    <p class="break-words font-semibold">
                      Předmět: {if error.subject in [nil, ""], do: "Nedostupný", else: error.subject}
                    </p>
                    <p class="break-words text-primary-400">
                      Od: {if error.sender in [nil, ""], do: "Nedostupný", else: error.sender}
                    </p>
                    <p class="text-xs text-warning-dark">
                      {error_label(error.category)} · {error.folder} · UID {error.uid}
                    </p>
                  </div>
                  <div class="flex shrink-0 gap-2">
                    <button
                      type="button"
                      phx-click="retry-message"
                      phx-value-id={error.id}
                      class="mail-icon-button"
                      title="Zkusit znovu"
                      aria-label="Zkusit znovu"
                    ><.icon name="hero-arrow-path" class="size-4" /></button>
                    <button
                      type="button"
                      phx-click="set-error-hidden"
                      phx-value-id={error.id}
                      phx-value-hidden={to_string(!@show_hidden_errors)}
                      class="mail-icon-button"
                      title={if @show_hidden_errors, do: "Obnovit chybu", else: "Skrýt chybu"}
                      aria-label={if @show_hidden_errors, do: "Obnovit chybu", else: "Skrýt chybu"}
                    ><.icon
                      name={if @show_hidden_errors, do: "hero-eye", else: "hero-eye-slash"}
                      class="size-4"
                    /></button>
                  </div>
                </article>
              </div>
            </details>
          </div>
        </div>
      </details>
    </Layouts.app>
    """
  end
end
