defmodule CozyCheckoutWeb.CorrespondenceComponent do
  use CozyCheckoutWeb, :live_component
  alias CozyCheckout.Correspondence
  alias CozyCheckout.Correspondence.Suggestions

  @impl true
  def update(%{jump_page: page}, socket),
    do: {:ok, socket |> assign(page: page, bodies: %{}) |> load() |> focus_unread()}

  def update(%{close_reply: true}, socket), do: {:ok, assign(socket, reply_message: nil)}

  def update(%{reply_latest: true}, socket) do
    id =
      CozyCheckout.Correspondence.Drafts.latest(
        socket.assigns.conversation_id,
        socket.assigns.booking_id
      )

    {:ok, assign(socket, reply_message: id)}
  end

  def update(assigns, socket) do
    assigns =
      Map.merge(
        %{
          unread_only: false,
          refresh_token: nil,
          conversation_id: nil,
          browser_id: nil,
          booking_scope: assigns.booking_id not in [nil, :all]
        },
        assigns
      )

    recovered =
      if !socket.assigns[:scope_loaded],
        do: CozyCheckoutWeb.MailOverview.recovered_draft(assigns, [assigns.id])

    if socket.assigns[:scope_loaded] && socket.assigns.booking_id == assigns.booking_id &&
         socket.assigns.conversation_id == assigns.conversation_id do
      refresh? =
        Map.get(assigns, :refresh_token) != socket.assigns[:refresh_token] or
          assigns.unread_only != socket.assigns.unread_only

      filter_changed? = assigns.unread_only != socket.assigns.unread_only
      socket = assign(socket, assigns)
      socket = if filter_changed?, do: assign(socket, page: 1, bodies: %{}), else: socket
      {:ok, if(refresh?, do: load(socket), else: socket)}
    else
      {:ok,
       socket
       |> assign(assigns)
       |> assign(
         delete_error: nil,
         scope_loaded: true,
         reply_message: recovered,
         focus_message: nil,
         focus_token: nil,
         page: 1,
         search: "",
         bodies: %{},
         editing: nil,
         candidates: [],
         booking_search: "",
         selected_suggestions: %{}
       )
       |> load()}
    end
  end

  defp load(socket) do
    messages =
      Correspondence.list_messages(
        socket.assigns.booking_id,
        socket.assigns.page,
        socket.assigns.search,
        socket.assigns.unread_only,
        socket.assigns.conversation_id
      )

    proposals =
      Suggestions.list(Enum.map(messages.entries, & &1.id),
        reconsider: List.wrap(socket.assigns.editing)
      )

    assign(socket,
      messages: messages,
      contacts:
        CozyCheckout.Correspondence.Contacts.lookup(
          Enum.flat_map(messages.entries, &CozyCheckout.Correspondence.Contacts.people/1)
        ),
      proposals: proposals,
      matching_settings: Suggestions.settings(),
      selected_suggestions:
        Map.take(socket.assigns.selected_suggestions, Enum.map(messages.entries, & &1.id))
    )
  end

  @impl true
  def handle_event("compose", _, socket), do: {:noreply, assign(socket, reply_message: "new")}

  def handle_event("reply", %{"id" => id}, socket) do
    {:noreply, if(visible?(socket, id), do: assign(socket, reply_message: id), else: socket)}
  end

  def handle_event("close-reply", _, socket), do: {:noreply, assign(socket, reply_message: nil)}

  def handle_event("page", %{"step" => step}, socket) do
    page = max(1, socket.assigns.page + if(step == "next", do: 1, else: -1))
    {:noreply, socket |> assign(page: page, bodies: %{}, editing: nil) |> load()}
  end

  def handle_event("search", %{"search" => search}, socket),
    do: {:noreply, socket |> assign(search: search, page: 1, bodies: %{}, editing: nil) |> load()}

  def handle_event("toggle", %{"id" => id}, socket) do
    if visible?(socket, id) do
      bodies = socket.assigns.bodies

      bodies =
        if Map.has_key?(bodies, id),
          do: Map.delete(bodies, id),
          else: open_body(socket, id, bodies)

      {:noreply, socket |> assign(:bodies, bodies) |> refresh_read_metadata(id)}
    else
      {:noreply, load(socket)}
    end
  end

  def handle_event("read-state", %{"id" => id, "unread" => unread}, socket) do
    if visible?(socket, id) do
      Correspondence.set_unread(id, socket.assigns.booking_id, unread == "true")
      notify(socket)
    end

    {:noreply, load(socket)}
  end

  def handle_event("split-thread", %{"id" => id}, socket) do
    if visible?(socket, id) and socket.assigns.conversation_id do
      CozyCheckout.Correspondence.Threading.split(id, socket.assigns.conversation_id)
      notify(socket)
    end

    {:noreply, socket |> assign(bodies: %{}, editing: nil) |> load()}
  end

  def handle_event("edit", %{"id" => id}, socket) do
    {:noreply,
     if(visible?(socket, id),
       do:
         socket
         |> assign(
           editing: id,
           candidates: [],
           booking_search: "",
           focus_message: "assignment-editor-#{id}",
           focus_token: System.unique_integer([:positive])
         )
         |> load(),
       else: socket
     )}
  end

  def handle_event("cancel-assignment", _, socket),
    do: {:noreply, socket |> assign(editing: nil, candidates: [], booking_search: "") |> load()}

  def handle_event("bookings", %{"query" => query}, socket) do
    {:noreply,
     assign(socket, booking_search: query, candidates: Correspondence.search_bookings(query))}
  end

  def handle_event("assign", %{"booking" => booking}, socket) do
    correct(socket, socket.assigns.editing, booking)
  end

  def handle_event("choose-suggestion", %{"message_id" => id, "booking_id" => booking}, socket) do
    selected =
      if visible?(socket, id) and
           Enum.any?(Map.get(socket.assigns.proposals, id, []), &(&1.id == booking)),
         do: Map.put(socket.assigns.selected_suggestions, id, booking),
         else: Map.delete(socket.assigns.selected_suggestions, id)

    {:noreply, assign(socket, :selected_suggestions, selected)}
  end

  def handle_event("confirm-suggestion", %{"id" => id, "booking" => booking}, socket) do
    if visible?(socket, id) and
         Enum.any?(Map.get(socket.assigns.proposals, id, []), &(&1.id == booking)) do
      suggestion_result(
        socket,
        Suggestions.confirm(id, booking, replace_manual: socket.assigns.editing == id)
      )
    else
      suggestion_result(socket, {:error, :stale_suggestion})
    end
  end

  def handle_event("dismiss-suggestions", %{"id" => id}, socket) do
    if visible?(socket, id),
      do: suggestion_result(socket, Suggestions.dismiss(id)),
      else: {:noreply, load(socket)}
  end

  def handle_event("detach", %{"id" => id}, socket), do: correct(socket, id, nil)

  def handle_event("delete-message", %{"id" => id}, socket) do
    if visible?(socket, id) do
      case CozyCheckout.Correspondence.Deletions.request(id, socket.assigns.booking_id) do
        {:ok, _} ->
          if socket.assigns.browser_id,
            do:
              send_update(CozyCheckoutWeb.ConversationBrowser,
                id: socket.assigns.browser_id,
                deleted_message: true
              )

          send(self(), :mail_deleted)

          {:noreply,
           socket
           |> assign(bodies: %{}, editing: nil, reply_message: nil, delete_error: nil)
           |> load()}

        {:error, :delivery_pending} ->
          {:noreply,
           assign(socket,
             delete_error:
               "Zprávu zatím nelze smazat: probíhá odesílání nebo je nutné ověřit jeho výsledek."
           )}

        {:error, :copy_pending} ->
          {:noreply,
           assign(socket,
             delete_error:
               "Zprávu zatím nelze smazat: probíhá ukládání kopie nebo je nutné ověřit jeho výsledek."
           )}

        _ ->
          {:noreply,
           assign(socket,
             delete_error: "Zprávu se nepodařilo smazat. Obnovte poštu a zkuste to znovu."
           )}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_event("irrelevant", %{"id" => id}, socket) do
    if socket.assigns.booking_id in [nil, :all] and visible?(socket, id) do
      case Correspondence.mark_irrelevant(id) do
        {:ok, _} ->
          notify(socket)
          {:noreply, socket |> assign(bodies: %{}, editing: nil) |> load()}

        {:error, _} ->
          suggestion_result(socket, {:error, :stale_message})
      end
    else
      {:noreply, load(socket)}
    end
  end

  defp suggestion_result(socket, {:ok, _}) do
    notify(socket)
    {:noreply, socket |> assign(bodies: %{}, editing: nil) |> load()}
  end

  defp suggestion_result(socket, {:error, _}) do
    {:noreply,
     socket
     |> put_flash(
       :error,
       "Návrh už není platný nebo bylo přiřazení ručně změněno. Obnovili jsme nabídku."
     )
     |> load()}
  end

  defp correct(socket, id, booking) do
    if visible?(socket, id) do
      case Correspondence.assign_message(id, booking) do
        {:ok, _} ->
          notify(socket)
          {:noreply, socket |> assign(bodies: %{}, editing: nil, candidates: []) |> load()}

        {:error, _} ->
          {:noreply, put_flash(socket, :error, "Rezervaci nelze přiřadit. Vyhledejte jinou.")}
      end
    else
      {:noreply, load(socket)}
    end
  end

  defp focus_unread(socket) do
    message =
      Enum.find(socket.assigns.messages.entries, &(&1.unread and &1.direction == "incoming"))

    assign(socket,
      focus_message: if(message, do: "message-#{message.id}"),
      focus_token: System.unique_integer([:positive])
    )
  end

  defp notify(socket) do
    send(self(), :mail_changed)

    if socket.assigns.browser_id,
      do:
        send_update(CozyCheckoutWeb.ConversationBrowser,
          id: socket.assigns.browser_id,
          reload: true
        )
  end

  defp open_body(socket, id, bodies) do
    files = CozyCheckout.Correspondence.Attachments.load(id, socket.assigns.booking_id)
    body = Correspondence.get_content!(id, socket.assigns.booking_id)
    {:ok, _} = Correspondence.set_unread(id, socket.assigns.booking_id, false)
    notify(socket)
    Map.put(bodies, id, Map.put(body, :attachments, files))
  end

  defp refresh_read_metadata(socket, id) do
    messages = socket.assigns.messages

    entries =
      Enum.map(messages.entries, fn message ->
        if message.id == id and Map.has_key?(socket.assigns.bodies, id),
          do: %{message | unread: false},
          else: message
      end)

    assign(socket, :messages, %{messages | entries: entries})
  end

  defp visible?(socket, id), do: Enum.any?(socket.assigns.messages.entries, &(&1.id == id))

  defp selected_booking(id, proposals, selections) do
    candidates = Map.get(proposals, id, [])
    selected = selections[id]

    cond do
      Enum.any?(candidates, &(&1.id == selected)) -> selected
      length(candidates) == 1 and hd(candidates).total == 1 -> hd(candidates).id
      true -> ""
    end
  end

  defp candidate_label(candidate) do
    "#{candidate.name} · #{Calendar.strftime(candidate.check_in_date, "%d.%m. %Y")} – " <>
      if(candidate.check_out_date,
        do: Calendar.strftime(candidate.check_out_date, "%d.%m. %Y"),
        else: "odjezd neuveden"
      ) <>
      if(candidate.status == "completed", do: " · Dokončený pobyt", else: "")
  end

  defp suggestion_reason(message_id, proposals, selections, settings) do
    selected = selected_booking(message_id, proposals, selections)
    candidate = Enum.find(proposals[message_id], &(&1.id == selected))

    reason =
      case candidate do
        %{match_kind: "exact"} ->
          "Shodná adresa protistrany"

        %{match_kind: "domain", domain: domain} ->
          "Shodná organizační doména #{domain} (slabší vodítko)"

        _ ->
          "Shodná adresa nebo organizační doména; vyberte pobyt"
      end

    "#{reason}; datum zprávy od #{settings.days_before} dní před příjezdem do #{settings.days_after} dní po odjezdu."
  end

  defp address(value) do
    if value["name"] in [nil, ""],
      do: value["address"],
      else: "#{value["name"]} <#{value["address"]}>"
  end

  attr :message_id, :string, required: true
  attr :candidates, :list, required: true
  attr :selected, :string, required: true
  attr :target, :any, required: true
  attr :dismissible, :boolean, default: true

  defp proposal_picker(assigns) do
    ~H"""
    <div id={"suggestions-#{@message_id}"} class="mail-message-proposal">
      <div class="min-w-0 flex-1">
        <p class="mb-1 text-xs font-semibold text-primary-400">Navržená rezervace</p>
        <p :if={length(@candidates) == 1} class="text-sm break-words">
          {candidate_label(hd(@candidates))}
        </p>
        <p
          :if={length(@candidates) == 1}
          class="text-xs text-primary-400"
          title={hd(@candidates).email}
        >
          {if hd(@candidates).match_kind == "exact",
            do: "Shoda adresy",
            else: "Shoda organizační domény"}
        </p>
        <form
          :if={length(@candidates) > 1}
          id={"suggestion-choice-#{@message_id}"}
          phx-change="choose-suggestion"
          phx-target={@target}
        >
          <input type="hidden" name="message_id" value={@message_id} />
          <select
            name="booking_id"
            class="select select-sm w-full min-w-0"
            aria-label="Vybrat navrženou rezervaci"
          >
            <option value="" selected={@selected == ""}>
              Vyberte rezervaci ({hd(@candidates).total})
            </option>
            <option
              :for={candidate <- @candidates}
              value={candidate.id}
              selected={@selected == candidate.id}
            >
              {candidate_label(candidate)} · {if candidate.match_kind == "exact",
                do: "Shoda adresy",
                else: "Shoda domény"}
            </option>
          </select>
        </form>
      </div>
      <button
        type="button"
        phx-click="confirm-suggestion"
        phx-value-id={@message_id}
        phx-value-booking={@selected}
        phx-target={@target}
        disabled={@selected == ""}
        class="btn btn-sm mail-action"
        title="Potvrdit přiřazení"
        aria-label="Potvrdit přiřazení"
      ><.icon name="hero-check" class="size-4" />Potvrdit přiřazení</button>
      <button
        :if={@dismissible}
        type="button"
        phx-click="dismiss-suggestions"
        phx-value-id={@message_id}
        phx-target={@target}
        class="mail-icon-button"
        title="Odmítnout návrhy"
        aria-label="Odmítnout návrhy"
      ><.icon name="hero-x-mark" class="size-4" /></button>
    </div>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <section
      id={@id}
      phx-hook="ConversationFocus"
      data-focus-message={@focus_message}
      data-focus-token={@focus_token}
      class={["space-y-3", if(@conversation_id, do: "mail-messages", else: "my-4")]}
    >
      <p :if={@delete_error} role="alert" class="text-error text-sm">{@delete_error}</p>
      <.live_component
        :if={@reply_message}
        module={CozyCheckoutWeb.ReplyDraftComponent}
        id={@id <> "-draft-" <> @reply_message}
        message_id={@reply_message}
        booking_id={@booking_id}
        owner_id={@id}
        owner_target={@myself}
        refresh_token={@refresh_token}
      />
      <button
        :if={@booking_scope && is_nil(@conversation_id)}
        type="button"
        phx-click="compose"
        phx-target={@myself}
        class="btn btn-sm btn-primary"
      ><.icon name="hero-pencil-square" class="size-4" />Nový e-mail</button>
      <h3 :if={@booking_scope && is_nil(@conversation_id)} class="font-semibold">Korespondence</h3>
      <.link
        :if={@booking_scope && is_nil(@conversation_id)}
        navigate={~p"/admin/correspondence"}
        class="btn btn-sm mail-action"
      ><.icon name="hero-inbox" class="size-4" />Nepřiřazené zprávy</.link>
      <form
        :if={!@booking_scope && is_nil(@conversation_id)}
        id="message-search"
        phx-change="search"
        phx-target={@myself}
      >
        <.input
          id="correspondence-search"
          name="search"
          value={@search}
          label="Hledat v poště"
          placeholder="Adresa, předmět nebo datum…"
          phx-debounce="300"
        />
      </form>
      <p :if={is_nil(@booking_id) && !@matching_settings} class="text-sm">
        Návrhy nejsou dostupné kvůli neplatnému nastavení časového okna.
      </p>
      <section
        :if={is_nil(@booking_id) && @matching_settings && is_nil(@conversation_id)}
        id="assignment-suggestions"
        class="rounded-lg border border-secondary-200 bg-white"
      >
        <header class="flex items-center justify-between border-b border-secondary-200 px-3 py-2">
          <h3 class="font-semibold">
            Návrhy k přiřazení <span class="text-primary-400">({map_size(@proposals)})</span>
          </h3>
          <span class="text-xs text-primary-400">Na této stránce</span>
        </header>
        <p :if={map_size(@proposals) == 0} class="px-3 py-4 text-sm text-primary-400">
          Žádné návrhy.
        </p>
        <article
          :for={message <- @messages.entries}
          :if={Map.has_key?(@proposals, message.id) && @editing != message.id}
          id={"message-#{message.id}"}
          tabindex="-1"
          class="border-b border-secondary-100 last:border-b-0"
        >
          <div
            id={"suggestions-#{message.id}"}
            class="grid gap-3 p-3 lg:grid-cols-[minmax(0,1fr)_minmax(15rem,1fr)_auto] lg:items-center"
          >
            <div class="min-w-0">
              <div class="flex items-center gap-2">
                <span :if={message.unread} class="badge badge-info">Nepřečtená</span>
              </div>
              <button
                type="button"
                class="mail-message-toggle flex-col gap-1 w-full"
                phx-click="toggle"
                phx-value-id={message.id}
                phx-target={@myself}
                aria-expanded={to_string(Map.has_key?(@bodies, message.id))}
                aria-controls={"body-#{message.id}"}
                title="Číst zprávu"
              >
                <span class="block max-w-full truncate font-semibold">{if message.subject in [nil, ""],
                  do: "Bez předmětu",
                  else: message.subject}</span>
                <span
                  class="block max-w-full truncate text-xs text-primary-400"
                  title={address(message.sender)}
                >
                  {Calendar.strftime(message.local_time, "%d.%m. %Y %H:%M")} · {if message.direction ==
                                                                                     "incoming",
                                                                                   do: "Příchozí",
                                                                                   else: "Odchozí"} · {address(
                    message.sender
                  )}
                </span>
              </button>
              <.live_component
                :for={person <- CozyCheckout.Correspondence.Contacts.people(message)}
                :if={
                  is_nil(@contacts[CozyCheckout.Correspondence.Contacts.normalize(person["address"])])
                }
                module={CozyCheckoutWeb.MailContactComponent}
                id={@id <> "-contact-" <> message.id <> "-" <> Base.url_encode64(person["address"] || "")}
                person={person}
              />
            </div>
            <p :if={hd(@proposals[message.id]).total == 1} class="min-w-0 text-sm">
              {candidate_label(hd(@proposals[message.id]))}
            </p>
            <form
              :if={hd(@proposals[message.id]).total > 1}
              id={"suggestion-choice-#{message.id}"}
              class="min-w-0"
              phx-change="choose-suggestion"
              phx-target={@myself}
            >
              <input type="hidden" name="message_id" value={message.id} />
              <select
                id={"suggestion-booking-#{message.id}"}
                name="booking_id"
                class="select select-bordered min-w-0 w-full text-sm"
                aria-label={"Pobyt pro zprávu #{message.subject}"}
              >
                <option
                  :if={hd(@proposals[message.id]).total > 1}
                  value=""
                  selected={selected_booking(message.id, @proposals, @selected_suggestions) == ""}
                >
                  Vyberte pobyt ({hd(@proposals[message.id]).total} shod)
                </option>
                <option
                  :for={candidate <- @proposals[message.id]}
                  value={candidate.id}
                  selected={
                    selected_booking(message.id, @proposals, @selected_suggestions) == candidate.id
                  }
                >
                  {candidate_label(candidate)}
                </option>
              </select>
              <p :if={hd(@proposals[message.id]).total > 30} class="text-xs text-primary-400">
                Zobrazeno prvních 30 shod.
              </p>
            </form>
            <div class="flex items-center gap-1">
              <button
                type="button"
                phx-click="edit"
                phx-value-id={message.id}
                phx-target={@myself}
                class="btn btn-sm mail-action"
              ><.icon name="hero-folder-arrow-down" class="size-4" />Přiřadit mail</button>
              <button
                type="button"
                class="btn btn-ghost btn-sm btn-square"
                title={
                  suggestion_reason(message.id, @proposals, @selected_suggestions, @matching_settings)
                }
                aria-label={"Důvod návrhu: #{suggestion_reason(message.id, @proposals, @selected_suggestions, @matching_settings)}"}
              ><.icon name="hero-information-circle" class="size-4" /></button>
              <button
                type="button"
                class="btn btn-sm btn-square bg-success-light text-success-dark"
                title="Potvrdit přiřazení"
                aria-label="Potvrdit přiřazení"
                disabled={selected_booking(message.id, @proposals, @selected_suggestions) == ""}
                phx-click="confirm-suggestion"
                phx-value-id={message.id}
                phx-value-booking={selected_booking(message.id, @proposals, @selected_suggestions)}
                phx-target={@myself}
              ><.icon name="hero-check" class="size-5" /></button>
              <button
                type="button"
                class="btn btn-ghost btn-sm btn-square"
                title="Odmítnout návrhy pro tuto zprávu"
                aria-label="Odmítnout návrhy pro tuto zprávu"
                phx-click="dismiss-suggestions"
                phx-value-id={message.id}
                phx-target={@myself}
              ><.icon name="hero-x-mark" class="size-5" /></button>
              <details class="dropdown dropdown-end">
                <summary
                  class="btn btn-ghost btn-sm btn-square list-none"
                  aria-label="Další možnosti zprávy"
                  title="Další možnosti"
                >
                  <.icon name="hero-ellipsis-vertical" class="size-4" />
                </summary>
                <div class="dropdown-content z-10 rounded-lg border border-secondary-200 bg-white p-2 shadow">
                  <button
                    type="button"
                    class="btn btn-ghost btn-sm whitespace-nowrap"
                    phx-click="irrelevant"
                    phx-value-id={message.id}
                    phx-target={@myself}
                  >Nesouvisí s rezervacemi</button>
                </div>
              </details>
            </div>
          </div>
          <div
            :if={Map.has_key?(@bodies, message.id)}
            class="space-y-2 border-t border-secondary-100 bg-secondary-50 p-3"
          >
            <p class="break-words text-sm">
              Od: {address(message.sender)} · Komu: {Enum.map_join(
                message.recipients,
                ", ",
                &address/1
              )}
            </p>
            <div class="mail-message-content">
              <div id={"body-#{message.id}"} class="font-sans text-sm">
                <CozyCheckoutWeb.MailRichText.message
                  id={"body-#{message.id}-content"}
                  text={@bodies[message.id].text}
                  html={@bodies[message.id].html}
                />
              </div>
              <aside
                :if={@bodies[message.id].attachments != [] || message.has_attachments}
                class="mail-attachment-panel"
                aria-label="Přílohy zprávy"
              >
                <h4 class="text-sm font-semibold">Přílohy</h4>
                <CozyCheckoutWeb.MailAttachments.files
                  items={@bodies[message.id].attachments}
                  scope={@booking_id}
                  expected={message.has_attachments}
                />
              </aside>
            </div>
          </div>
        </article>
      </section>
      <h3
        :if={
          is_nil(@conversation_id) && !@booking_scope &&
            Enum.any?(@messages.entries, &(!Map.has_key?(@proposals, &1.id)))
        }
        class="pt-3 font-semibold"
      >
        {if @booking_id == :all, do: "Zprávy", else: "Ostatní nepřiřazené zprávy"}
      </h3>
      <p :if={@messages.entries == []}>Žádné zprávy k zobrazení.</p>
      <article
        :for={message <- @messages.entries}
        :if={
          @booking_id != nil || @conversation_id != nil || @editing == message.id ||
            !Map.has_key?(@proposals, message.id)
        }
        id={"message-#{message.id}"}
        tabindex="-1"
        class={["mail-message space-y-3", message.direction == "outgoing" && "is-outgoing"]}
      >
        <header class="mail-message-header">
          <button
            type="button"
            phx-click="toggle"
            phx-value-id={message.id}
            phx-target={@myself}
            aria-expanded={to_string(Map.has_key?(@bodies, message.id))}
            aria-controls={"body-#{message.id}"}
            class="mail-message-toggle"
          >
            <span
              class="mail-message-avatar"
              title={if message.direction == "incoming", do: "Příchozí", else: "Odchozí"}
            >
              <.icon
                name={
                  if message.direction == "incoming",
                    do: "hero-arrow-down-left",
                    else: "hero-arrow-up-right"
                }
                class="size-4"
              />
            </span>
            <span class="min-w-0 flex-1">
              <span class="block break-words text-sm font-semibold">
                {if message.subject in [nil, ""], do: "Bez předmětu", else: message.subject}
              </span>
              <span
                class="block text-sm text-primary-400"
                title={
                  Enum.map_join(
                    CozyCheckout.Correspondence.Contacts.people(message),
                    ", ",
                    &address/1
                  )
                }
              >
                {if message.direction == "incoming", do: "Od: ", else: "Komu: "}{Enum.map_join(
                  CozyCheckout.Correspondence.Contacts.people(message),
                  ", ",
                  &CozyCheckout.Correspondence.Contacts.label(&1, @contacts)
                )}
              </span>
              <span :if={message.has_draft} class="badge badge-sm badge-warning">Rozepsaný koncept</span>
              <time class="mt-1 block text-xs text-primary-400">{Calendar.strftime(
                message.local_time,
                "%d.%m. %Y %H:%M"
              )}</time>
              <span
                :if={!Map.has_key?(@bodies, message.id) && message.preview != ""}
                class="mail-message-preview mt-2 text-sm font-normal text-primary-400"
              >
                {message.preview}
              </span>
            </span>
            <span :if={message.unread} class="mail-unread-dot mt-2" title="Nepřečtená"><span class="sr-only">Nepřečtená</span></span>
            <.icon
              name={
                if Map.has_key?(@bodies, message.id), do: "hero-chevron-up", else: "hero-chevron-down"
              }
              class="size-4 shrink-0"
            />
          </button>
          <.live_component
            :for={person <- CozyCheckout.Correspondence.Contacts.people(message)}
            :if={is_nil(@contacts[CozyCheckout.Correspondence.Contacts.normalize(person["address"])])}
            module={CozyCheckoutWeb.MailContactComponent}
            id={@id <> "-contact-" <> message.id <> "-" <> Base.url_encode64(person["address"] || "")}
            person={person}
          />
        </header>
        <div class="mail-message-actions">
          <div class="flex flex-wrap items-center gap-1">
            <button
              type="button"
              phx-click="reply"
              phx-value-id={message.id}
              phx-target={@myself}
              class="btn btn-sm mail-action"
            ><.icon name="hero-arrow-uturn-left" class="size-4" />Odpovědět</button>
            <.link
              :if={@booking_id == :all && message.booking_id}
              navigate={
                ~p"/admin/bookings/#{message.booking_id}?communication=true#booking-email-history"
              }
              class="mail-icon-button"
              title="Komunikace rezervace"
              aria-label="Komunikace rezervace"
            ><.icon name="hero-building-office-2" class="size-4" /></.link>
          </div>
          <div
            id={@id <> "-more-" <> message.id}
            phx-hook="MailActionMenu"
            class="mail-message-menu"
          >
            <button
              type="button"
              class="mail-icon-button"
              popovertarget={@id <> "-menu-" <> message.id}
              aria-expanded="false"
              aria-label="Další možnosti zprávy"
              title="Další možnosti zprávy"
            >
              <.icon name="hero-ellipsis-horizontal" class="size-4" />
            </button>
            <div id={@id <> "-menu-" <> message.id} popover class="mail-action-panel">
              <button
                type="button"
                phx-click="edit"
                phx-value-id={message.id}
                phx-target={@myself}
                class="btn btn-sm mail-action"
              ><.icon name="hero-folder-arrow-down" class="size-4" />{if message.booking_id,
                do: "Změnit přiřazení",
                else: "Přiřadit mail"}</button>
              <.link
                navigate={
                  ~p"/admin/correspondence/bookings/#{CozyCheckout.Correspondence.BookingCreations.token("message", message.id, @booking_id)}"
                }
                class="btn btn-sm mail-action"
              >Vytvořit rezervaci</.link>

              <button
                :if={@booking_scope}
                type="button"
                phx-click="detach"
                phx-value-id={message.id}
                phx-target={@myself}
                class="btn btn-sm mail-action"
              ><.icon name="hero-link-slash" class="size-4" />Odpojit</button>
              <button
                :if={@conversation_id}
                type="button"
                phx-click="split-thread"
                phx-value-id={message.id}
                phx-target={@myself}
                class="btn btn-sm mail-action"
              ><.icon name="hero-arrows-pointing-out" class="size-4" />Oddělit do nového vlákna</button>
              <button
                :if={!@booking_scope}
                type="button"
                phx-click="irrelevant"
                phx-value-id={message.id}
                phx-target={@myself}
                class="btn btn-sm mail-action"
              ><.icon name="hero-archive-box" class="size-4" />Nesouvisí s rezervacemi</button>
              <button
                type="button"
                class="btn btn-sm mail-action text-error"
                phx-click="delete-message"
                phx-value-id={message.id}
                phx-target={@myself}
                data-confirm="Trvale smazat tento e-mail z Cozy Checkoutu i všechny jeho známé kopie na serveru? Rozepsaná odpověď se také zahodí."
              >
                <.icon name="hero-trash" class="size-4" />Smazat
              </button>
            </div>
          </div>
        </div>
        <.proposal_picker
          :if={Map.has_key?(@proposals, message.id)}
          message_id={message.id}
          candidates={@proposals[message.id]}
          selected={selected_booking(message.id, @proposals, @selected_suggestions)}
          target={@myself}
          dismissible={!message.manual_decision}
        />
        <div
          :if={Map.has_key?(@bodies, message.id)}
          id={"body-#{message.id}"}
          class="mail-message-body break-words font-sans"
        >
          <div class="mail-message-content">
            <div class="min-w-0">
              <CozyCheckoutWeb.MailRichText.message
                id={"body-#{message.id}-content"}
                text={@bodies[message.id].text}
                html={@bodies[message.id].html}
              />
            </div>
            <aside
              :if={@bodies[message.id].attachments != [] || message.has_attachments}
              class="mail-attachment-panel"
              aria-label="Přílohy zprávy"
            >
              <h4 class="text-sm font-semibold">Přílohy</h4>
              <CozyCheckoutWeb.MailAttachments.files
                items={@bodies[message.id].attachments}
                scope={@booking_id}
                expected={message.has_attachments}
              />
            </aside>
          </div>
        </div>
        <div
          :if={@editing == message.id}
          id={"assignment-editor-#{message.id}"}
          tabindex="-1"
          class="rounded-lg border border-secondary-200 p-3 space-y-3"
        >
          <div class="flex items-center justify-between gap-2">
            <span class="text-sm font-semibold">Vyhledat rezervaci</span>
            <button
              type="button"
              phx-click="cancel-assignment"
              phx-target={@myself}
              class="mail-icon-button"
              aria-label="Zavřít přiřazení"
              title="Zavřít přiřazení"
            ><.icon name="hero-x-mark" class="size-4" /></button>
          </div>
          <form id="booking-message-search" phx-change="bookings" phx-target={@myself}>
            <.input
              id="correspondence-booking-query"
              name="query"
              value={@booking_search}
              label="Přiřadit k rezervaci"
              placeholder="Jméno, e-mail nebo datum…"
              phx-debounce="300"
            />
          </form>
          <button
            :for={booking <- @candidates}
            type="button"
            phx-click="assign"
            phx-value-booking={booking.id}
            phx-target={@myself}
            class="btn btn-sm mail-action m-1"
          >{booking.name} · {Calendar.strftime(booking.check_in_date, "%d.%m. %Y")} – {if booking.check_out_date,
            do: Calendar.strftime(booking.check_out_date, "%d.%m. %Y"),
            else: "neuvedeno"}</button>
        </div>
      </article>
      <div class="flex gap-3 items-center">
        <button
          type="button"
          disabled={@page == 1}
          phx-click="page"
          phx-value-step="previous"
          phx-target={@myself}
          class="btn btn-sm"
        >{if @conversation_id, do: "Dřívější zprávy", else: "Novější"}</button>
        <span>Strana {@page}</span>
        <button
          type="button"
          disabled={!@messages.has_more}
          phx-click="page"
          phx-value-step="next"
          phx-target={@myself}
          class="btn btn-sm"
        >{if @conversation_id, do: "Další zprávy", else: "Starší"}</button>
      </div>
    </section>
    """
  end
end
