defmodule CozyCheckoutWeb.MailBookingSourcesComponent do
  use CozyCheckoutWeb, :live_component
  alias CozyCheckout.Correspondence.BookingCreations

  @impl true
  def update(assigns, socket) do
    socket =
      socket
      |> assign(assigns)
      |> assign_new(:selected, fn -> MapSet.new() end)
      |> assign_new(:page, fn -> 1 end)
      |> assign_new(:error, fn -> nil end)

    {:ok, assign_new(socket, :sources, fn -> assigns.initial_sources end)}
  end

  @impl true
  def handle_event("source-page", %{"step" => step}, socket) do
    page = max(1, socket.assigns.page + if(step == "next", do: 1, else: -1))

    {:noreply,
     assign(socket, page: page, sources: BookingCreations.page(socket.assigns.origin, page))}
  end

  def handle_event("source-selection", params, socket) do
    enabled =
      for row <- socket.assigns.sources.entries,
          is_nil(row.booking_id) and row.irrelevant != true,
          do: row.id

    enabled = MapSet.new(enabled)
    submitted = params["mail_message_ids"] || []
    submitted = if is_list(submitted), do: MapSet.new(submitted), else: MapSet.new()

    selected =
      socket.assigns.selected
      |> MapSet.difference(enabled)
      |> MapSet.union(MapSet.intersection(enabled, submitted))

    if MapSet.size(selected) > 200 do
      {:noreply, assign(socket, error: "Vyberte nejvýše 200 zpráv.")}
    else
      send_update(CozyCheckoutWeb.BookingLive.FormComponent,
        id: socket.assigns.form_component_id,
        mail_selection: MapSet.to_list(selected)
      )

      {:noreply, assign(socket, selected: selected, error: nil)}
    end
  end

  @impl true
  def render(assigns) do
    visible_enabled =
      for row <- assigns.sources.entries,
          is_nil(row.booking_id) and row.irrelevant != true,
          do: row.id

    assigns =
      assign(assigns,
        hidden_selected: MapSet.difference(assigns.selected, MapSet.new(visible_enabled))
      )

    ~H"""
    <section
      id={@id}
      class="my-4 rounded-lg border border-secondary-200 p-3"
      aria-label="Zdrojové zprávy"
    >
      <input :for={id <- @hidden_selected} type="hidden" name="mail_message_ids[]" value={id} />
      <h2 class="font-semibold">Zdrojové zprávy</h2>
      <p class="text-sm">
        Vyberte zprávy, které při uložení přiřadíte nové rezervaci. Vybráno: {MapSet.size(@selected)}.
      </p>
      <p class="text-sm text-warning-dark">
        Přiřazené nebo irelevantní zprávy nejprve ručně vyřešte v poště. Nic se nepřesune automaticky.
      </p>
      <p :if={@error} role="alert" class="text-error">{@error}</p>
      <article
        :for={row <- @sources.entries}
        id={"booking-source-" <> row.id}
        class="border-t py-2 mt-2 text-sm"
      >
        <label class="flex items-start gap-2">
          <input
            type="checkbox"
            name="mail_message_ids[]"
            value={row.id}
            checked={MapSet.member?(@selected, row.id)}
            disabled={not is_nil(row.booking_id) or row.irrelevant == true}
            phx-change="source-selection"
            phx-target={@myself}
            aria-label={"Přiřadit zprávu: " <> (row.subject || "Bez předmětu")}
          />
          <span class="min-w-0 break-words">
            <strong>{row.subject}</strong><br />
            {Calendar.strftime(row.local_time, "%d.%m. %Y %H:%M")} · {row.sender["address"]}
          </span>
        </label>
        <p :if={row.booking_id} class="text-warning-dark">
          Zpráva už má rezervaci.
          <.link
            href={~p"/admin/bookings/#{row.booking_id}?communication=true"}
            class="underline"
            target="_blank"
            rel="noopener"
          >Otevřít rezervaci</.link>
        </p>
        <p :if={row.irrelevant} class="text-warning-dark">Zpráva je označena jako irelevantní.</p>
        <details id={"booking-source-body-" <> row.id} phx-hook="ReservationDisclosure" class="mt-1">
          <summary class="cursor-pointer">Výřez zprávy</summary>
          <p class="whitespace-pre-wrap break-words">{row.text}</p>
          <.link
            href={~p"/admin/correspondence/messages/#{row.id}"}
            target="_blank"
            rel="noopener"
            class="underline"
          >Celá zdrojová zpráva</.link>
        </details>
      </article>
      <p :if={@sources.entries == []}>Zdroj už není v tomto rozsahu dostupný.</p>
      <div class="flex items-center gap-3 mt-2">
        <button
          type="button"
          class="btn btn-sm"
          phx-click="source-page"
          phx-value-step="previous"
          phx-target={@myself}
          disabled={@page == 1}
        >Předchozí</button>
        <span>Strana {@page}</span>
        <button
          type="button"
          class="btn btn-sm"
          phx-click="source-page"
          phx-value-step="next"
          phx-target={@myself}
          disabled={not @sources.has_more}
        >Další</button>
      </div>
    </section>
    """
  end
end
