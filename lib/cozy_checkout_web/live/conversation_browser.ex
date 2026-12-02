defmodule CozyCheckoutWeb.ConversationBrowser do
  use CozyCheckoutWeb, :live_component
  alias CozyCheckout.Correspondence.{Conversations, Threading}

  @impl true
  def update(%{reload: true}, socket), do: {:ok, load(socket)}

  def update(assigns, socket) do
    reset? =
      socket.assigns[:booking_id] != assigns.booking_id or
        socket.assigns[:unread_only] != assigns.unread_only or !socket.assigns[:loaded]

    socket = assign(socket, assigns)

    socket =
      if reset?,
        do:
          assign(socket,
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
          socket.assigns.unread_only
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

  @impl true
  def render(assigns) do
    ~H"""
    <section id={@id} class="space-y-4 my-4">
      <h3 class="font-semibold">Konverzace</h3>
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
        <p class="text-sm">Zpráv: {thread.total} · Nepřečtených: {thread.unread}</p>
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
