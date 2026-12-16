defmodule CozyCheckoutWeb.ConversationBrowser do
  use CozyCheckoutWeb, :live_component
  alias CozyCheckout.Correspondence.{Conversations, Threading, Workflow}

  @impl true
  def update(%{deleted_message: true}, socket),
    do: {:ok, socket |> assign(selected: nil, selected_thread: nil) |> load()}

  def update(%{reload: true}, socket), do: {:ok, load(socket)}

  def update(%{close_reply: true}, socket),
    do: {:ok, socket |> assign(composing: false) |> load()}

  def update(assigns, socket) do
    assigns = assigns |> Map.put_new(:work_counts, %{}) |> Map.put_new(:show_done, true)
    incoming_filter = Map.get(assigns, :work_filter, "all")

    filter =
      if socket.assigns[:incoming_filter] == incoming_filter,
        do: socket.assigns[:work_filter] || incoming_filter,
        else: incoming_filter

    assigns = Map.merge(assigns, %{incoming_filter: incoming_filter, work_filter: filter})

    filter_changed? =
      socket.assigns[:work_filter] != assigns.work_filter or
        socket.assigns[:show_done] != assigns.show_done

    reset? =
      socket.assigns[:booking_id] != assigns.booking_id or
        socket.assigns[:unread_only] != assigns.unread_only or !socket.assigns[:loaded]

    recovered =
      if !socket.assigns[:loaded],
        do:
          CozyCheckoutWeb.MailOverview.recovered_draft(assigns, [
            assigns.id,
            assigns.id <> "-messages"
          ])

    socket = assign(socket, assigns)
    socket = if filter_changed?, do: assign(socket, page: 1), else: socket

    socket =
      if reset?,
        do:
          assign(socket,
            work_error: nil,
            loaded: true,
            composing: not is_nil(recovered),
            compose_message: recovered || "new",
            page: 1,
            search: "",
            selected: nil,
            selected_thread: nil,
            assignment_open: false,
            assignment_search: "",
            assignment_results: [],
            assignment_suggestions: [],
            assignment_error: nil,
            merge_search: "",
            merge_targets: []
          ),
        else: socket

    {:ok, load(socket)}
  end

  defp load(socket) do
    conversations =
      Conversations.list(
        socket.assigns.booking_id,
        socket.assigns.page,
        socket.assigns.search,
        socket.assigns.unread_only,
        socket.assigns.work_filter,
        socket.assigns.show_done
      )

    selected_thread =
      Enum.find(conversations.entries, &(&1.id == socket.assigns.selected)) ||
        socket.assigns[:selected_thread]

    assign(socket,
      conversations: conversations,
      contacts:
        CozyCheckout.Correspondence.Contacts.lookup(
          Enum.flat_map(conversations.entries, & &1.people)
        ),
      assignment_suggestions:
        if(socket.assigns[:assignment_open] && socket.assigns.selected,
          do: CozyCheckout.Correspondence.Suggestions.conversation(socket.assigns.selected),
          else: []
        ),
      selected_thread: selected_thread,
      revision: System.unique_integer([:positive])
    )
  end

  @impl true
  def handle_event("compose", _, socket),
    do:
      {:noreply,
       assign(socket,
         composing: true,
         compose_message: "new",
         selected: nil,
         assignment_open: false
       )}

  def handle_event("close-reply", _, socket),
    do: {:noreply, socket |> assign(composing: false) |> load()}

  def handle_event("open-thread", %{"id" => id}, socket) do
    case Enum.find(socket.assigns.conversations.entries, &(&1.id == id)) do
      nil ->
        {:noreply, load(socket)}

      thread ->
        {:noreply,
         assign(socket,
           selected: id,
           composing: false,
           assignment_open: false,
           selected_thread: thread,
           merge_targets: [],
           merge_search: ""
         )}
    end
  end

  def handle_event("close-thread", _, socket),
    do: {:noreply, socket |> assign(selected: nil, selected_thread: nil) |> load()}

  def handle_event("thread-search", %{"search" => search}, socket),
    do: {:noreply, socket |> assign(search: search, page: 1) |> load()}

  def handle_event("thread-page", %{"step" => step}, socket),
    do:
      {:noreply,
       socket
       |> assign(page: max(1, socket.assigns.page + if(step == "next", do: 1, else: -1)))
       |> load()}

  def handle_event("reply-thread", _, socket) do
    if socket.assigns.selected do
      send_update(CozyCheckoutWeb.CorrespondenceComponent,
        id: socket.assigns.id <> "-messages",
        reply_latest: true
      )
    end

    {:noreply, socket}
  end

  def handle_event("first-unread", _, socket) do
    if socket.assigns.selected do
      page = Conversations.first_unread_page(socket.assigns.selected, socket.assigns.booking_id)

      send_update(CozyCheckoutWeb.CorrespondenceComponent,
        id: socket.assigns.id <> "-messages",
        jump_page: page
      )
    end

    {:noreply, socket}
  end

  def handle_event("thread-read", _, socket) do
    if socket.assigns.selected do
      Conversations.mark_read(socket.assigns.selected, socket.assigns.booking_id)
      send(self(), :mail_changed)
    end

    {:noreply, load(socket)}
  end

  def handle_event("merge-search", %{"search" => search}, socket) do
    targets =
      if String.trim(search) == "",
        do: [],
        else:
          Conversations.list(:all, 1, search).entries
          |> Enum.reject(&(&1.id == socket.assigns.selected))

    {:noreply, assign(socket, merge_search: search, merge_targets: targets)}
  end

  def handle_event("merge-thread", %{"id" => id}, socket) do
    if socket.assigns.selected && Enum.any?(socket.assigns.merge_targets, &(&1.id == id)) do
      {:ok, _} = Threading.merge(socket.assigns.selected, id)
      send(self(), :mail_changed)

      {:noreply,
       socket
       |> assign(
         selected: id,
         selected_thread: Enum.find(socket.assigns.merge_targets, &(&1.id == id)),
         merge_targets: [],
         merge_search: ""
       )
       |> load()}
    else
      {:noreply, socket}
    end
  end

  def handle_event("thread-assignment", %{"id" => id}, socket) do
    thread =
      Enum.find(socket.assigns.conversations.entries, &(&1.id == id)) ||
        if(socket.assigns.selected == id, do: socket.assigns.selected_thread)

    if thread do
      {:noreply,
       socket
       |> assign(
         selected: id,
         selected_thread: thread,
         assignment_open: true,
         assignment_search: "",
         assignment_results: [],
         assignment_error: nil
       )
       |> load()}
    else
      {:noreply, load(socket)}
    end
  end

  def handle_event("close-thread-assignment", _, socket),
    do: {:noreply, assign(socket, assignment_open: false, assignment_error: nil)}

  def handle_event("thread-booking-search", %{"query" => query}, socket) do
    results =
      if String.trim(query) == "",
        do: [],
        else: CozyCheckout.Correspondence.search_bookings(query)

    {:noreply,
     assign(socket, assignment_search: query, assignment_results: results, assignment_error: nil)}
  end

  def handle_event("thread-assign-suggestion", %{"booking" => id}, socket) do
    if Enum.any?(socket.assigns.assignment_suggestions, &(&1.id == id)),
      do: assign_thread(socket, id, :suggestion),
      else: {:noreply, load(socket)}
  end

  def handle_event("thread-assign", %{"booking" => id}, socket) do
    if Enum.any?(socket.assigns.assignment_results, &(&1.id == id)),
      do: assign_thread(socket, id, :manual),
      else: {:noreply, load(socket)}
  end

  def handle_event("work-filter", %{"work" => filter}, socket) do
    if socket.assigns.id == "mail-conversations" do
      {:noreply,
       push_patch(socket,
         to:
           ~p"/admin/correspondence?#{%{scope: Conversations.scope(socket.assigns.booking_id), unread: socket.assigns.unread_only, work: filter, show_done: socket.assigns.show_done or filter == "done"}}"
       )}
    else
      {:noreply, socket |> assign(work_filter: filter, page: 1) |> load()}
    end
  end

  def handle_event("work-state", %{"conversation" => id, "state" => state}, socket),
    do: change_work(socket, id, %{work_state: state})

  def handle_event("cancel-reminder", %{"id" => id}, socket),
    do: change_work(socket, id, %{remind_at: nil})

  def handle_event("reminder", %{"conversation" => id, "at" => value}, socket) do
    case Workflow.parse_local(value) do
      {:ok, at} ->
        change_work(socket, id, %{remind_at: at})

      _ ->
        {:noreply,
         assign(socket, work_error: "Neplatný nebo nejednoznačný pražský čas. Zvolte jiný čas.")}
    end
  end

  defp assign_thread(socket, booking_id, mode) do
    if socket.assigns.selected && socket.assigns.assignment_open do
      case CozyCheckout.Correspondence.assign_conversation(
             socket.assigns.selected,
             socket.assigns.booking_id,
             booking_id,
             mode
           ) do
        {:ok, count} ->
          send(self(), :mail_changed)
          socket = assign(socket, assignment_open: false, assignment_error: nil)

          socket =
            if is_nil(socket.assigns.booking_id),
              do: assign(socket, selected: nil, selected_thread: nil),
              else: socket

          {:noreply, socket |> put_flash(:info, "Přiřazeno zpráv: #{count}.") |> load()}

        {:error, _} ->
          {:noreply,
           socket
           |> assign(
             assignment_error:
               "Rezervaci nyní nelze přiřadit. Vyberte aktuální návrh nebo vyhledejte jinou."
           )
           |> load()}
      end
    else
      {:noreply, socket}
    end
  end

  defp change_work(socket, id, attrs) do
    result = Workflow.change(id, socket.assigns.booking_id, attrs)
    send(self(), :mail_changed)

    error =
      if match?({:ok, _}, result),
        do: nil,
        else: "Změnu nelze uložit. Připomenutí vyžaduje budoucí čas a nevyřízený stav."

    socket =
      if is_nil(error) && socket.assigns.selected == id && socket.assigns.selected_thread do
        attrs = if attrs[:work_state] == "done", do: Map.put(attrs, :remind_at, nil), else: attrs
        assign(socket, selected_thread: Map.merge(socket.assigns.selected_thread, attrs))
      else
        socket
      end

    {:noreply, socket |> assign(work_error: error) |> load()}
  end

  defp reminder_label(at, local) do
    if DateTime.compare(at, DateTime.utc_now()) == :gt,
      do: "Odloženo do " <> Workflow.local(local),
      else: "Připomenutí: " <> Workflow.local(local)
  end

  defp subject(value) when value in [nil, ""], do: "Bez předmětu"
  defp subject(value), do: value

  defp state_icon("needs_reply"), do: "hero-chat-bubble-left-right"
  defp state_icon("waiting_guest"), do: "hero-clock"
  defp state_icon(_), do: "hero-check-circle"

  defp booking_label(booking) do
    arrival = booking["check_in_date"] |> Date.from_iso8601!() |> Calendar.strftime("%d.%m. %Y")

    departure =
      if booking["check_out_date"],
        do: booking["check_out_date"] |> Date.from_iso8601!() |> Calendar.strftime("%d.%m. %Y"),
        else: "neuvedeno"

    "#{booking["name"]} · #{arrival} – #{departure}"
  end

  defp assignment_label(candidate) do
    "#{candidate.name} · #{Calendar.strftime(candidate.check_in_date, "%d.%m. %Y")} – " <>
      if(candidate.check_out_date,
        do: Calendar.strftime(candidate.check_out_date, "%d.%m. %Y"),
        else: "neuvedeno"
      ) <>
      if Map.get(candidate, :status) == "completed", do: " · Dokončený pobyt", else: ""
  end

  attr :bookings, :list, required: true

  defp booking_links(assigns) do
    ~H"""
    <div :if={@bookings != []} class="mail-thread-bookings" aria-label="Přiřazené rezervace">
      <.link
        :for={booking <- @bookings}
        navigate={~p"/admin/bookings/#{booking["id"]}?communication=true#booking-email-history"}
        class="mail-booking-link"
        title={"Rezervace: #{booking_label(booking)}"}
      >
        <.icon name="hero-building-office-2" class="size-3.5 shrink-0" />
        <span class="truncate">Rezervace: {booking_label(booking)}</span>
      </.link>
    </div>
    """
  end

  defp filter_label(label, value, counts) do
    case Enum.find(counts, fn {key, _} -> to_string(key) == value end) do
      {_, count} -> "#{label} · #{count}"
      nil -> label
    end
  end

  attr :thread, :map, required: true
  attr :target, :any, required: true
  attr :prefix, :string, required: true

  defp work_form(assigns) do
    ~H"""
    <div class="mail-work-form">
      <form id={@prefix <> "work-state-#{@thread.id}"} phx-change="work-state" phx-target={@target}>
        <input type="hidden" name="conversation" value={@thread.id} />
        <.input
          type="select"
          id={@prefix <> "state-#{@thread.id}"}
          name="state"
          label="Stav vyřízení"
          value={@thread.work_state}
          options={Workflow.states()}
        />
      </form>
      <details
        :if={@thread.work_state != "done"}
        id={@prefix <> "reminder-options-#{@thread.id}"}
        phx-hook="ReservationDisclosure"
        class="mail-reminder-options"
      >
        <summary><.icon name="hero-bell" class="size-4" />Nastavit připomenutí</summary>
        <form
          id={@prefix <> "reminder-#{@thread.id}"}
          phx-submit="reminder"
          phx-target={@target}
        >
          <input type="hidden" name="conversation" value={@thread.id} />
          <.input
            type="datetime-local"
            id={@prefix <> "reminder-at-#{@thread.id}"}
            name="at"
            value=""
            label="Připomenout (Praha)"
            required
          />
          <button class="btn btn-sm mail-action mt-2" type="submit"><.icon
            name="hero-bell"
            class="size-4"
          />Připomenout</button>
        </form>
      </details>
      <button
        :if={@thread.remind_at}
        type="button"
        class="btn btn-sm mail-action"
        phx-click="cancel-reminder"
        phx-value-id={@thread.id}
        phx-target={@target}
      ><.icon name="hero-bell-slash" class="size-4" />Zrušit připomenutí</button>
    </div>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <section
      id={@id}
      class="mail-workspace"
      phx-hook="MailWorkspace"
      data-selected={if @composing, do: "compose", else: @selected}
      data-assignment-open={to_string(@assignment_open)}
      aria-label="Komunikace"
    >
      <div id={@id <> "-list"} class="mail-list-pane" aria-label="Seznam konverzací">
        <header class="mail-list-toolbar">
          <div class="flex flex-wrap items-center justify-between gap-3">
            <h3 class="font-semibold">Konverzace</h3>
            <button
              :if={@booking_id not in [nil, :all]}
              type="button"
              class="btn btn-sm btn-primary"
              phx-click="compose"
              phx-target={@myself}
            ><.icon name="hero-pencil-square" class="size-4" />Nový e-mail</button>
            <form id={@id <> "-work-filter"} phx-change="work-filter" phx-target={@myself}>
              <select
                name="work"
                class="select select-sm w-full max-w-48"
                aria-label="Filtr stavu práce"
              >
                <option
                  :for={
                    {label, value} <-
                      [{"Vše", "all"}] ++
                        Workflow.states() ++ [{"Odložené", "snoozed"}, {"Připomenutí", "due"}]
                  }
                  value={value}
                  selected={@work_filter == value}
                >
                  {filter_label(label, value, @work_counts)}
                </option>
              </select>
            </form>
          </div>
          <form
            id={@id <> "-search"}
            phx-change="thread-search"
            phx-target={@myself}
            class="mail-search"
          >
            <.icon name="hero-magnifying-glass" class="size-4" />
            <input
              type="search"
              name="search"
              value={@search}
              placeholder="Hledat v poště…"
              aria-label="Hledat adresu, předmět nebo datum"
              phx-debounce="300"
            />
          </form>
          <p :if={@work_error && !@selected} role="alert" class="text-error text-sm">{@work_error}</p>
        </header>
        <div class="mail-list-scroll">
          <div :if={@conversations.entries == []} class="mail-empty">
            <.icon name="hero-inbox" class="size-9" />
            <p>Žádné konverzace</p>
          </div>
          <article
            :for={thread <- @conversations.entries}
            id={"thread-#{thread.id}"}
            class={[
              "mail-thread",
              @selected == thread.id && "is-selected",
              thread.unread > 0 && "is-unread"
            ]}
          >
            <button
              type="button"
              data-open-thread
              phx-click="open-thread"
              phx-value-id={thread.id}
              phx-target={@myself}
              aria-current={if @selected == thread.id, do: "true", else: "false"}
              aria-controls={@id <> "-reader"}
              class="mail-thread-open"
            >
              <span class="flex items-center justify-between gap-2">
                <span
                  class="min-w-0 truncate font-semibold"
                  title={subject(thread.subject)}
                >{subject(thread.subject)}</span>
                <time
                  class="shrink-0 text-xs font-normal text-primary-400"
                  title={Calendar.strftime(thread.last_at, "%d.%m. %Y %H:%M")}
                >{Calendar.strftime(thread.last_at, "%d.%m. %Y")}</time>
              </span>
              <span class="flex min-w-0 items-center gap-2">
                <span :if={thread.unread > 0} class="mail-unread-dot" aria-hidden="true"></span>
                <span
                  class="truncate text-sm font-normal text-primary-400"
                  title={Enum.join(thread.participants, ", ")}
                >{Enum.map_join(
                  thread.people,
                  ", ",
                  &CozyCheckout.Correspondence.Contacts.label(&1, @contacts)
                )}</span>
                <span class="mail-count" title={"Zpráv: #{thread.total}"}><span class="sr-only">Zpráv: </span>{thread.total}</span>
                <span :if={thread.unread > 0} class="sr-only">Nepřečtených: {thread.unread}</span>
              </span>
              <span
                :if={thread.preview != ""}
                class="mail-thread-preview text-xs font-normal text-primary-400"
              >{thread.preview}</span>
            </button>
            <.booking_links bookings={thread.bookings} />
            <span :if={thread.has_draft} class="badge badge-sm badge-warning m-2"><.icon
              name="hero-pencil-square"
              class="size-3"
            />Rozepsaný koncept</span>
            <div class="mail-thread-footer">
              <span
                class={["mail-state", "mail-state-#{thread.work_state}"]}
                title={"#{Workflow.label(thread.work_state)} · #{Workflow.local(thread.changed_local)} · #{Workflow.source_label(thread.work_source)}"}
              >
                <.icon name={state_icon(thread.work_state)} class="size-3.5" />{Workflow.label(
                  thread.work_state
                )}
              </span>
              <span
                :if={thread.remind_at}
                class="mail-reminder"
                title={reminder_label(thread.remind_at, thread.remind_local)}
              >
                <.icon name="hero-bell" class="size-3.5" />{reminder_label(
                  thread.remind_at,
                  thread.remind_local
                )}
              </span>
              <span
                :if={thread.ambiguous || thread.header_errors > 0}
                title="Seskupení vyžaduje kontrolu"
                aria-label="Seskupení vyžaduje kontrolu"
              ><.icon name="hero-exclamation-triangle" class="size-4 text-warning-dark" /></span>
              <div
                id={"work-controls-#{thread.id}"}
                phx-hook="MailActionMenu"
                class="mail-work-controls"
              >
                <button
                  type="button"
                  popovertarget={"work-menu-#{thread.id}"}
                  aria-expanded="false"
                  class="mail-icon-button"
                  aria-label={"Další akce: #{subject(thread.subject)}"}
                  title="Další akce"
                >
                  <.icon name="hero-ellipsis-horizontal" class="size-4" />
                </button>
                <div id={"work-menu-#{thread.id}"} popover class="mail-action-panel mail-row-more">
                  <button
                    :if={thread.unassigned > 0}
                    type="button"
                    phx-click="thread-assignment"
                    phx-value-id={thread.id}
                    phx-target={@myself}
                    class="btn btn-sm mail-action"
                    title="Přiřadit nepřiřazené zprávy vlákna"
                  ><.icon name="hero-folder-arrow-down" class="size-4" />Přiřadit</button>
                  <.work_form thread={thread} target={@myself} prefix="" />
                </div>
              </div>
            </div>
          </article>
        </div>
        <footer class="mail-pagination">
          <button
            type="button"
            phx-click="thread-page"
            phx-value-step="previous"
            phx-target={@myself}
            disabled={@page == 1}
            class="mail-icon-button"
            aria-label="Novější konverzace"
            title="Novější konverzace"
          ><.icon name="hero-chevron-left" class="size-4" /></button>
          <span>Strana {@page}</span>
          <button
            type="button"
            phx-click="thread-page"
            phx-value-step="next"
            phx-target={@myself}
            disabled={!@conversations.has_more}
            class="mail-icon-button"
            aria-label="Starší konverzace"
            title="Starší konverzace"
          ><.icon name="hero-chevron-right" class="size-4" /></button>
        </footer>
      </div>
      <section id={@id <> "-reader"} class="mail-reader" aria-label="Detail konverzace">
        <div :if={@composing} class="mail-reader-scroll h-full p-4">
          <.live_component
            module={CozyCheckoutWeb.ReplyDraftComponent}
            id={
              if @compose_message == "new",
                do: @id <> "-compose",
                else: @id <> "-messages-draft-" <> @compose_message
            }
            message_id={@compose_message}
            booking_id={@booking_id}
            owner_id={@id}
            owner_module={__MODULE__}
            owner_target={@myself}
            refresh_token={@revision}
          />
        </div>
        <div :if={!@selected && !@composing} class="mail-empty mail-reader-empty">
          <span class="mail-empty-icon"><.icon name="hero-envelope-open" class="size-9" /></span>
          <h3 class="font-semibold text-primary-500">Vyberte konverzaci</h3>
        </div>
        <section :if={@selected} id={@id <> "-open"} class="mail-open-thread">
          <header class="mail-reader-header">
            <div class="flex min-w-0 items-center gap-3">
              <button
                type="button"
                phx-click="close-thread"
                phx-target={@myself}
                class="mail-icon-button"
                data-back-to-list
                aria-label="Zpět na seznam konverzací"
                title="Zpět na seznam"
              ><.icon name="hero-arrow-left" class="size-5" /></button>
              <h3 class="min-w-0 break-words text-lg font-semibold" tabindex="-1" data-reader-heading>
                {subject(@selected_thread.subject)}
              </h3>
            </div>
            <div class="mail-reader-actions">
              <button
                type="button"
                phx-click="reply-thread"
                phx-target={@myself}
                class="btn btn-sm mail-action"
              ><.icon name="hero-arrow-uturn-left" class="size-4" />Odpovědět</button>
              <details id={@id <> "-more"} phx-hook="ReservationDisclosure" class="mail-more">
                <summary class="btn btn-sm mail-action">
                  <.icon name="hero-ellipsis-horizontal" class="size-4" />Další
                </summary>
                <div class="mail-more-panel">
                  <.link
                    navigate={
                      ~p"/admin/correspondence/bookings/#{CozyCheckout.Correspondence.BookingCreations.token("conversation", @selected, @booking_id)}"
                    }
                    class="btn btn-sm mail-action"
                  >Vytvořit rezervaci</.link>
                  <button
                    type="button"
                    phx-click="thread-assignment"
                    phx-value-id={@selected}
                    phx-target={@myself}
                    disabled={@selected_thread.unassigned == 0}
                    class="btn btn-sm mail-action"
                    title="Přiřadit nepřiřazené zprávy vlákna"
                  ><.icon name="hero-folder-arrow-down" class="size-4" />Přiřadit vlákno</button>

                  <details
                    :if={@selected_thread}
                    id={@id <> "-work-controls"}
                    phx-hook="ReservationDisclosure"
                    class="mail-thread-repair"
                  >
                    <summary
                      class="mail-icon-button"
                      title="Stav a připomenutí"
                      aria-label="Stav a připomenutí"
                    >
                      <.icon name={state_icon(@selected_thread.work_state)} class="size-5" />
                    </summary>
                    <div class="mail-repair-form">
                      <.work_form thread={@selected_thread} target={@myself} prefix="reader-" />
                    </div>
                  </details>

                  <button
                    type="button"
                    phx-click="first-unread"
                    phx-target={@myself}
                    class="mail-icon-button"
                    title="Přejít na první nepřečtenou"
                    aria-label="Přejít na první nepřečtenou"
                  ><.icon name="hero-envelope" class="size-5" /><span class="sr-only">Přejít na první nepřečtenou</span></button>
                  <button
                    type="button"
                    phx-click="thread-read"
                    phx-target={@myself}
                    class="mail-icon-button"
                    title="Označit konverzaci přečtenou"
                    aria-label="Označit zobrazení konverzace přečtené"
                  ><.icon name="hero-envelope-open" class="size-5" /><span class="sr-only">Označit zobrazení konverzace přečtené</span></button>
                  <details
                    id={@id <> "-repair"}
                    phx-hook="ReservationDisclosure"
                    class="mail-thread-repair"
                  >
                    <summary
                      class="mail-icon-button"
                      title="Sloučit konverzace"
                      aria-label="Sloučit konverzace"
                    >
                      <.icon name="hero-link" class="size-5" />
                    </summary>
                    <div class="mail-repair-form">
                      <form id={@id <> "-merge-search"} phx-change="merge-search" phx-target={@myself}>
                        <.input
                          name="search"
                          value={@merge_search}
                          label="Sloučit s konverzací"
                          placeholder="Hledat konverzaci…"
                          phx-debounce="300"
                        />
                      </form>
                      <button
                        :for={target <- @merge_targets}
                        type="button"
                        phx-click="merge-thread"
                        phx-value-id={target.id}
                        phx-target={@myself}
                        class="btn btn-sm mail-action w-full justify-start mt-2"
                      ><.icon name="hero-link" class="size-4 shrink-0" /><span class="truncate">Sloučit s: {subject(
                        target.subject
                      )}</span></button>
                    </div>
                  </details>
                </div>
              </details>
            </div>
            <.booking_links bookings={@selected_thread.bookings} />
          </header>
          <p :if={@work_error} role="alert" class="p-3 text-error text-sm">{@work_error}</p>
          <div class="mail-reader-scroll">
            <section :if={@assignment_open} id={@id <> "-assignment"} class="mail-assignment-panel">
              <div class="flex flex-wrap items-center justify-between gap-3">
                <h4 class="font-semibold text-sm" tabindex="-1" data-assignment-heading>
                  Přiřadit nepřiřazené zprávy ({@selected_thread.unassigned})
                </h4>
                <button
                  type="button"
                  phx-click="close-thread-assignment"
                  phx-target={@myself}
                  class="mail-icon-button"
                  aria-label="Zavřít přiřazení vlákna"
                  title="Zavřít přiřazení vlákna"
                ><.icon name="hero-x-mark" class="size-4" /></button>
              </div>
              <p :if={@assignment_error} class="text-error text-sm" role="alert">
                {@assignment_error}
              </p>
              <div :if={@assignment_suggestions != []}>
                <p class="mb-2 text-xs font-semibold text-primary-400">Navržené rezervace</p>
                <button
                  :for={candidate <- Enum.take(@assignment_suggestions, 3)}
                  type="button"
                  phx-click="thread-assign-suggestion"
                  phx-value-booking={candidate.id}
                  phx-target={@myself}
                  class="mail-assignment-candidate"
                  title={assignment_label(candidate)}
                ><.icon name="hero-check" class="size-4 shrink-0" /><span class="min-w-0"><span class="block truncate">{assignment_label(
                  candidate
                )}</span><span class="text-xs text-primary-400">{if candidate.match_kind == "exact",
                  do: "Shoda adresy",
                  else: "Shoda organizační domény"} · Zpráv: {candidate.matched_messages}</span></span></button>
                <details
                  :if={length(@assignment_suggestions) > 3}
                  id={@id <> "-more-suggestions"}
                  phx-hook="ReservationDisclosure"
                >
                  <summary class="btn btn-sm mail-action my-2">
                    Další návrhy ({length(@assignment_suggestions) - 3})
                  </summary>
                  <button
                    :for={candidate <- Enum.drop(@assignment_suggestions, 3)}
                    type="button"
                    phx-click="thread-assign-suggestion"
                    phx-value-booking={candidate.id}
                    phx-target={@myself}
                    class="mail-assignment-candidate"
                  >{assignment_label(candidate)}</button>
                </details>
              </div>
              <p :if={@assignment_suggestions == []} class="text-sm text-primary-400">
                Žádný návrh. Vyhledejte rezervaci.
              </p>
              <form
                id={@id <> "-booking-search"}
                phx-change="thread-booking-search"
                phx-target={@myself}
              >
                <.input
                  name="query"
                  value={@assignment_search}
                  label="Vyhledat jinou rezervaci"
                  placeholder="Jméno, e-mail nebo datum…"
                  phx-debounce="300"
                />
              </form>
              <button
                :for={booking <- @assignment_results}
                type="button"
                phx-click="thread-assign"
                phx-value-booking={booking.id}
                phx-target={@myself}
                class="mail-assignment-candidate"
              ><.icon name="hero-folder-arrow-down" class="size-4 shrink-0" />{assignment_label(
                booking
              )}</button>
            </section>

            <.live_component
              module={CozyCheckoutWeb.CorrespondenceComponent}
              id={@id <> "-messages"}
              booking_id={@booking_id}
              conversation_id={@selected}
              browser_id={@id}
              unread_only={false}
              refresh_token={@revision}
            />
          </div>
        </section>
      </section>
    </section>
    """
  end
end
