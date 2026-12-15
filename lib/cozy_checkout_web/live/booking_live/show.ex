defmodule CozyCheckoutWeb.BookingLive.Show do
  use CozyCheckoutWeb, :live_view

  alias CozyCheckout.Bookings
  alias CozyCheckout.GuestEmails
  alias CozyCheckout.Bookings.Booking
  alias CozyCheckout.Meals.PortionCounts
  import CozyCheckoutWeb.MealComponents

  import CozyCheckoutWeb.FlopComponents, only: [build_path_with_params: 2]

  @impl true
  def mount(_params, _session, socket) do
    {:ok, CozyCheckoutWeb.MailOverview.mount(socket)}
  end

  @impl true
  def handle_params(%{"id" => id} = params, _, socket) do
    booking = Bookings.get_booking!(id)
    rooms = Bookings.list_booking_rooms(booking.id)
    email_deliveries = GuestEmails.list_booking_deliveries(booking.id)

    meal_days =
      if Booking.meal_details_complete?(booking) do
        PortionCounts.for_range([booking], booking.check_in_date, booking.check_out_date)
        |> Enum.sort_by(fn {date, _} -> date end, Date)
        |> Enum.map(fn {date, counts} ->
          %{id: Date.to_iso8601(date), date: date, counts: counts}
        end)
      else
        []
      end

    # Extract filter params (all params except "id")
    filter_params = Map.drop(params, ["id", "communication", "view"])

    {:noreply,
     socket
     |> assign(:page_title, "Pobyt")
     |> assign(:booking, booking)
     |> assign(:meal_details_complete, Booking.meal_details_complete?(booking))
     |> stream(:meal_days, meal_days, reset: true)
     |> assign(:rooms, rooms)
     |> assign(:email_deliveries, email_deliveries)
     |> assign(
       :mail_creation_sources,
       CozyCheckout.Correspondence.BookingCreations.provenance(booking.id)
     )
     |> assign(:filter_params, filter_params)
     |> assign(:open_communication, params["communication"] == "true")
     |> assign(:thread_view, params["view"] != "messages")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} show_header={false} main_class="" content_class="">
      <div class="max-w-7xl mx-auto px-4 py-5">
        <div class="mb-5">
          <.link
            navigate={build_path_with_params(~p"/admin/bookings", @filter_params)}
            class="text-tertiary-600 hover:text-tertiary-800 mb-2 inline-block"
          >
            ← Zpět na rezervace
          </.link>
          <div class="flex flex-wrap items-center justify-between gap-3">
            <div class="min-w-0">
              <h1 class="text-2xl font-bold text-primary-500 sm:text-3xl">{@booking.guest.name}</h1>
              <p class="mt-1 text-primary-400">{Bookings.people_count(@booking)} osob</p>
            </div>
            <div class="flex flex-wrap gap-2">
              <.link
                navigate={~p"/admin/bookings/#{@booking}/guests"}
                class="inline-flex items-center px-4 py-2 bg-tertiary-500 hover:bg-tertiary-600 text-white font-semibold rounded-lg shadow-md transition-colors duration-200"
              >
                <.icon name="hero-user-group" class="w-5 h-5 mr-2" /> Správa hostů
              </.link>
              <.link navigate={~p"/admin/bookings/#{@booking}/edit"}>
                <.button>
                  <.icon name="hero-pencil" class="w-5 h-5 mr-2" /> Upravit rezervaci
                </.button>
              </.link>
            </div>
          </div>
        </div>

        <div id="booking-detail-grid" class="grid grid-cols-1 items-start gap-4 lg:grid-cols-2">
          <div class="contents lg:flex lg:min-w-0 lg:flex-col lg:gap-4">
            <%!-- Booking Information --%>
            <div class="order-1 min-w-0 bg-white shadow rounded-lg p-4 lg:order-none">
              <div class="mb-3 flex flex-wrap items-center justify-between gap-2">
                <h2 class="text-lg font-bold text-primary-500">Pobyt</h2>
                <span class={[
                  "px-2 inline-flex text-xs leading-5 font-semibold rounded-full",
                  status_badge_class(@booking.status)
                ]}>
                  {booking_status_label(@booking.status)}
                </span>
              </div>
              <div id="booking-stay-dates" class="grid grid-cols-2 gap-3">
                <div>
                  <p class="text-sm text-primary-400">Příjezd</p>
                  <p class="text-sm font-medium text-primary-500">
                    {Calendar.strftime(@booking.check_in_date, "%d.%m. %Y")}
                  </p>
                </div>
                <div>
                  <p class="text-sm text-primary-400">Odjezd</p>
                  <p class="text-sm font-medium text-primary-500">
                    {if @booking.check_out_date,
                      do: Calendar.strftime(@booking.check_out_date, "%d.%m. %Y"),
                      else: "Neuveden"}
                  </p>
                </div>
              </div>
              <div id="booking-stay-rooms" class="mt-3">
                <p class="text-sm text-primary-400">Pokoje</p>
                <.link navigate={~p"/admin/bookings/occupancy"} class="text-tertiary-700">Obsazenost a přiřazení pokojů →</.link>
                <p :if={@booking.whole_property}>Celý objekt</p>
                <p :if={@rooms == [] and not @booking.whole_property} class="text-sm text-primary-500">
                  Zatím nepřiřazeny
                </p>
                <div :if={@rooms != []} class="flex flex-wrap gap-2 mt-1">
                  <span
                    :for={room <- @rooms}
                    class="px-2 py-1 bg-info-light text-tertiary-800 rounded-full text-sm font-medium"
                  >
                    {room.room_number}{if room.name, do: " – #{room.name}"}
                  </span>
                </div>
              </div>
              <div :if={@booking.short_note} class="mt-3">
                <p class="text-sm text-primary-400">Štítek</p>
                <span class="px-2 inline-flex text-xs leading-5 font-semibold rounded-full bg-info-light text-tertiary-800">
                  {@booking.short_note}
                </span>
              </div>
              <div :if={@booking.notes} class="mt-3">
                <p class="text-sm text-primary-400">Poznámka rezervace</p>
                <p class="text-primary-500">{@booking.notes}</p>
              </div>
            </div>

            <%!-- Invoice Details --%>
            <.live_component
              module={CozyCheckoutWeb.BookingLive.InvoiceComponent}
              id="booking-invoice"
              booking={@booking}
            />
          </div>
          <div class="contents lg:flex lg:min-w-0 lg:flex-col lg:gap-4">
            <section
              id="booking-meals"
              class="order-2 min-w-0 bg-white shadow rounded-lg p-4 lg:order-none"
            >
              <div class="mb-3 flex flex-wrap items-center gap-x-4 gap-y-2">
                <h2 class="text-lg font-bold text-primary-500">Stravování</h2>
                <.link
                  id="booking-menu-link"
                  navigate={~p"/admin/bookings/#{@booking.id}/menu"}
                  class="font-semibold text-tertiary-600 underline"
                >Menu rezervace</.link>
                <.link
                  :if={
                    @booking.check_out_date && @booking.meal_plan != "none" &&
                      @booking.status != "cancelled"
                  }
                  id="booking-shopping-link"
                  navigate={
                    ~p"/admin/kitchen-shopping?#{%{from: Date.to_iso8601(@booking.check_in_date), to: Date.to_iso8601(@booking.check_out_date), booking: @booking.id}}"
                  }
                  class="text-sm font-semibold text-emerald-700 underline"
                >Nákup pro pobyt</.link>
              </div>
              <p id="booking-meal-plan" class="font-semibold">
                {meal_plan_label(@booking.meal_plan)}
              </p>
              <p
                :if={@booking.meal_plan != "none" and not @meal_details_complete}
                id="booking-meals-incomplete"
                class="mt-2 text-warning"
              >
                Rezervace není zahrnuta do součtů porcí. Doplňte stravování a oba počty osob
                (včetně nul), nebo potvrďte pobyt bez stravy.
              </p>
              <div :if={@booking.dietary_restrictions} class="mt-3">
                <p class="text-sm text-primary-400">Alergie a diety</p>
                <div class="bg-error-light border-l-4 border-error px-4 py-3 rounded">
                  <p class="text-error whitespace-pre-line">{@booking.dietary_restrictions}</p>
                </div>
              </div>
              <details id="booking-meal-details" phx-hook="ReservationDisclosure">
                <summary class="cursor-pointer py-2">Podrobnosti stravování a porce</summary>

                <div :if={@meal_details_complete} class="mt-3">
                  <p>{@booking.meal_adults} dospělí · {@booking.meal_children} děti</p>
                  <p class="mt-1 text-sm text-primary-400">
                    První jídlo: {meal_label(@booking.first_meal)} · Poslední jídlo: {meal_label(
                      @booking.last_meal
                    )}
                  </p>
                  <p :if={@booking.status == "cancelled"} class="mt-2 text-warning">
                    Zrušená rezervace se nezapočítává do porcí.
                  </p>
                  <div id="booking-meal-schedule" class="mt-3">
                    <div class="mt-2 overflow-x-auto">
                      <table class="w-full text-left">
                        <thead>
                          <tr>
                            <th class="p-2">Den</th><th class="p-2">Snídaně</th>
                            <th class="p-2">Oběd</th><th class="p-2">Večeře</th>
                          </tr>
                        </thead>
                        <tbody id="booking-meal-days" phx-update="stream">
                          <tr
                            :for={{id, day} <- @streams.meal_days}
                            id={id}
                            class="border-t border-secondary-200"
                          >
                            <td class="p-2">{Calendar.strftime(day.date, "%d.%m. %Y")}</td>
                            <td :for={type <- ["breakfast", "lunch", "dinner"]} class="p-2">
                              <.portion_count
                                id={"booking-portions-#{day.date}-#{type}"}
                                counts={Map.fetch!(day.counts, type)}
                              />
                            </td>
                          </tr>
                        </tbody>
                      </table>
                    </div>
                  </div>
                </div>
              </details>
            </section>

            <%!-- Kontakt --%>
            <div class="order-4 min-w-0 bg-white shadow rounded-lg p-4 lg:order-none">
              <h2 class="text-lg font-bold text-primary-500 mb-3">Kontakt</h2>
              <div class="grid grid-cols-1 gap-3 sm:grid-cols-2">
                <div :if={@booking.guest.email}>
                  <p class="text-sm text-primary-400">E-mail</p>
                  <p class="text-sm font-medium break-words text-primary-500">
                    {@booking.guest.email}
                  </p>
                </div>
                <div :if={@booking.guest.phone}>
                  <p class="text-sm text-primary-400">Telefon</p>
                  <p class="text-sm font-medium break-words text-primary-500">
                    {@booking.guest.phone}
                  </p>
                </div>
              </div>
              <div :if={@booking.guest.notes} class="mt-3">
                <p class="text-sm text-primary-400">Poznámka hosta</p>
                <p class="text-primary-500">{@booking.guest.notes}</p>
              </div>
            </div>

            <%!-- Associated Orders --%>
            <details
              id="booking-orders"
              phx-hook="ReservationDisclosure"
              class="order-6 min-w-0 bg-white shadow rounded-lg p-4 lg:order-none"
            >
              <summary class="cursor-pointer font-semibold">
                Barové objednávky · {length(@booking.orders)}
              </summary>
              <%= if @booking.orders == [] do %>
                <p class="text-primary-400">Zatím žádné objednávky.</p>
              <% else %>
                <div class="overflow-x-auto">
                  <table class="min-w-full divide-y divide-gray-200">
                    <thead class="bg-secondary-50">
                      <tr>
                        <th class="px-3 py-2 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                          Order Date
                        </th>
                        <th class="px-3 py-2 text-left text-xs font-medium text-primary-400 uppercase tracking-wider">
                          Status
                        </th>
                        <th class="px-3 py-2 text-right text-xs font-medium text-primary-400 uppercase tracking-wider">
                          Total
                        </th>
                        <th class="px-3 py-2 text-right text-xs font-medium text-primary-400 uppercase tracking-wider">
                          Actions
                        </th>
                      </tr>
                    </thead>
                    <tbody class="bg-white divide-y divide-gray-200">
                      <tr :for={order <- @booking.orders} class="hover:bg-secondary-50">
                        <td class="px-3 py-2 whitespace-nowrap text-sm text-primary-500">
                          {Calendar.strftime(order.inserted_at, "%d.%m. %Y %H:%M")}
                        </td>
                        <td class="px-3 py-2 whitespace-nowrap">
                          <span class={[
                            "px-2 inline-flex text-xs leading-5 font-semibold rounded-full",
                            order_status_badge_class(order.status)
                          ]}>
                            {String.capitalize(order.status)}
                          </span>
                        </td>
                        <td class="px-3 py-2 whitespace-nowrap text-sm text-primary-500 text-right">
                          {CozyCheckoutWeb.CurrencyHelper.format_currency(order.total_amount)}
                        </td>
                        <td class="px-3 py-2 whitespace-nowrap text-right text-sm font-medium">
                          <.link
                            navigate={~p"/admin/orders/#{order}"}
                            class="text-tertiary-600 hover:text-white-900"
                          >
                            View
                          </.link>
                        </td>
                      </tr>
                    </tbody>
                  </table>
                </div>
              <% end %>
            </details>
          </div>
          <%!-- Email History --%>
          <details
            id="booking-email-history"
            open={@open_communication}
            phx-hook="ReservationDisclosure"
            data-force-open={
              to_string(Enum.any?(@email_deliveries, &(&1.state in ["failed", "retrying"])))
            }
            class="order-5 min-w-0 rounded-lg bg-white p-4 shadow lg:col-span-2 lg:order-none"
          >
            <summary class="cursor-pointer font-semibold">
              Komunikace
            </summary>
            <details
              :if={@mail_creation_sources != []}
              id="mail-creation-provenance"
              class="my-2 text-sm"
            >
              <summary class="cursor-pointer">Podklady ze založení rezervace</summary>
              <p :for={source <- @mail_creation_sources}>
                <.link
                  href={~p"/admin/correspondence/messages/#{source.id}"}
                  target="_blank"
                  rel="noopener"
                  class="underline break-words"
                >{source.subject || "Bez předmětu"}</.link>
              </p>
            </details>
            <.link
              patch={build_path_with_params(~p"/admin/bookings/#{@booking.id}", Map.merge(@filter_params, %{"communication" => "true", "view" => if(@thread_view, do: "messages", else: "threads")})) <> "#booking-email-history"}
              class="btn btn-sm mail-action my-3"
            >{if @thread_view, do: "Zprávy jednotlivě", else: "Konverzační vlákna"}</.link>
            <.live_component
              :if={@thread_view}
              module={CozyCheckoutWeb.ConversationBrowser}
              mail_editor_recovery={@mail_editor_recovery}
              id="booking-conversations"
              booking_id={@booking.id}
              unread_only={false}
              refresh_token={@mail_refresh}
            />
            <.live_component
              :if={!@thread_view}
              module={CozyCheckoutWeb.CorrespondenceComponent}
              mail_editor_recovery={@mail_editor_recovery}
              id="booking-correspondence"
              booking_id={@booking.id}
              refresh_token={@mail_refresh}
            />
            <h3 class="font-semibold my-3">
              E-maily odeslané z aplikace · {length(@email_deliveries)}
            </h3>
            <p :if={@email_deliveries == []} class="text-primary-400">
              Zatím žádné zprávy.
            </p>
            <div :if={@email_deliveries != []} class="space-y-3">
              <article
                :for={delivery <- @email_deliveries}
                id={"booking-email-delivery-#{delivery.id}"}
                class="rounded-lg border border-secondary-200 p-4"
              >
                <div class="flex flex-wrap items-start justify-between gap-3">
                  <div class="min-w-0">
                    <p class="break-all font-semibold text-primary-700">
                      {delivery.recipient_email}
                    </p>
                    <p class="mt-1 text-sm text-primary-500">{delivery.subject}</p>
                    <details>
                      <summary class="cursor-pointer text-xs py-2">
                        Technické údaje odeslání
                      </summary>

                      <p class="mt-1 text-xs text-primary-400">
                        {email_content_label(delivery.content_mode, delivery.template_id)} · Queued {format_email_datetime(
                          delivery.inserted_at
                        )}
                      </p>
                      <p :if={delivery.started_at} class="mt-1 text-xs text-primary-400">
                        Attempt started {format_email_datetime(delivery.started_at)}
                      </p>
                      <p :if={delivery.accepted_at} class="mt-1 text-xs text-primary-400">
                        Accepted by provider {format_email_datetime(delivery.accepted_at)}
                      </p>
                      <p
                        :if={delivery.completed_at && delivery.state != "accepted"}
                        class="mt-1 text-xs text-primary-400"
                      >
                        Finished {format_email_datetime(delivery.completed_at)}
                      </p>
                    </details>

                    <p :if={delivery.last_error} class="mt-1 text-sm text-error">
                      {delivery.last_error}
                    </p>
                  </div>
                  <span class={[
                    "rounded-full px-3 py-1 text-xs font-semibold",
                    email_delivery_badge_class(delivery.state)
                  ]}>
                    {email_delivery_state_label(delivery.state)}
                  </span>
                </div>
              </article>
            </div>
          </details>
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp booking_status_label("upcoming"), do: "Nadcházející"
  defp booking_status_label("active"), do: "Probíhá"
  defp booking_status_label("completed"), do: "Dokončený"
  defp booking_status_label("cancelled"), do: "Zrušený"
  defp booking_status_label(status), do: status

  defp status_badge_class("upcoming"), do: "bg-tertiary-100 text-tertiary-800"
  defp status_badge_class("active"), do: "bg-success-light text-success-dark"
  defp status_badge_class("completed"), do: "bg-secondary-100 text-primary-500"
  defp status_badge_class("cancelled"), do: "bg-error-light text-error-dark"
  defp status_badge_class(_), do: "bg-secondary-100 text-primary-500"

  defp order_status_badge_class("open"), do: "bg-warning-light text-warning-dark"
  defp order_status_badge_class("paid"), do: "bg-success-light text-success-dark"
  defp order_status_badge_class("partially_paid"), do: "bg-tertiary-100 text-tertiary-800"
  defp order_status_badge_class("cancelled"), do: "bg-error-light text-error-dark"
  defp order_status_badge_class(_), do: "bg-secondary-100 text-primary-500"

  defp email_content_label("template", template_id), do: "Template: #{template_id}"
  defp email_content_label("custom", _template_id), do: "Custom message"
  defp email_content_label(_mode, _template_id), do: "Email"

  defp email_delivery_state_label("queued"), do: "Queued"
  defp email_delivery_state_label("sending"), do: "Sending"
  defp email_delivery_state_label("retrying"), do: "Retrying"
  defp email_delivery_state_label("accepted"), do: "Accepted by provider"
  defp email_delivery_state_label("failed"), do: "Failed"
  defp email_delivery_state_label("unknown"), do: "Nejasný výsledek SMTP – ověřte komunikaci"
  defp email_delivery_state_label(_state), do: "Unknown"

  defp email_delivery_badge_class("accepted"), do: "bg-success-light text-success-dark"
  defp email_delivery_badge_class("failed"), do: "bg-error-light text-error-dark"
  defp email_delivery_badge_class("sending"), do: "bg-info-light text-tertiary-800"
  defp email_delivery_badge_class("retrying"), do: "bg-warning-light text-warning-dark"
  defp email_delivery_badge_class(_state), do: "bg-secondary-100 text-primary-500"

  defp format_email_datetime(datetime),
    do: Calendar.strftime(datetime, "%d.%m. %Y %H:%M")
end
