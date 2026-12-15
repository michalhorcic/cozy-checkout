defmodule CozyCheckoutWeb.BookingLive.FormComponent do
  use CozyCheckoutWeb, :live_component

  alias CozyCheckout.Bookings
  alias CozyCheckout.Guests
  alias CozyCheckout.Rooms
  alias CozyCheckout.Correspondence.BookingCreations
  alias CozyCheckout.Correspondence.{BookingAI, BookingSuggestions}
  import CozyCheckoutWeb.MealComponents

  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <.header>
        {@title}
      </.header>

      <p :if={@mail_error} role="alert" class="text-error my-2">{@mail_error}</p>
      <div
        :if={not is_nil(@mail_origin) and @mail_possible_bookings != []}
        class="my-3 rounded-lg border border-warning p-3 text-sm"
      >
        <p class="font-semibold">
          Tento host už má rezervace. Ověřte, zda pobyt již neexistuje (nejvýše 10 posledních).
        </p>
        <p :for={booking <- @mail_possible_bookings}>
          <.link
            href={~p"/admin/bookings/#{booking.id}?communication=true"}
            target="_blank"
            rel="noopener"
            class="underline"
          >
            {Calendar.strftime(booking.check_in_date, "%d.%m. %Y")} – {if booking.check_out_date,
              do: Calendar.strftime(booking.check_out_date, "%d.%m. %Y"),
              else: "odjezd neuveden"} · {booking.status}
          </.link>
        </p>
      </div>
      <.form
        for={@form}
        id="booking-form"
        phx-target={@myself}
        phx-change="validate"
        phx-submit="save"
      >
        <.live_component
          :if={@mail_origin}
          module={CozyCheckoutWeb.MailBookingSourcesComponent}
          id={"mail-booking-sources-" <> @mail_origin.request_id}
          origin={@mail_origin}
          initial_sources={@mail_sources}
          form_component_id={@id}
        />
        <section :if={@mail_origin} id="booking-ai" class="my-4 rounded-lg border p-3">
          <h2 class="font-semibold">Předvyplnit pomocí AI</h2>
          <p class="text-sm">
            AI načte text a kontakty z 1 až 8 vybraných zpráv (výřezy do 4 000 znaků), bez příloh.
            Údaje zkontrolujte podle citací. Dostupnost ani dohodu AI nepotvrzuje.
          </p>
          <p :if={not BookingAI.enabled?()} class="text-sm">Poštovní AI není nakonfigurovaná.</p>
          <button
            id="booking-ai-generate"
            type="submit"
            name="mail_action"
            value="suggest"
            formnovalidate
            class="btn btn-sm my-2"
            disabled={not BookingAI.enabled?() or @mail_ai_loading}
          >{if @mail_ai_loading, do: "Načítám návrh…", else: "Navrhnout údaje z vybraných zpráv"}</button>
          <p :if={@mail_ai_error} role="alert" class="text-error">{@mail_ai_error}</p>
          <div :if={@mail_ai_suggestion} id="booking-ai-preview">
            <p class="text-sm font-semibold">
              Návrh AI – vyberte hodnoty k převzetí, případně je upravte.
            </p>
            <p :for={warning <- @mail_ai_suggestion.warnings} class="text-sm text-warning-dark">
              {warning}
            </p>
            <p :if={@mail_ai_suggestion.fields == []} class="text-sm">Žádné doložené údaje.</p>
            <div :for={item <- @mail_ai_suggestion.fields} class="border-t py-2">
              <label class="flex gap-2 items-center text-sm">
                <input
                  type="checkbox"
                  name="ai_fields[]"
                  value={item["field"]}
                  disabled={item["uncertain"]}
                  checked={item["field"] in @mail_ai_fields}
                /> Převzít: {BookingAI.fields()[item["field"]]}
              </label>
              <.input
                id={"booking-ai-value-" <> item["field"]}
                name={"ai_values[#{item["field"]}]"}
                value={Map.get(@mail_ai_edits, item["field"], item["value"])}
                type={ai_input_type(item["field"])}
                label={BookingAI.fields()[item["field"]]}
                options={ai_options(item["field"])}
              />
              <p :if={item["uncertain"]} class="text-sm text-warning-dark">
                Nejistý nebo rozporný údaj – ověřte a doplňte ručně, nelze převzít.
              </p>
              <blockquote class="text-sm whitespace-pre-wrap break-words">{item["quote"]}</blockquote>
              <.link
                href={~p"/admin/correspondence/messages/#{item["source_id"]}"}
                target="_blank"
                rel="noopener"
                class="text-sm underline"
              >Zdrojová zpráva</.link>
            </div>
            <button
              id="booking-ai-adopt"
              type="submit"
              name="mail_action"
              value="adopt"
              formnovalidate
              class="btn btn-sm mt-2"
              disabled={@mail_ai_fields == []}
            >Převzít vybrané hodnoty do formuláře</button>
          </div>
        </section>
        <div :if={@mail_guest_attrs} id="mail-prepared-contact" class="my-3 text-sm">
          <p>
            Připravený kontakt: {@mail_guest_attrs["name"]} · {@mail_guest_attrs["email"]} · {@mail_guest_attrs[
              "phone"
            ]}
          </p>
          <p>Host se uloží až s rezervací. Existujícího hosta vyberte ve vyhledávání.</p>
          <button
            type="button"
            phx-click="show_create_guest_modal"
            phx-target={@myself}
            class="btn btn-sm"
          >Upravit kontakt</button>
        </div>
        <div class="mb-4">
          <label class="block text-sm font-semibold leading-6 text-zinc-800 mb-2">
            Hlavní host <span class="text-rose-600">*</span>
          </label>
          <div class="relative" phx-click-away={JS.hide(to: "#guest-suggestions")}>
            <input
              type="text"
              id="guest-search"
              name="guest_search"
              value={@guest_search_text}
              placeholder="Hledat podle jména nebo e-mailu…"
              phx-target={@myself}
              phx-keyup="search_guest"
              phx-debounce="300"
              autocomplete="off"
              class="mt-2 block w-full rounded-lg text-zinc-900 focus:ring-0 sm:text-sm sm:leading-6 phx-no-feedback:border-zinc-300 phx-no-feedback:focus:border-zinc-400 border-zinc-300 focus:border-zinc-400"
            />
            <input type="hidden" name="booking[guest_id]" value={@selected_guest_id} />

            <%= if @show_suggestions do %>
              <div
                id="guest-suggestions"
                class="absolute z-10 mt-1 w-full bg-white shadow-lg max-h-60 rounded-md py-1 text-base ring-1 ring-black ring-opacity-5 overflow-auto focus:outline-none sm:text-sm"
              >
                <%= if @guest_suggestions == [] and String.length(@guest_search_text) >= 3 do %>
                  <div
                    class="cursor-pointer select-none relative py-3 pl-3 pr-9 hover:bg-tertiary-600 hover:text-white transition-colors"
                    phx-click="show_create_guest_modal"
                    phx-target={@myself}
                  >
                    <div class="flex items-center">
                      <span class="font-semibold text-lg mr-2">+</span>
                      <span>Vytvořit hosta: {@guest_search_text}</span>
                    </div>
                  </div>
                <% else %>
                  <%= for guest <- @guest_suggestions do %>
                    <div
                      class="cursor-pointer select-none relative py-2 pl-3 pr-9 hover:bg-tertiary-600 hover:text-white transition-colors"
                      phx-click="select_guest"
                      phx-value-guest-id={guest.id}
                      phx-value-guest-name={guest.name}
                      phx-target={@myself}
                    >
                      <div class="flex flex-col">
                        <span class="font-medium">{guest.name}</span>
                        <%= if guest.email do %>
                          <span class="text-sm opacity-75">{guest.email}</span>
                        <% end %>
                      </div>
                    </div>
                  <% end %>
                  <%= if String.length(@guest_search_text) >= 3 do %>
                    <div
                      class="cursor-pointer select-none relative py-3 pl-3 pr-9 hover:bg-tertiary-600 hover:text-white transition-colors border-t"
                      phx-click="show_create_guest_modal"
                      phx-target={@myself}
                    >
                      <div class="flex items-center">
                        <span class="font-semibold text-lg mr-2">+</span>
                        <span>Vytvořit hosta</span>
                      </div>
                    </div>
                  <% end %>
                <% end %>
              </div>
            <% end %>

            <%= if @selected_guest_name do %>
              <div class="mt-2 inline-flex items-center gap-2 px-3 py-1 bg-info-light text-tertiary-800 rounded-full text-sm">
                <span>{@selected_guest_name}</span>
                <button
                  type="button"
                  phx-click="clear_guest"
                  phx-target={@myself}
                  class="hover:text-tertiary-600"
                >
                  <.icon name="hero-x-mark" class="w-4 h-4" />
                </button>
              </div>
            <% end %>

            <%= if @form[:guest_id].errors != [] do %>
              <p class="mt-2 text-sm text-rose-600">
                {translate_error(List.first(@form[:guest_id].errors))}
              </p>
            <% end %>
          </div>
        </div>

        <div class="mb-4">
          <.input
            field={@form[:whole_property]}
            type="checkbox"
            label="Celý objekt — všechny pokoje bez rozdělení"
          />
          <details id="booking-room-picker" phx-hook="ReservationDisclosure">
            <summary class="cursor-pointer py-3 text-sm font-semibold">
              {if @selected_room_ids == [],
                do: "Pokoje nepřiřazeny · Vybrat",
                else:
                  "Pokoje: " <>
                    Enum.map_join(
                      Enum.filter(@rooms, &(&1.id in @selected_room_ids)),
                      ", ",
                      & &1.room_number
                    ) <> " · Upravit"}
            </summary>
            <div class="grid grid-cols-2 gap-2">
              <%= for room <- @rooms do %>
                <label class="flex items-center p-3 border rounded-lg cursor-pointer hover:bg-secondary-50 transition-colors">
                  <input
                    type="checkbox"
                    name="room_ids[]"
                    value={room.id}
                    checked={room.id in @selected_room_ids}
                    phx-target={@myself}
                    phx-click="toggle_room"
                    phx-value-room-id={room.id}
                    class="rounded border-secondary-300 text-tertiary-600 focus:ring-indigo-500"
                  />
                  <span class="ml-2 text-sm text-primary-500">
                    {room.room_number}
                    <%= if room.name do %>
                      <span class="text-primary-400">- {room.name}</span>
                    <% end %>
                    <span class="text-primary-300 text-xs block">Capacity: {room.capacity}</span>
                  </span>
                </label>
              <% end %>
            </div>
          </details>
          <%= if @room_error do %>
            <p class="mt-2 text-sm text-rose-600">{@room_error}</p>
          <% end %>
        </div>

        <fieldset id="booking-dates" class="my-4 rounded-lg border p-4">
          <legend>Termín pobytu</legend>
          <div class="grid grid-cols-2 gap-3">
            <.input field={@form[:check_in_date]} type="date" label="Příjezd" required />
            <.input field={@form[:check_out_date]} type="date" label="Odjezd" />
          </div>
          <p aria-live="polite">{nights_label(@form)}</p>
          <details>
            <summary class="cursor-pointer py-3">Vybrat rozsah v kalendáři</summary>
            <p class="text-sm">První kliknutí: příjezd, druhé: odjezd.</p>
            <div class="flex items-center justify-between my-2">
              <button
                type="button"
                phx-click="calendar_month"
                phx-value-offset="-1"
                phx-target={@myself}
                aria-label="Předchozí měsíc"
                class="btn"
              >‹</button>
              <span>{month_label(@calendar_month)}</span>
              <button
                type="button"
                phx-click="calendar_month"
                phx-value-offset="1"
                phx-target={@myself}
                aria-label="Další měsíc"
                class="btn"
              >›</button>
            </div>
            <div class="grid grid-cols-7 gap-1" role="group" aria-label="Kalendář termínu">
              <span :for={day <- ~w(Po Út St Čt Pá So Ne)} class="text-center text-xs">{day}</span>
              <span :for={_ <- calendar_padding(@calendar_month)}></span>
              <button
                :for={date <- Date.range(@calendar_month, Date.end_of_month(@calendar_month))}
                type="button"
                phx-click="calendar_day"
                phx-value-date={date}
                phx-target={@myself}
                aria-label={Calendar.strftime(date, "%d.%m. %Y")}
                aria-pressed={if selected_date?(@form, date), do: "true", else: "false"}
                class={[
                  "min-h-11 rounded text-center",
                  if(selected_date?(@form, date),
                    do: "bg-primary text-primary-content",
                    else: "bg-base-200"
                  )
                ]}
              >{date.day}</button>
            </div>
          </details>
        </fieldset>
        <fieldset class="my-4 rounded-lg border p-4">
          <legend>Ubytovaní</legend>
          <div class="grid grid-cols-3 gap-3">
            <.input field={@form[:adults]} type="number" label="Dospělí" min="0" required />
            <.input field={@form[:infants]} type="number" label="Děti do 2 let" min="0" required />
            <.input field={@form[:children]} type="number" label="Děti do 12 let" min="0" required />
          </div>
          <div
            :if={@form[:unclassified_guests].value not in [nil, 0, "0"]}
            class="alert alert-warning"
          >
            Historické osoby bez známé kategorie: doplňte rozpad, věk nebyl odhadnut.
            <.input
              field={@form[:unclassified_guests]}
              type="number"
              label="Nezařazené osoby"
              min="0"
            />
          </div>
        </fieldset>

        <details
          id="booking-extra-fields"
          phx-hook="ReservationDisclosure"
          data-force-open={
            to_string(Enum.any?([:status, :short_note, :notes], &(@form[&1].errors != [])))
          }
          class="my-4 rounded-lg border p-4"
        >
          <summary class="cursor-pointer font-semibold">Další údaje · stav, štítek, poznámka</summary>

          <.input
            field={@form[:status]}
            type="select"
            label="Stav"
            options={[
              {"Nadcházející", "upcoming"},
              {"Probíhá", "active"},
              {"Ukončená", "completed"},
              {"Zrušená", "cancelled"}
            ]}
            required
          />

          <.input
            field={@form[:short_note]}
            type="text"
            label="Štítek"
            placeholder="e.g., Group A, Family reunion"
            maxlength="30"
          />

          <.input field={@form[:notes]} type="textarea" label="Poznámka" rows="3" />
        </details>
        <details
          id="booking-catering"
          phx-hook="ReservationDisclosure"
          data-force-open={
            to_string(
              is_nil(@booking.meal_plan) or
                Enum.any?(
                  [:meal_plan, :meal_adults, :meal_children, :first_meal, :last_meal],
                  &(@form[&1].errors != [])
                )
            )
          }
          class="my-6 rounded-lg border border-secondary-200 p-4"
        >
          <summary class="cursor-pointer font-semibold text-primary-500">
            Stravování · {meal_plan_label(@form[:meal_plan].value)}
          </summary>

          <.input
            field={@form[:meal_plan]}
            type="select"
            label="Režim stravování"
            options={meal_plan_options()}
          />
          <div :if={@form[:meal_plan].value in ["half_board", "full_board"]}>
            <div class="grid grid-cols-1 gap-4 sm:grid-cols-2">
              <.input
                field={@form[:meal_adults]}
                type="number"
                label="Dospělí ke stravování"
                min="0"
                step="1"
              />
              <.input
                field={@form[:meal_children]}
                type="number"
                label="Děti ke stravování"
                min="0"
                step="1"
              />
              <.input
                field={@form[:first_meal]}
                type="select"
                label="První jídlo (den příjezdu)"
                prompt="Vyberte jídlo"
                options={meal_options()}
                required
              />
              <.input
                field={@form[:last_meal]}
                type="select"
                label="Poslední jídlo (den odjezdu)"
                prompt="Vyberte jídlo"
                options={meal_options()}
                required
              />
            </div>
            <details class="mt-3 text-sm text-primary-400">
              <summary class="cursor-pointer">Jak fungují počty strávníků?</summary>
              <p>
                Počty lze doplnit později. Pro výpočet porcí vyplňte oba počty včetně nul.
                Polopenze zahrnuje snídani a večeři. Počty jsou nezávislé na fakturaci.
              </p>
            </details>
          </div>
        </details>

        <.input
          field={@form[:dietary_restrictions]}
          type="textarea"
          label="Alergie a diety"
          rows="3"
          placeholder="e.g., Gluten allergy, Vegetarian, No dairy"
        />

        <div class="sticky bottom-0 z-10 mt-6 flex items-center justify-end gap-x-6 border-t bg-white py-4">
          <.button type="submit" phx-disable-with="Ukládám…">Uložit rezervaci</.button>
        </div>
      </.form>

      <.modal
        :if={@show_guest_modal}
        id="guest-modal"
        show
        on_cancel={JS.push("hide_create_guest_modal", target: @myself)}
      >
        <.live_component
          module={CozyCheckoutWeb.BookingLive.GuestFormComponent}
          id={:new_guest}
          title="Nový host"
          action={:new}
          prefill_name={@guest_search_text}
          prefill_email={@mail_contact["address"]}
          prefill_attrs={@mail_guest_attrs || %{}}
          defer_save={not is_nil(@mail_origin)}
        />
      </.modal>
    </div>
    """
  end

  @impl true
  def update(%{booking: booking} = assigns, socket) do
    rooms = Rooms.list_rooms()

    selected_room_ids =
      if booking.id do
        Bookings.list_booking_rooms(booking.id) |> Enum.map(& &1.id)
      else
        []
      end

    # Pre-populate guest search if editing
    {guest_search_text, selected_guest_id, selected_guest_name} =
      if booking.guest_id do
        guest = Guests.get_guest!(booking.guest_id)
        {guest.name, guest.id, guest.name}
      else
        person = assigns[:mail_contact] || %{}
        {person["name"] || person["address"] || "", nil, nil}
      end

    contact_guests =
      if assigns[:mail_origin],
        do: BookingCreations.contact_guests(assigns[:mail_contact] || %{}),
        else: []

    {:ok,
     socket
     |> assign(assigns)
     |> assign_new(:mail_origin, fn -> nil end)
     |> assign_new(:mail_sources, fn -> nil end)
     |> assign_new(:mail_contact, fn -> %{} end)
     |> assign_new(:mail_selected_ids, fn -> [] end)
     |> assign_new(:mail_guest_attrs, fn -> nil end)
     |> assign_new(:mail_possible_bookings, fn -> [] end)
     |> assign_new(:mail_error, fn -> nil end)
     |> assign_new(:mail_ai_loading, fn -> false end)
     |> assign_new(:mail_ai_suggestion, fn -> nil end)
     |> assign_new(:mail_ai_error, fn -> nil end)
     |> assign_new(:mail_ai_form, fn -> nil end)
     |> assign_new(:mail_ai_fields, fn -> [] end)
     |> assign_new(:mail_ai_edits, fn -> %{} end)
     |> assign(:rooms, rooms)
     |> assign(:selected_room_ids, selected_room_ids)
     |> assign(:room_error, nil)
     |> assign(
       :calendar_month,
       Date.beginning_of_month(booking.check_in_date || Date.utc_today())
     )
     |> assign(:range_start, nil)
     |> assign(:guest_search_text, guest_search_text)
     |> assign(:guest_suggestions, contact_guests)
     |> assign(:show_suggestions, not is_nil(assigns[:mail_origin]) and guest_search_text != "")
     |> assign(:selected_guest_id, selected_guest_id)
     |> assign(:selected_guest_name, selected_guest_name)
     |> assign(:show_guest_modal, false)
     |> assign_new(:form, fn ->
       to_form(Bookings.change_booking(booking))
     end)}
  end

  def update(%{mail_selection: ids}, socket) do
    {:ok, assign(socket, mail_selected_ids: ids)}
  end

  def update(%{guest_prepared: attrs}, socket) do
    {:ok,
     assign(socket,
       mail_guest_attrs: attrs,
       selected_guest_id: nil,
       selected_guest_name: attrs["name"],
       guest_search_text: attrs["name"],
       show_guest_modal: false,
       mail_possible_bookings: [],
       mail_error: nil
     )}
  end

  @impl true
  def update(%{guest_created: guest}, socket) do
    # Handle guest creation from the modal
    {:ok,
     socket
     |> assign(:selected_guest_id, guest.id)
     |> assign(:selected_guest_name, guest.name)
     |> assign(:guest_search_text, guest.name)
     |> assign(:show_guest_modal, false)
     |> put_flash(:success, "Guest created successfully")}
  end

  @impl true
  def handle_event("toggle_room", %{"room-id" => room_id}, socket) do
    selected_room_ids = socket.assigns.selected_room_ids

    selected_room_ids =
      if room_id in selected_room_ids do
        List.delete(selected_room_ids, room_id)
      else
        [room_id | selected_room_ids]
      end

    {:noreply, assign(socket, selected_room_ids: selected_room_ids, room_error: nil)}
  end

  @impl true
  def handle_event("search_guest", %{"value" => query}, socket) do
    suggestions = Guests.search_guests(query)
    show_suggestions = String.length(query) >= 3

    {:noreply,
     socket
     |> assign(:guest_search_text, query)
     |> assign(:guest_suggestions, suggestions)
     |> assign(:show_suggestions, show_suggestions)}
  end

  @impl true
  def handle_event("select_guest", %{"guest-id" => guest_id, "guest-name" => guest_name}, socket) do
    {:noreply,
     socket
     |> assign(:mail_guest_attrs, nil)
     |> assign(
       :mail_possible_bookings,
       if(socket.assigns.mail_origin, do: BookingCreations.possible_bookings(guest_id), else: [])
     )
     |> assign(:selected_guest_id, guest_id)
     |> assign(:selected_guest_name, guest_name)
     |> assign(:guest_search_text, guest_name)
     |> assign(:show_suggestions, false)
     |> assign(:guest_suggestions, [])}
  end

  @impl true
  def handle_event("clear_guest", _params, socket) do
    {:noreply,
     socket
     |> assign(:mail_guest_attrs, nil)
     |> assign(:mail_possible_bookings, [])
     |> assign(:selected_guest_id, nil)
     |> assign(:selected_guest_name, nil)
     |> assign(:guest_search_text, "")
     |> assign(:show_suggestions, false)
     |> assign(:guest_suggestions, [])}
  end

  @impl true
  def handle_event("show_create_guest_modal", _params, socket) do
    {:noreply, assign(socket, show_guest_modal: true, show_suggestions: false)}
  end

  @impl true
  def handle_event("hide_create_guest_modal", _params, socket) do
    {:noreply, assign(socket, show_guest_modal: false)}
  end

  @impl true
  def handle_event("validate", %{"booking" => booking_params} = params, socket) do
    # Auto-update check-out date when check-in date changes
    booking_params =
      if params["_target"] == ["booking", "check_in_date"] do
        maybe_update_checkout_date(booking_params, socket.assigns.form)
      else
        booking_params
      end

    changeset = Bookings.change_booking(socket.assigns.booking, booking_params)

    {:noreply,
     assign(socket,
       form: to_form(changeset, action: :validate),
       mail_ai_fields: if(is_list(params["ai_fields"]), do: params["ai_fields"], else: []),
       mail_ai_edits: if(is_map(params["ai_values"]), do: params["ai_values"], else: %{})
     )}
  end

  def handle_event("save", %{"mail_action" => "suggest", "booking" => attrs} = params, socket) do
    socket = mail_form(socket, attrs, params)

    if socket.assigns.mail_origin && not socket.assigns.mail_ai_loading do
      snapshot = mail_form_snapshot(socket)

      case BookingSuggestions.prepare(
             socket.assigns.mail_origin,
             socket.assigns.mail_selected_ids,
             snapshot
           ) do
        {:ok, prepared} ->
          {:noreply,
           socket
           |> assign(
             mail_ai_loading: true,
             mail_ai_suggestion: nil,
             mail_ai_error: nil,
             mail_ai_form: snapshot
           )
           |> start_async(:booking_ai, fn -> BookingSuggestions.generate(prepared) end)}

        _ ->
          {:noreply,
           assign(socket,
             mail_ai_error:
               "Vyberte 1 až 8 dostupných nepřiřazených zpráv a ověřte nastavení poštovní AI. Ručně můžete pokračovat."
           )}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_event("save", %{"mail_action" => "adopt", "booking" => attrs} = params, socket) do
    socket = mail_form(socket, attrs, params)
    suggestion = socket.assigns.mail_ai_suggestion

    result =
      if suggestion do
        BookingSuggestions.adopt(
          suggestion,
          socket.assigns.mail_origin,
          socket.assigns.mail_selected_ids,
          mail_form_snapshot(socket),
          params["ai_fields"] || [],
          params["ai_values"] || %{}
        )
      else
        {:error, :unavailable}
      end

    case result do
      {:ok, values} ->
        contact = Map.take(values, ~w(name email phone))

        if map_size(contact) > 0 and socket.assigns.selected_guest_id do
          {:noreply,
           assign(socket,
             mail_ai_error:
               "Kontakt vybraného hosta nelze přepsat. Převezměte pouze údaje pobytu, nebo nejprve zrušte výběr hosta."
           )}
        else
          booking_attrs = Map.merge(attrs, Map.drop(values, ~w(name email phone)))

          guest =
            if map_size(contact) > 0,
              do: Map.merge(socket.assigns.mail_guest_attrs || %{}, contact),
              else: socket.assigns.mail_guest_attrs

          socket =
            assign(socket,
              form:
                to_form(Bookings.change_booking(socket.assigns.booking, booking_attrs),
                  action: :validate
                ),
              mail_guest_attrs: guest,
              mail_ai_suggestion: nil,
              mail_ai_error: nil
            )

          socket =
            if guest,
              do:
                assign(socket,
                  selected_guest_name: guest["name"],
                  guest_search_text: guest["name"] || "",
                  guest_suggestions:
                    BookingCreations.contact_guests(%{"address" => guest["email"]}),
                  show_suggestions: true
                ),
              else: socket

          {:noreply, socket}
        end

      _ ->
        {:noreply,
         assign(socket,
           mail_ai_suggestion: nil,
           mail_ai_error:
             "Formulář nebo zdroje se změnily, případně výběr není platný. Návrh nebyl převzat; vytvořte nový. Ručně můžete pokračovat."
         )}
    end
  end

  def handle_event("save", %{"booking" => booking_params} = params, socket) do
    socket =
      if socket.assigns.mail_origin,
        do: assign(socket, mail_selected_ids: params["mail_message_ids"] || []),
        else: socket

    save_booking(socket, socket.assigns.action, booking_params)
  end

  def handle_event("calendar_month", %{"offset" => offset}, socket) do
    {:noreply,
     assign(
       socket,
       :calendar_month,
       Date.shift(socket.assigns.calendar_month, month: String.to_integer(offset))
     )}
  end

  def handle_event("calendar_day", %{"date" => value}, socket) do
    {:ok, date} = Date.from_iso8601(value)
    start = socket.assigns.range_start
    attrs = socket.assigns.form.params || %{}

    {attrs, next} =
      if start && Date.compare(date, start) == :gt do
        {Map.merge(attrs, %{"check_in_date" => to_string(start), "check_out_date" => value}), nil}
      else
        {Map.merge(attrs, %{"check_in_date" => value, "check_out_date" => ""}), date}
      end

    {:noreply,
     socket
     |> assign(:range_start, next)
     |> assign(
       :form,
       to_form(Bookings.change_booking(socket.assigns.booking, attrs), action: :validate)
     )}
  end

  @impl true
  def handle_async(:booking_ai, result, socket) do
    socket = assign(socket, mail_ai_loading: false)

    case result do
      {:ok, {:ok, suggestion}} ->
        if mail_form_snapshot(socket) == socket.assigns.mail_ai_form and
             BookingSuggestions.current_sources?(suggestion) do
          {:noreply,
           assign(socket,
             mail_ai_suggestion: suggestion,
             mail_ai_fields: [],
             mail_ai_edits: Map.new(suggestion.fields, &{&1["field"], &1["value"]})
           )}
        else
          {:noreply,
           assign(socket,
             mail_ai_error:
               "Formulář nebo zdroje se během generování změnily. Vytvořte nový návrh."
           )}
        end

      _ ->
        {:noreply,
         assign(socket,
           mail_ai_error:
             "AI návrh se nepodařil. Formulář zůstal zachován; pokračujte ručně nebo zkuste nový návrh."
         )}
    end
  end

  defp mail_form(socket, attrs, params) do
    assign(socket,
      form: to_form(Bookings.change_booking(socket.assigns.booking, attrs)),
      mail_selected_ids:
        if(is_list(params["mail_message_ids"]), do: params["mail_message_ids"], else: [])
    )
  end

  defp mail_form_snapshot(socket) do
    a = socket.assigns

    {a.form.params || %{}, a.selected_guest_id, a.mail_guest_attrs,
     Enum.sort(a.selected_room_ids), Enum.sort(a.mail_selected_ids), a.guest_search_text}
  end

  defp ai_input_type(field) when field in ~w(check_in_date check_out_date), do: "date"
  defp ai_input_type(field) when field in ~w(meal_plan first_meal last_meal), do: "select"
  defp ai_input_type(field) when field in ~w(notes dietary_restrictions), do: "textarea"
  defp ai_input_type(_), do: "text"
  defp ai_options("meal_plan"), do: meal_plan_options()
  defp ai_options(field) when field in ~w(first_meal last_meal), do: meal_options()
  defp ai_options(_), do: []

  defp date_value(value) when is_struct(value, Date), do: value

  defp date_value(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      _ -> nil
    end
  end

  defp date_value(_), do: nil

  defp nights_label(form) do
    first = date_value(form[:check_in_date].value)
    last = date_value(form[:check_out_date].value)

    if first && last && Date.compare(last, first) == :gt,
      do: "Počet nocí: #{Date.diff(last, first)}",
      else: "Odjezd lze doplnit později"
  end

  defp selected_date?(form, date) do
    first = date_value(form[:check_in_date].value)
    last = date_value(form[:check_out_date].value)

    first && Date.compare(date, first) != :lt &&
      ((is_nil(last) && date == first) || (last && Date.compare(date, last) != :gt))
  end

  defp calendar_padding(date) do
    count = Date.day_of_week(date) - 1
    if count == 0, do: [], else: 1..count
  end

  defp month_label(date) do
    months = ~w(leden únor březen duben květen červen červenec srpen září říjen listopad prosinec)
    "#{Enum.at(months, date.month - 1)} #{date.year}"
  end

  defp maybe_update_checkout_date(params, form) do
    previous = date_value(form[:check_in_date].value)
    last = date_value(form[:check_out_date].value)
    next = date_value(params["check_in_date"])

    if previous && last && next && Date.compare(last, previous) == :gt do
      Map.put(params, "check_out_date", to_string(Date.add(next, Date.diff(last, previous))))
    else
      params
    end
  end

  defp save_booking(socket, action, booking_params) do
    booking_params = Map.put(booking_params, "guest_id", socket.assigns.selected_guest_id)

    result =
      if socket.assigns.mail_origin do
        BookingCreations.create(
          socket.assigns.mail_origin,
          booking_params,
          socket.assigns.selected_room_ids,
          socket.assigns.mail_selected_ids,
          socket.assigns.mail_guest_attrs
        )
      else
        Bookings.save_booking_with_rooms(
          socket.assigns.booking,
          booking_params,
          socket.assigns.selected_room_ids
        )
      end

    case result do
      {:ok, booking} ->
        notify_parent({:saved, booking})
        socket = put_flash(socket, :success, "Rezervace uložena")

        {:noreply,
         if(action == :edit,
           do: push_patch(socket, to: socket.assigns.patch),
           else:
             push_navigate(socket,
               to:
                 if(socket.assigns.mail_origin,
                   do: ~p"/admin/bookings/#{booking}?communication=true",
                   else: ~p"/admin/bookings/#{booking}"
                 )
             )
         )}

      {:error, {:rooms_not_available, _}} ->
        {:noreply, assign(socket, :room_error, "Vybrané pokoje nejsou v tomto termínu dostupné")}

      {:error, %Ecto.Changeset{data: %CozyCheckout.Guests.Guest{}}} ->
        {:noreply, assign(socket, mail_error: "Zkontrolujte údaje připraveného hosta.")}

      {:error, %Ecto.Changeset{} = cs} ->
        {:noreply, assign(socket, :form, to_form(cs))}

      {:error, reason} ->
        message =
          case reason do
            :source_conflict ->
              "Vybraná zpráva se změnila nebo už má přiřazení. Vyřešte ji v poště a otevřete nový formulář."

            :invalid_selection ->
              "Výslovně vyberte 1 až 200 zdrojových zpráv."

            :guest_exists ->
              "Host s tímto e-mailem nebo propojeným kontaktem již existuje. Vyberte jej ve vyhledávání."

            _ ->
              "Vyberte platného hosta a zkontrolujte zdrojové zprávy."
          end

        {:noreply, assign(socket, mail_error: message)}
    end
  end

  defp notify_parent(msg), do: send(self(), {__MODULE__, msg})
end
