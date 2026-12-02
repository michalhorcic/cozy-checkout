defmodule CozyCheckoutWeb.CorrespondenceComponent do
  use CozyCheckoutWeb, :live_component
  alias CozyCheckout.Correspondence

  @impl true
  def update(assigns, socket) do
    if socket.assigns[:scope_loaded] && socket.assigns.booking_id == assigns.booking_id do
      refresh? = Map.get(assigns, :refresh_token) != socket.assigns[:refresh_token]
      socket = assign(socket, assigns)
      {:ok, if(refresh?, do: load(socket), else: socket)}
    else
      {:ok,
       socket
       |> assign(assigns)
       |> assign(
         scope_loaded: true,
         page: 1,
         search: "",
         bodies: %{},
         editing: nil,
         candidates: [],
         booking_search: ""
       )
       |> load()}
    end
  end

  defp load(socket) do
    assign(
      socket,
      :messages,
      Correspondence.list_messages(
        socket.assigns.booking_id,
        socket.assigns.page,
        socket.assigns.search
      )
    )
  end

  @impl true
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
          else: Map.put(bodies, id, Correspondence.get_body!(id, socket.assigns.booking_id))

      {:noreply, assign(socket, :bodies, bodies)}
    else
      {:noreply, load(socket)}
    end
  end

  def handle_event("edit", %{"id" => id}, socket) do
    {:noreply,
     if(visible?(socket, id),
       do: assign(socket, editing: id, candidates: [], booking_search: ""),
       else: socket
     )}
  end

  def handle_event("bookings", %{"query" => query}, socket) do
    {:noreply,
     assign(socket, booking_search: query, candidates: Correspondence.search_bookings(query))}
  end

  def handle_event("assign", %{"booking" => booking}, socket) do
    correct(socket, socket.assigns.editing, booking)
  end

  def handle_event("detach", %{"id" => id}, socket), do: correct(socket, id, nil)

  defp correct(socket, id, booking) do
    if visible?(socket, id) do
      case Correspondence.assign_message(id, booking) do
        {:ok, _} ->
          {:noreply, socket |> assign(bodies: %{}, editing: nil, candidates: []) |> load()}

        {:error, _} ->
          {:noreply, put_flash(socket, :error, "Rezervaci nelze přiřadit. Vyhledejte jinou.")}
      end
    else
      {:noreply, load(socket)}
    end
  end

  defp visible?(socket, id), do: Enum.any?(socket.assigns.messages.entries, &(&1.id == id))

  defp address(value) do
    if value["name"] in [nil, ""],
      do: value["address"],
      else: "#{value["name"]} <#{value["address"]}>"
  end

  @impl true
  def render(assigns) do
    ~H"""
    <section id={@id} class="space-y-3 my-4">
      <h3 class="font-semibold">Korespondence</h3>
      <.link :if={@booking_id} navigate={~p"/admin/correspondence"} class="link">Nepřiřazené zprávy</.link>
      <form :if={!@booking_id} id="message-search" phx-change="search" phx-target={@myself}>
        <.input
          id="correspondence-search"
          name="search"
          value={@search}
          label="Hledat adresu, předmět nebo datum (RRRR-MM-DD)"
          phx-debounce="300"
        />
      </form>
      <p :if={@messages.entries == []}>Žádné zprávy k zobrazení.</p>
      <article
        :for={message <- @messages.entries}
        id={"message-#{message.id}"}
        class="border rounded-lg p-3 space-y-2"
      >
        <p class="font-semibold">
          {if message.direction == "incoming", do: "Příchozí", else: "Odchozí"} · {Calendar.strftime(
            message.local_time,
            "%d.%m. %Y %H:%M"
          )} (Praha)
        </p>
        <p class="break-words">Od: {address(message.sender)}</p>
        <p class="break-words">
          Komu: {if message.recipients == [],
            do: "Neuvedeno v hlavičce",
            else: Enum.map_join(message.recipients, ", ", &address/1)}
        </p>
        <p class="font-semibold break-words">{message.subject}</p>
        <p
          :if={message.encoding_repaired}
          class="rounded border border-warning p-2 text-sm"
          role="note"
        >
          Zpráva obsahovala neplatné znaky. Nečitelné sekvence jsou nahrazené symbolem �;
          přesné znění ověřte v původním e-mailu.
        </p>
        <p :if={message.has_attachments}>Obsahuje přílohy – dostupné v původní schránce.</p>
        <button
          type="button"
          phx-click="toggle"
          phx-value-id={message.id}
          phx-target={@myself}
          aria-expanded={Map.has_key?(@bodies, message.id)}
          aria-controls={"body-#{message.id}"}
          class="btn btn-sm"
        >{if Map.has_key?(@bodies, message.id), do: "Skrýt text", else: "Číst zprávu"}</button>
        <pre
          :if={Map.has_key?(@bodies, message.id)}
          id={"body-#{message.id}"}
          class="whitespace-pre-wrap break-words font-sans"
        >{@bodies[message.id]}</pre>
        <button
          type="button"
          phx-click="edit"
          phx-value-id={message.id}
          phx-target={@myself}
          class="btn btn-sm"
        >{if @booking_id, do: "Přesunout", else: "Přiřadit"}</button>
        <button
          :if={@booking_id}
          type="button"
          phx-click="detach"
          phx-value-id={message.id}
          phx-target={@myself}
          class="btn btn-sm"
        >Odpojit</button>
        <div :if={@editing == message.id}>
          <form id="booking-message-search" phx-change="bookings" phx-target={@myself}>
            <.input
              id="correspondence-booking-query"
              name="query"
              value={@booking_search}
              label="Hledat rezervaci podle jména nebo data"
              phx-debounce="300"
            />
          </form>
          <p>Nejvýše 30 výsledků. Pro upřesnění zadejte jméno nebo datum RRRR-MM-DD.</p>
          <button
            :for={booking <- @candidates}
            type="button"
            phx-click="assign"
            phx-value-booking={booking.id}
            phx-target={@myself}
            class="btn btn-sm m-1"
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
        >Novější</button>
        <span>Strana {@page}</span>
        <button
          type="button"
          disabled={!@messages.has_more}
          phx-click="page"
          phx-value-step="next"
          phx-target={@myself}
          class="btn btn-sm"
        >Starší</button>
      </div>
    </section>
    """
  end
end
