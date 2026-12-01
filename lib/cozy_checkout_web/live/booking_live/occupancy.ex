defmodule CozyCheckoutWeb.BookingLive.Occupancy do
  use CozyCheckoutWeb, :live_view
  import Ecto.Query
  alias CozyCheckout.{Bookings, Rooms, RoomOccupancy}

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: "Obsazenost pokojů",
       start: Date.utc_today(),
       assignment_bookings: [],
       selected: nil,
       ids: [],
       whole: false
     )
     |> load()}
  end

  defp load(socket) do
    start = socket.assigns.start
    dates = Enum.to_list(Date.range(start, Date.add(start, 13)))
    bookings = RoomOccupancy.conflicts(start, Date.add(start, 14))
    # Completed stays remain visible when browsing history.
    historical =
      CozyCheckout.Repo.all(
        from(b in CozyCheckout.Bookings.Booking,
          where:
            is_nil(b.deleted_at) and b.status == "completed" and
              b.check_in_date < ^Date.add(start, 14),
          where: is_nil(b.check_out_date) or b.check_out_date > ^start,
          preload: [:guest, :rooms]
        )
      )

    bookings = bookings ++ historical

    pending =
      Enum.filter(
        bookings,
        &(not &1.whole_property and (not &1.room_assignment_complete or &1.rooms == []))
      )

    assign(socket, rooms: Rooms.list_rooms(), bookings: bookings, pending: pending, dates: dates)
  end

  def handle_event("move", %{"days" => days}, socket) do
    start =
      if days == "today",
        do: Date.utc_today(),
        else: Date.add(socket.assigns.start, String.to_integer(days))

    {:noreply, socket |> assign(start: start, selected: nil) |> load()}
  end

  def handle_event("select", %{"id" => id}, socket) do
    booking = Enum.find(socket.assigns.bookings, &(&1.id == id))

    {:noreply,
     assign(socket,
       assignment_bookings:
         RoomOccupancy.conflicts(booking.check_in_date, booking.check_out_date, booking.id),
       selected: booking,
       ids: Enum.map(booking.rooms, & &1.id),
       whole: booking.whole_property
     )}
  end

  def handle_event("choose", params, socket) do
    {:noreply,
     assign(socket,
       ids: Map.get(params, "room_ids", []),
       whole: params["whole_property"] == "true"
     )}
  end

  def handle_event("close", _, socket), do: {:noreply, assign(socket, selected: nil)}

  def handle_event("save", params, socket) do
    booking = socket.assigns.selected
    ids = Map.get(params, "room_ids", [])
    whole = params["whole_property"] == "true"
    done = whole or params["action"] == "complete"
    attrs = %{whole_property: whole, room_assignment_complete: done}

    if not whole and done and ids == [] do
      {:noreply, put_flash(socket, :error, "Vyberte alespoň jeden pokoj.")}
    else
      case Bookings.save_booking_with_rooms(booking, attrs, if(whole, do: [], else: ids)) do
        {:ok, _} ->
          {:noreply,
           socket |> assign(selected: nil) |> put_flash(:info, "Přiřazení uloženo") |> load()}

        {:error, _} ->
          {:noreply,
           socket
           |> put_flash(:error, "Přiřazení nelze uložit. Zkontrolujte kolize a termín pobytu.")
           |> load()}
      end
    end
  end

  defp on_night?(b, day),
    do:
      Date.compare(b.check_in_date, day) != :gt and
        (is_nil(b.check_out_date) or Date.compare(b.check_out_date, day) == :gt)

  defp occupying(bookings, room, day),
    do:
      Enum.find(
        bookings,
        &(on_night?(&1, day) and
            (&1.whole_property or Enum.any?(&1.rooms, fn r -> r.id == room.id end)))
      )

  defp segments(bookings, room, dates) do
    dates
    |> Enum.map(&occupying(bookings, room, &1))
    |> Enum.chunk_by(fn b -> if b, do: b.id end)
    |> Enum.map(fn chunk -> {hd(chunk), length(chunk)} end)
  end

  defp available?(bookings, booking, room) do
    not Enum.any?(bookings, fn b ->
      b.id != booking.id and
        (is_nil(booking.check_out_date) or
           Date.compare(b.check_in_date, booking.check_out_date) == :lt) and
        (is_nil(b.check_out_date) or Date.compare(b.check_out_date, booking.check_in_date) == :gt) and
        (b.whole_property or Enum.any?(b.rooms, &(&1.id == room.id)))
    end)
  end

  defp date(nil), do: "odjezd neuveden"
  defp date(date), do: Calendar.strftime(date, "%d.%m. %Y")

  attr :capacity, :integer, required: true

  defp bed_capacity(assigns) do
    ~H"""
    <span class="inline-flex items-center gap-1 text-xs font-normal">
      <svg
        aria-hidden="true"
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        stroke-width="1.5"
        stroke-linecap="round"
        stroke-linejoin="round"
        class="h-4 w-4 shrink-0"
      >
        <path d="M3 18v3m18-3v3M3 13V5h18v8M2 18v-5h20v5H2ZM6 13V9h5v4m2 0V9h5v4" />
      </svg>
      <span><span class="sr-only">Počet lůžek: </span>{@capacity}</span>
    </span>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      show_header={false}
      main_class="w-full px-4 py-6 sm:px-6 lg:px-8"
      content_class="w-full min-w-0"
    >
      <div class="w-full min-w-0 space-y-5">
        <h1 class="text-2xl font-bold">Obsazenost pokojů</h1>
        <div class="flex flex-wrap items-center gap-3">
          <.button phx-click="move" phx-value-days="-7" aria-label="Posunout o týden zpět">← Týden</.button>
          <.button phx-click="move" phx-value-days="today">Dnes</.button>
          <.button phx-click="move" phx-value-days="7" aria-label="Posunout o týden vpřed">Týden →</.button>
          <span>{Calendar.strftime(@start, "%d.%m. %Y")} – {Calendar.strftime(
            List.last(@dates),
            "%d.%m. %Y"
          )}</span>
          <.button navigate={~p"/admin/bookings/new"} variant="primary"><.icon
            name="hero-plus"
            class="h-4 w-4"
          /> Nová rezervace</.button>
        </div>
        <p :if={@pending != []} class="rounded-lg bg-amber-50 p-3 text-amber-900">
          Pozor: {length(@pending)} rezervací čeká na dokončení přiřazení. Prázdná buňka nemusí znamenat volnou kapacitu.
        </p>
        <div class="grid min-w-0 gap-5 lg:grid-cols-[minmax(0,1fr)_240px]">
          <div class="overflow-x-auto">
            <table class="w-full border-collapse text-sm">
              <caption class="text-left pb-2">Sloupec představuje noc začínající daným dnem.</caption>
              <thead>
                <tr>
                  <th class="sticky left-0 bg-white p-2">Pokoj</th><th
                    :for={day <- @dates}
                    class="min-w-24 p-2"
                  >
                    {Calendar.strftime(day, "%d.%m. %Y")}
                  </th>
                </tr>
              </thead>
              <tbody>
                <tr :for={room <- @rooms} class="border-t">
                  <th class="sticky left-0 whitespace-nowrap bg-white p-2">
                    <span class="inline-flex items-center gap-3">
                      {room.room_number}
                      <.bed_capacity capacity={room.capacity} />
                    </span>
                  </th>
                  <td
                    :for={{b, span} <- segments(@bookings, room, @dates)}
                    colspan={span}
                    class="border-l p-1"
                  >
                    <button
                      :if={b}
                      type="button"
                      phx-click="select"
                      phx-value-id={b.id}
                      aria-label={
                        if b.whole_property, do: "#{b.guest.name} — celý objekt", else: b.guest.name
                      }
                      class={[
                        "w-full rounded p-2 text-left text-xs",
                        if(b.whole_property,
                          do: "bg-purple-100 text-purple-950",
                          else: "bg-secondary-100 text-primary-500"
                        )
                      ]}
                    >{b.guest.name}</button>
                  </td>
                </tr>
              </tbody>
            </table>
            <p :if={@rooms == []} class="py-5">Nejprve přidejte pokoje v administraci.</p>
          </div>
          <aside>
            <h2 class="font-semibold">K přiřazení · {length(@pending)}</h2>
            <button
              :for={b <- @pending}
              type="button"
              phx-click="select"
              phx-value-id={b.id}
              class="block w-full border-b py-3 text-left"
            >
              {b.guest.name}<span class="block text-xs">{date(b.check_in_date)} – {date(
                b.check_out_date
              )} · {Bookings.people_count(b)} osob</span><span class="text-sm text-tertiary-700">{if b.rooms ==
                                                                                                       [],
                                                                                                     do:
                                                                                                       "Přiřadit pokoje →",
                                                                                                     else:
                                                                                                       "Rozpracováno · pokračovat →"}</span>
            </button>
          </aside>
        </div>
        <.modal :if={@selected} id="room-assignment" show on_cancel={JS.push("close")}>
          <h2 id="room-assignment-title" class="pr-10 font-semibold">
            {@selected.guest.name} · {date(@selected.check_in_date)} – {date(@selected.check_out_date)}
          </h2>
          <p id="room-assignment-description">
            {Bookings.people_count(@selected)} osob · přiřazení platí pro celý pobyt
          </p>
          <p :if={@flash["error"]} role="alert" class="mt-3 text-rose-700">{@flash["error"]}</p>
          <.form for={%{}} phx-change="choose" phx-submit="save" id="room-assignment-form">
            <label class="block py-3"><input
              type="checkbox"
              name="whole_property"
              value="true"
              checked={@whole}
            /> Celý objekt — bez rozdělení do pokojů</label>
            <div :if={not @whole} class="flex flex-wrap gap-3 py-4">
              <label :for={room <- @rooms} class="rounded border p-3">
                <input
                  type="checkbox"
                  name="room_ids[]"
                  value={room.id}
                  checked={room.id in @ids}
                  disabled={not available?(@assignment_bookings, @selected, room)}
                />
                <span class="inline-flex items-center gap-2">{room.room_number}
                <.bed_capacity capacity={room.capacity} /></span>
                <span
                  :if={not available?(@assignment_bookings, @selected, room)}
                  class="block text-xs"
                >Obsazeno v termínu</span>
              </label>
            </div>
            <p :if={not @whole} class="py-2">
              Vybráno {length(@ids)} pokojů · {Enum.filter(@rooms, &(&1.id in @ids))
              |> Enum.map(& &1.capacity)
              |> Enum.sum()} lůžek pro {Bookings.people_count(@selected)} osob. Počet lůžek je orientační; rozdělení potvrdíte tlačítkem níže.
            </p>
            <div class="flex flex-wrap gap-3">
              <.button name="action" value="complete" variant="primary"><.icon
                name="hero-check"
                class="h-4 w-4"
              /> Dokončit přiřazení</.button>
              <.button name="action" value="partial"><.icon name="hero-bookmark" class="h-4 w-4" />
              Uložit rozpracované</.button>
              <.button type="button" phx-click="close"><.icon name="hero-x-mark" class="h-4 w-4" />
              Zavřít</.button>
              <.button navigate={~p"/admin/bookings/#{@selected.id}"}><.icon
                name="hero-document-text"
                class="h-4 w-4"
              /> Detail rezervace</.button>
            </div>
          </.form>
        </.modal>
      </div>
    </Layouts.app>
    """
  end
end
