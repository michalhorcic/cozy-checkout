defmodule CozyCheckoutWeb.ConversationBrowser do
  use CozyCheckoutWeb, :live_component
  alias CozyCheckout.Correspondence.{Conversations, Threading, Workflow}

  @impl true
  def update(%{reload: true}, socket), do: {:ok, load(socket)}

  def update(assigns, socket) do
    incoming_filter = Map.get(assigns, :work_filter, "all")

    filter =
      if socket.assigns[:incoming_filter] == incoming_filter,
        do: socket.assigns[:work_filter] || incoming_filter,
        else: incoming_filter

    assigns = Map.merge(assigns, %{incoming_filter: incoming_filter, work_filter: filter})

    reset? =
      socket.assigns[:work_filter] != assigns.work_filter or
        socket.assigns[:booking_id] != assigns.booking_id or
        socket.assigns[:unread_only] != assigns.unread_only or !socket.assigns[:loaded]

    socket = assign(socket, assigns)

    socket =
      if reset?,
        do:
          assign(socket,
            work_error: nil,
            loaded: true,
            page: 1,
            search: "",
            selected: nil,
            merge_search: "",
            merge_targets: []
          ),
        else: socket

    {:ok, load(socket)}
  end

  defp load(socket) do
    assign(socket,
      conversations:
        Conversations.list(
          socket.assigns.booking_id,
          socket.assigns.page,
          socket.assigns.search,
          socket.assigns.unread_only,
          socket.assigns.work_filter
        ),
      revision: System.unique_integer([:positive])
    )
  end

  @impl true
  def handle_event("open-thread", %{"id" => id}, socket) do
    if Enum.any?(socket.assigns.conversations.entries, &(&1.id == id)) do
      {:noreply, assign(socket, selected: id, merge_targets: [], merge_search: "")}
    else
      {:noreply, load(socket)}
    end
  end

  def handle_event("close-thread", _, socket),
    do: {:noreply, socket |> assign(selected: nil) |> load()}

  def handle_event("thread-search", %{"search" => search}, socket),
    do: {:noreply, socket |> assign(search: search, page: 1) |> load()}

  def handle_event("thread-page", %{"step" => step}, socket),
    do:
      {:noreply,
       socket
       |> assign(page: max(1, socket.assigns.page + if(step == "next", do: 1, else: -1)))
       |> load()}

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
      {:noreply, socket |> assign(selected: id, merge_targets: [], merge_search: "") |> load()}
    else
      {:noreply, socket}
    end
  end

  def handle_event("work-filter", %{"work" => filter}, socket) do
    {:noreply, socket |> assign(work_filter: filter, page: 1) |> load()}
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

  defp change_work(socket, id, attrs) do
    result = Workflow.change(id, socket.assigns.booking_id, attrs)
    send(self(), :mail_changed)

    error =
      if match?({:ok, _}, result),
        do: nil,
        else: "Změnu nelze uložit. Připomenutí vyžaduje budoucí čas a nevyřízený stav."

    {:noreply, socket |> assign(work_error: error) |> load()}
  end

  defp reminder_label(at, local) do
    if DateTime.compare(at, DateTime.utc_now()) == :gt,
      do: "Odloženo do " <> Workflow.local(local),
      else: "Připomenutí: " <> Workflow.local(local)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <section id={@id} class="space-y-4 my-4">
      <div class="flex flex-wrap items-center gap-2">
        <h3 class="font-semibold">Konverzace</h3>
        <form id={@id <> "-work-filter"} phx-change="work-filter" phx-target={@myself}>
          <label class="text-xs">
            Stav práce
            <select name="work" class="select select-sm" aria-label="Filtr stavu práce">
              <option
                :for={
                  {label, value} <-
                    [{"Vše", "all"}] ++
                      Workflow.states() ++ [{"Odložené", "snoozed"}, {"Připomenutí", "due"}]
                }
                value={value}
                selected={@work_filter == value}
              >
                {label}
              </option>
            </select>
          </label>
        </form>
      </div>
      <p :if={@work_error} role="alert" class="text-error text-sm">{@work_error}</p>
      <form id={@id <> "-search"} phx-change="thread-search" phx-target={@myself}>
        <.input
          name="search"
          value={@search}
          label="Hledat adresu, předmět nebo datum (RRRR-MM-DD)"
          phx-debounce="300"
        />
      </form>
      <p :if={@conversations.entries == []}>Žádné konverzace k zobrazení.</p>
      <article
        :for={thread <- @conversations.entries}
        id={"thread-#{thread.id}"}
        class="rounded-lg border p-3 space-y-1"
      >
        <div class="flex flex-wrap justify-between gap-2">
          <button
            type="button"
            phx-click="open-thread"
            phx-value-id={thread.id}
            phx-target={@myself}
            class="font-semibold text-left link"
          >{if thread.subject in [nil, ""], do: "Bez předmětu", else: thread.subject}</button>
          <span>{Calendar.strftime(thread.last_at, "%d.%m. %Y %H:%M")} (Praha)</span>
        </div>
        <p class="text-sm break-words">{Enum.join(thread.participants, ", ")}</p>
        <div class="flex flex-wrap items-center gap-2 text-xs">
          <span>Zpráv: {thread.total} · Nepřečtených: {thread.unread}</span>
          <span title={"Poslední změna: #{Workflow.local(thread.changed_local)} · Původ: #{Workflow.source_label(thread.work_source)}"}>{Workflow.label(
            thread.work_state
          )}</span>
          <span :if={thread.remind_at}>{reminder_label(thread.remind_at, thread.remind_local)} (Praha)</span>
          <details>
            <summary
              class="cursor-pointer link"
              aria-label={"Změnit stav a připomenutí: #{thread.subject}"}
            >
              Vyřízení
            </summary>
            <p>
              Společné pro obsluhu a celou konverzaci, nezávislé na přečtenosti. Nová příchozí pošta znovu otevře a zruší odložení.
            </p>
            <form id={"work-state-#{thread.id}"} phx-change="work-state" phx-target={@myself}>
              <input type="hidden" name="conversation" value={thread.id} />
              <.input
                type="select"
                id={"state-#{thread.id}"}
                name="state"
                label="Stav vyřízení"
                value={thread.work_state}
                options={Workflow.states()}
              />
            </form>
            <form
              :if={thread.work_state != "done"}
              id={"reminder-#{thread.id}"}
              phx-submit="reminder"
              phx-target={@myself}
            >
              <input type="hidden" name="conversation" value={thread.id} />
              <.input
                type="datetime-local"
                id={"reminder-at-#{thread.id}"}
                name="at"
                value=""
                label="Připomenout později (Europe/Prague)"
                required
              />
              <button class="btn btn-xs" type="submit">Uložit / změnit připomenutí</button>
            </form>
            <button
              :if={thread.remind_at}
              type="button"
              class="btn btn-xs"
              phx-click="cancel-reminder"
              phx-value-id={thread.id}
              phx-target={@myself}
            >Zrušit připomenutí</button>
            <p>
              Poslední změna: {Workflow.local(thread.changed_local)} · Původ: {Workflow.source_label(
                thread.work_source
              )}. PIN nerozlišuje jednotlivé pracovníky.
            </p>
          </details>
        </div>
        <p :if={length(thread.booking_ids) > 1} class="text-warning-dark">
          Konverzace zahrnuje více pobytů ({length(thread.booking_ids)}). Přiřazení je u jednotlivých zpráv.
        </p>
        <p :if={thread.ambiguous} class="text-warning-dark">
          Nejednoznačný identifikátor zprávy. Seskupení ověřte ručně.
        </p>
        <p :if={thread.pending_headers > 0} class="text-sm text-primary-400">
          Nedoplněné hlavičky: {thread.pending_headers}. Chybějící vazby lze doplnit z dostupné starší pošty.
        </p>
        <p :if={thread.header_errors > 0} class="text-sm text-warning-dark">
          Hlavičky nelze bezpečně doplnit u {thread.header_errors} zpráv. Původní obsah zůstal zachován.
        </p>
        <p class="truncate text-sm text-primary-400">{thread.preview}</p>
      </article>
      <div class="flex gap-3 items-center">
        <button
          type="button"
          phx-click="thread-page"
          phx-value-step="previous"
          phx-target={@myself}
          disabled={@page == 1}
          class="btn btn-sm"
        >Novější konverzace</button>
        <span>Strana {@page}</span>
        <button
          type="button"
          phx-click="thread-page"
          phx-value-step="next"
          phx-target={@myself}
          disabled={!@conversations.has_more}
          class="btn btn-sm"
        >Starší konverzace</button>
      </div>
      <section :if={@selected} id={@id <> "-open"} class="rounded-lg border p-3 space-y-3">
        <h3 class="font-semibold">Otevřená konverzace · od nejstarších zpráv</h3>
        <p :if={@booking_id != :all} class="text-sm">
          Zobrazené jsou zprávy odpovídající tomuto přehledu. Další pobyty otevřete v celé poště.
        </p>
        <p class="text-sm">
          Označení konverzace přečtené zahrnuje všechny příchozí zprávy odpovídající tomuto přehledu, i mimo aktuální stránku.
        </p>
        <div class="flex flex-wrap gap-2">
          <button type="button" phx-click="first-unread" phx-target={@myself} class="btn btn-sm">Přejít na první nepřečtenou</button>
          <button type="button" phx-click="thread-read" phx-target={@myself} class="btn btn-sm">Označit zobrazení konverzace přečtené</button>
          <button type="button" phx-click="close-thread" phx-target={@myself} class="btn btn-sm">Zavřít konverzaci</button>
        </div>
        <.live_component
          module={CozyCheckoutWeb.CorrespondenceComponent}
          id={@id <> "-messages"}
          booking_id={@booking_id}
          conversation_id={@selected}
          browser_id={@id}
          unread_only={false}
          refresh_token={@revision}
        />
        <details>
          <summary class="cursor-pointer font-semibold">
            Opravit seskupení: sloučit s jinou konverzací
          </summary>
          <p class="text-sm">
            Sloučení zachová obsah, přečtenost, přiřazení k pobytům i irelevanci všech zpráv. Může propojit více pobytů. Ruční opravu import nepřepíše.
          </p>
          <form id={@id <> "-merge-search"} phx-change="merge-search" phx-target={@myself}>
            <.input
              name="search"
              value={@merge_search}
              label="Vyhledat cílovou konverzaci"
              phx-debounce="300"
            />
          </form>
          <button
            :for={target <- @merge_targets}
            type="button"
            phx-click="merge-thread"
            phx-value-id={target.id}
            phx-target={@myself}
            class="btn btn-sm m-1"
          >Sloučit s: {target.subject} · {Calendar.strftime(target.last_at, "%d.%m. %Y")} · {target.total} zpráv</button>
        </details>
      </section>
    </section>
    """
  end
end
