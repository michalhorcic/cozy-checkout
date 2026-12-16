defmodule CozyCheckoutWeb.BookingLive.Index do
  use CozyCheckoutWeb, :live_view

  alias CozyCheckout.Bookings
  alias CozyCheckout.Abra.Bank
  alias CozyCheckout.Billing.BookingSummary
  alias CozyCheckout.Bookings.CommunicationSummary
  alias CozyCheckout.Billing.Presentation
  alias CozyCheckout.Bookings.Booking
  alias CozyCheckout.Meals.MenuPlanning

  import CozyCheckoutWeb.FlopComponents

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(catering_errors: %{}, bank_booking: nil, mail_booking_counts: %{})
     |> CozyCheckoutWeb.MailOverview.mount()}
  end

  # Apply default filter to show only current and future bookings
  defp apply_default_filters(params) do
    if Map.get(params, "show_all") == "true" do
      params
    else
      Map.put(params, "show_current_and_future", "true")
    end
  end

  @impl true
  def handle_params(params, _url, socket) do
    # Keep the selected date scope when searching or filtering bookings
    params_with_defaults = apply_default_filters(params)

    # Normalize params: convert indexed maps to arrays for Flop
    normalized_params = normalize_flop_params(params_with_defaults)

    socket =
      case Bookings.list_bookings_with_flop(normalized_params) do
        {:ok, {bookings, meta}} ->
          summaries = BookingSummary.for_bookings(Enum.map(bookings, & &1.id))

          booking_ids = Enum.map(bookings, & &1.id)
          communications = CommunicationSummary.for_bookings(booking_ids)
          rooms = CozyCheckout.Rooms.rooms_for_bookings(booking_ids)

          # Add rooms and the financial summary to each booking
          bookings_with_rooms =
            Enum.map(bookings, fn booking ->
              booking
              |> Map.put(:communications, Map.fetch!(communications, booking.id))
              |> Map.put(:rooms_list, Map.get(rooms, booking.id, []))
              |> Map.put(:billing_summary, Map.fetch!(summaries, booking.id))
            end)

          socket
          |> assign(:advance_coverage, Bookings.advance_coverage(normalized_params))
          |> assign(:bookings, bookings_with_rooms)
          |> assign(:pending_bank_bookings, Bank.pending_booking_ids(Enum.map(bookings, & &1.id)))
          |> assign(:menu_variants, MenuPlanning.list_variants())
          |> assign(
            :booking_menus,
            MenuPlanning.booking_menu_summaries(Enum.map(bookings, & &1.id))
          )
          |> assign(:meta, meta)
          |> assign(:current_params, params)

        {:error, meta} ->
          socket
          |> assign(:advance_coverage, %{total: 0, issued: 0, percent: nil})
          |> assign(:bookings, [])
          |> assign(:pending_bank_bookings, MapSet.new())
          |> assign(:menu_variants, [])
          |> assign(:booking_menus, %{})
          |> assign(:meta, meta)
          |> assign(:current_params, params)
      end

    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :edit, %{"id" => id}) do
    socket
    |> assign(:page_title, "Upravit rezervaci")
    |> assign(:booking, Bookings.get_booking!(id))
  end

  defp apply_action(socket, :new, _params) do
    socket
    |> assign(:page_title, "Nová rezervace")
    |> assign(:booking, %Booking{})
  end

  defp apply_action(socket, :index, _params) do
    socket
    |> assign(:page_title, "Bookings")
    |> assign(:booking, nil)
  end

  @impl true
  def handle_info({CozyCheckoutWeb.BillingLive.BankPaymentDialog, :payment_saved}, socket) do
    handle_params(socket.assigns.current_params, nil, socket)
  end

  @impl true
  def handle_info({CozyCheckoutWeb.BookingLive.FormComponent, {:saved, _booking}}, socket) do
    # Re-fetch bookings to show updated data, preserving current filters
    {:noreply,
     push_patch(socket,
       to: build_path_with_params(~p"/admin/bookings", socket.assigns.current_params)
     )}
  end

  @impl true
  def handle_info({:guest_created, guest}, socket) do
    # Forward the message to the FormComponent
    send_update(CozyCheckoutWeb.BookingLive.FormComponent,
      id: socket.assigns.booking.id || :new,
      guest_created: guest
    )

    {:noreply, socket}
  end

  @impl true
  def handle_event("open-bank-payment", %{"id" => id}, socket) do
    booking = Enum.find(socket.assigns.bookings, &(&1.id == id))
    {:noreply, assign(socket, :bank_booking, booking)}
  end

  def handle_event("close-bank-payment", _, socket),
    do: {:noreply, assign(socket, :bank_booking, nil)}

  def handle_event(
        "update_catering",
        %{"id" => id, "inline" => attrs, "_target" => ["inline", field]},
        socket
      )
      when field in ["meal_plan", "meal_adults", "meal_children"] do
    booking = Bookings.get_booking!(id)

    attrs = Map.take(attrs, [field])

    attrs =
      if field == "meal_plan" and attrs[field] in ["half_board", "full_board"] do
        attrs
        |> Map.put("first_meal", booking.first_meal || "dinner")
        |> Map.put("last_meal", booking.last_meal || "breakfast")
      else
        attrs
      end

    result =
      if booking.status == "cancelled",
        do: {:error, :cancelled},
        else: Bookings.update_booking(booking, attrs)

    catering_result(socket, id, result)
  end

  def handle_event(
        "assign_menu",
        %{"id" => id, "selection" => %{"variant_id" => variant_id}},
        socket
      ) do
    result =
      case {socket.assigns.booking_menus[id], Ecto.UUID.cast(variant_id)} do
        {nil, {:ok, variant_id}} -> MenuPlanning.assign_variant(id, variant_id)
        _ -> {:error, :variant_unavailable}
      end

    catering_result(socket, id, result)
  end

  @impl true
  def handle_event("delete", %{"id" => id}, socket) do
    booking = Bookings.get_booking!(id)
    {:ok, _} = Bookings.delete_booking(booking)

    # Re-fetch bookings after delete, preserving current filters
    {:noreply,
     push_patch(socket,
       to: build_path_with_params(~p"/admin/bookings", socket.assigns.current_params)
     )}
  end

  @impl true
  def handle_event("update_booking_status", %{"id" => id, "status" => status}, socket) do
    booking = Bookings.get_booking!(id)

    case Bookings.update_booking(booking, %{status: status}) do
      {:ok, _booking} ->
        {:noreply,
         socket
         |> put_flash(:info, "Booking status updated successfully")
         |> push_patch(
           to: build_path_with_params(~p"/admin/bookings", socket.assigns.current_params)
         )}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Failed to update booking status")}
    end
  end

  @impl true
  def handle_event("filter", params, socket) do
    # Preserve show_all parameter when filtering
    filter_params = build_filter_params(params, socket.assigns.current_params)
    {:noreply, push_patch(socket, to: ~p"/admin/bookings?#{filter_params}")}
  end

  # Helper to build filter params from form
  defp build_filter_params(params, current_params) do
    filters =
      case params["filters"] do
        nil ->
          []

        filters_map ->
          filters_map
          |> Enum.map(fn {_idx, filter} ->
            # Only include filters with non-empty values
            if filter["value"] && filter["value"] != "" do
              %{
                "field" => filter["field"],
                "op" => filter["op"] || "==",
                "value" => filter["value"]
              }
            else
              nil
            end
          end)
          |> Enum.reject(&is_nil/1)
          |> Enum.with_index()
          |> Enum.into(%{}, fn {filter, idx} ->
            {to_string(idx), filter}
          end)
      end

    # Preserve existing params including custom filters
    result =
      %{
        "filters" => filters,
        "page" => params["page"],
        "page_size" => params["page_size"],
        "invoice_state" => params["invoice_state"],
        "guest_search" => params["guest_search"]
      }
      |> Enum.reject(fn {_k, v} -> is_nil(v) || v == %{} || v == "" end)
      |> Map.new()

    # Preserve show_all from current params if it exists
    if Map.get(current_params, "show_all") == "true" do
      Map.put(result, "show_all", "true")
    else
      result
    end
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :billing_today, CozyCheckout.Billing.today())

    ~H"""
    <Layouts.app
      flash={@flash}
      show_header={false}
      main_class="px-4 py-6 sm:px-6"
      content_class="w-full"
    >
      <div :if={@live_action not in [:new, :edit]} id="bookings-page" class="mx-auto w-full">
        <div class="mb-6 flex flex-wrap items-center justify-between gap-4">
          <div>
            <.link
              navigate={~p"/admin"}
              class="text-tertiary-600 hover:text-tertiary-800 mb-2 inline-block"
            >
              ← Back to Dashboard
            </.link>
            <div class="flex flex-wrap items-center gap-x-4 gap-y-1">
              <h1 class="text-2xl font-bold text-primary-500 sm:text-4xl">{@page_title}</h1>
              <CozyCheckoutWeb.MailOverview.overview counts={@mail_counts} status={@mail_sync} />
            </div>
          </div>
          <div class="flex flex-wrap gap-2">
            <.link navigate={~p"/admin/bookings/calendar"}>
              <.button>
                <.icon name="hero-calendar" class="w-5 h-5 mr-2" /> Calendar
              </.button>
            </.link>
            <.link navigate={~p"/admin/bookings/timeline"}>
              <.button>
                <.icon name="hero-bars-3" class="w-5 h-5 mr-2" /> Timeline
              </.button>
            </.link>
            <.link patch={build_path_with_params(~p"/admin/bookings/new", @current_params)}>
              <.button>
                <.icon name="hero-plus" class="w-5 h-5 mr-2" /> New Booking
              </.button>
            </.link>
          </div>
        </div>

        <div class="bg-white shadow-lg rounded-lg">
          <!-- Filter Form -->
          <.filter_form meta={@meta} path={~p"/admin/bookings"} id="bookings-filter">
            <:filter>
              <.input
                type="select"
                name="invoice_state"
                label="Doklady a úhrady"
                options={BookingSummary.filter_options()}
                value={Map.get(@current_params, "invoice_state", "")}
              />
            </:filter>
            <:filter>
              <.input
                type="text"
                name="guest_search"
                label="Guest Name/Email"
                placeholder="Search by name or email"
                value={Map.get(@current_params, "guest_search", "")}
              />
            </:filter>
            <:filter>
              <input type="hidden" name="filters[0][field]" value="status" />
              <input type="hidden" name="filters[0][op]" value="==" />
              <.input
                type="select"
                name="filters[0][value]"
                label="Status"
                options={[
                  {"All", ""},
                  {"Upcoming", "upcoming"},
                  {"Active", "active"},
                  {"Completed", "completed"},
                  {"Cancelled", "cancelled"}
                ]}
                value={get_filter_value(@meta, :status)}
              />
            </:filter>
            <:filter>
              <input type="hidden" name="filters[1][field]" value="check_in_date" />
              <input type="hidden" name="filters[1][op]" value=">=" />
              <.input
                type="date"
                name="filters[1][value]"
                label="Check-in From"
                value={get_filter_value(@meta, :check_in_date)}
              />
            </:filter>
            <:filter>
              <input type="hidden" name="filters[2][field]" value="check_in_date" />
              <input type="hidden" name="filters[2][op]" value="<=" />
              <.input
                type="date"
                name="filters[2][value]"
                label="Check-in To"
                value={get_filter_value(@meta, :check_in_date)}
              />
            </:filter>
            <:filter>
              <input type="hidden" name="filters[3][field]" value="short_note" />
              <input type="hidden" name="filters[3][op]" value="==" />
              <.input
                type="text"
                name="filters[3][value]"
                label="Group/Tag"
                placeholder="Filter by short note"
                value={get_filter_value(@meta, :short_note)}
              />
            </:filter>
          </.filter_form>

          <!-- View toggle -->
          <div class="px-4 py-3 bg-secondary-50 border-t border-secondary-200 flex flex-wrap items-center justify-between gap-2">
            <div class="flex flex-wrap items-center gap-2">
              <%= if Map.get(@current_params, "show_all") == "true" do %>
                <span class="text-sm text-primary-500">
                  <.icon name="hero-eye" class="w-4 h-4 inline-block" />
                  Showing all bookings (including past)
                </span>
                <.link
                  navigate={~p"/admin/bookings"}
                  class="text-sm text-tertiary-600 hover:text-tertiary-800 underline"
                >
                  Show only current & future
                </.link>
              <% else %>
                <span class="text-sm text-primary-500">
                  <.icon name="hero-eye" class="w-4 h-4 inline-block" />
                  Showing current and future bookings
                </span>
                <.link
                  navigate={~p"/admin/bookings?show_all=true"}
                  class="text-sm text-tertiary-600 hover:text-tertiary-800 underline"
                >
                  Show all bookings
                </.link>
              <% end %>
            </div>
          </div>

          <div
            id="booking-advance-coverage"
            class="border-t border-secondary-200 px-4 py-3 text-sm text-primary-500"
            title="Podíl rezervací s alespoň jednou vydanou zálohovou fakturou. Všechny výsledky aktuálních filtrů, včetně dalších stránek."
          >
            Zálohovka vydána:
            <strong>{if @advance_coverage.percent,
              do: Presentation.number(@advance_coverage.percent) <> " %",
              else: "—"}</strong>
            · {@advance_coverage.issued}/{@advance_coverage.total} rezervací
          </div>

          <!-- Fixed desktop columns and stacked cards on narrow screens. -->
          <div id="bookings-table-container" class="px-3 pb-2 2xl:px-0">
            <table
              id="bookings-table"
              class="w-full 2xl:table-fixed [&_.fieldset]:mb-0 [&_.fieldset]:p-0 [&_.fieldset]:gap-0 [&_.label]:text-xs [&_.label]:mb-1"
            >
              <colgroup class="hidden 2xl:table-column-group">
                <col class="w-[28%]" />
                <col class="w-[148px]" />
                <col />
                <col class="w-[204px]" />
                <col class="w-[200px]" />
                <col class="w-[100px]" />
              </colgroup>
              <thead class="hidden bg-secondary-50 2xl:table-header-group">
                <tr class="text-left text-xs font-semibold text-primary-400">
                  <th class="px-3 py-3">
                    <span>Rezervace a pobyt</span>
                    <div class="mt-1 flex flex-wrap gap-x-3 gap-y-1 font-normal">
                      <.link
                        id="bookings-sort-arrival"
                        patch={
                          build_path(
                            ~p"/admin/bookings",
                            @meta,
                            :order,
                            :check_in_date,
                            @current_params
                          )
                        }
                        class="inline-flex items-center gap-1 hover:text-tertiary-600"
                      >
                        Příjezd <.sort_icon meta={@meta} field={:check_in_date} />
                      </.link>
                      <.link
                        id="bookings-sort-departure"
                        patch={
                          build_path(
                            ~p"/admin/bookings",
                            @meta,
                            :order,
                            :check_out_date,
                            @current_params
                          )
                        }
                        class="inline-flex items-center gap-1 hover:text-tertiary-600"
                      >
                        Odjezd <.sort_icon meta={@meta} field={:check_out_date} />
                      </.link>
                      <.link
                        id="bookings-sort-status"
                        patch={
                          build_path(~p"/admin/bookings", @meta, :order, :status, @current_params)
                        }
                        class="inline-flex items-center gap-1 hover:text-tertiary-600"
                      >
                        Stav <.sort_icon meta={@meta} field={:status} />
                      </.link>
                    </div>
                  </th>
                  <th class="px-2 py-3">Stravování</th>
                  <th class="px-2 py-3">Menu</th>
                  <th class="px-2 py-3">Osoby</th>
                  <th class="px-2 py-3">Úhrada / fakturace</th>
                  <th class="px-2 py-3 text-right">Akce</th>
                </tr>
              </thead>
              <tbody class="grid gap-3 bg-white 2xl:table-row-group 2xl:divide-y 2xl:divide-primary-200/60">
                <%= if @bookings == [] do %>
                  <tr>
                    <td colspan="6" class="px-6 py-12 text-center text-primary-400">
                      No bookings found.
                    </td>
                  </tr>
                <% else %>
                  <tr
                    :for={booking <- @bookings}
                    id={"booking-row-#{booking.id}"}
                    class={[
                      "grid min-w-0 grid-cols-2 gap-x-3 rounded-lg border border-primary-200/60 p-3 transition-colors 2xl:table-row 2xl:rounded-none 2xl:border-0 2xl:p-0",
                      billing_row_class(booking, @billing_today)
                    ]}
                  >
                    <td class="col-span-2 min-w-0 px-0 py-2 align-top text-sm text-primary-500 2xl:px-3 2xl:py-3.5">
                      <div
                        :if={
                          CommunicationSummary.welcome_email_due?(
                            booking,
                            booking.communications,
                            @billing_today
                          )
                        }
                        id={"booking-welcome-warning-#{booking.id}"}
                        class="mb-2 flex items-center gap-2 rounded-md border border-warning bg-warning/20 px-2 py-1.5 text-xs font-semibold text-warning-dark"
                      >
                        <.icon name="hero-exclamation-triangle" class="size-4 shrink-0" />
                        Neodeslaný uvítací e-mail
                      </div>
                      <div class="flex min-w-0 items-center gap-2">
                        <.link
                          navigate={
                            build_path_with_params(~p"/admin/bookings/#{booking}", @current_params)
                          }
                          title={booking.guest.name}
                          class="min-w-0 flex-1 truncate font-semibold text-tertiary-700 hover:underline"
                        >
                          {booking.guest.name}
                        </.link>
                        <div
                          class="relative shrink-0"
                          id={"booking-status-#{booking.id}"}
                          phx-click-away={JS.hide(to: "#status-menu-#{booking.id}")}
                        >
                          <button
                            type="button"
                            phx-click={JS.toggle(to: "#status-menu-#{booking.id}")}
                            class="max-w-full min-w-0 text-left inline-flex items-center gap-1.5 hover:opacity-80 transition-opacity"
                            title={"Stav rezervace: " <> stay_label(booking.status)}
                            aria-label={"Změnit stav rezervace: " <> stay_label(booking.status)}
                          >
                            <span class={[
                              "min-w-0 truncate px-2 text-xs leading-5 font-semibold rounded-full",
                              status_badge_class(booking.status)
                            ]}>
                              {stay_label(booking.status)}
                            </span>
                            <.icon name="hero-chevron-down" class="w-3 h-3 text-primary-400" />
                          </button>

                          <div
                            id={"status-menu-#{booking.id}"}
                            class="hidden absolute right-0 z-10 mt-1 w-40 rounded-md shadow-lg bg-white ring-1 ring-black ring-opacity-5"
                          >
                            <div class="py-1" role="menu">
                              <button
                                type="button"
                                phx-click={
                                  JS.push("update_booking_status")
                                  |> JS.hide(to: "#status-menu-#{booking.id}")
                                }
                                phx-value-id={booking.id}
                                phx-value-status="upcoming"
                                class="block w-full text-left px-4 py-2 text-sm hover:bg-secondary-50 transition-colors"
                              >
                                <span class={[
                                  "min-w-0 truncate px-2 text-xs leading-5 font-semibold rounded-full",
                                  status_badge_class("upcoming")
                                ]}>
                                  Přijede
                                </span>
                              </button>
                              <button
                                type="button"
                                phx-click={
                                  JS.push("update_booking_status")
                                  |> JS.hide(to: "#status-menu-#{booking.id}")
                                }
                                phx-value-id={booking.id}
                                phx-value-status="active"
                                class="block w-full text-left px-4 py-2 text-sm hover:bg-secondary-50 transition-colors"
                              >
                                <span class={[
                                  "min-w-0 truncate px-2 text-xs leading-5 font-semibold rounded-full",
                                  status_badge_class("active")
                                ]}>
                                  Na místě
                                </span>
                              </button>
                              <button
                                type="button"
                                phx-click={
                                  JS.push("update_booking_status")
                                  |> JS.hide(to: "#status-menu-#{booking.id}")
                                }
                                phx-value-id={booking.id}
                                phx-value-status="completed"
                                class="block w-full text-left px-4 py-2 text-sm hover:bg-secondary-50 transition-colors"
                              >
                                <span class={[
                                  "min-w-0 truncate px-2 text-xs leading-5 font-semibold rounded-full",
                                  status_badge_class("completed")
                                ]}>
                                  Odjel
                                </span>
                              </button>
                              <button
                                type="button"
                                phx-click={
                                  JS.push("update_booking_status")
                                  |> JS.hide(to: "#status-menu-#{booking.id}")
                                }
                                phx-value-id={booking.id}
                                phx-value-status="cancelled"
                                class="block w-full text-left px-4 py-2 text-sm hover:bg-secondary-50 transition-colors"
                              >
                                <span class={[
                                  "min-w-0 truncate px-2 text-xs leading-5 font-semibold rounded-full",
                                  status_badge_class("cancelled")
                                ]}>
                                  Zrušeno
                                </span>
                              </button>
                            </div>
                          </div>
                        </div>
                      </div>
                      <span
                        :if={booking.short_note}
                        class="mt-1 inline-block max-w-full truncate rounded bg-info-light px-1.5 text-xs text-tertiary-800"
                        title={booking.short_note}
                      >
                        {booking.short_note}
                      </span>
                      <div
                        id={"booking-stay-#{booking.id}"}
                        class="mt-1 flex flex-wrap items-center gap-x-2 gap-y-1 text-xs text-primary-400"
                      >
                        <span class="inline-flex items-center gap-1">
                          <.icon name="hero-calendar-days" class="size-3.5 shrink-0" />
                          <time datetime={booking.check_in_date}>{Calendar.strftime(
                            booking.check_in_date,
                            "%d.%m. %Y"
                          )}</time>
                          <span>–</span>
                          <time :if={booking.check_out_date} datetime={booking.check_out_date}>{Calendar.strftime(
                            booking.check_out_date,
                            "%d.%m. %Y"
                          )}</time>
                          <span :if={is_nil(booking.check_out_date)}>odjezd nevyplněn</span>
                        </span>
                        <span
                          :if={booking.check_out_date}
                          title="Počet nocí"
                          class="inline-flex items-center gap-1"
                        >
                          <.icon name="hero-moon" class="size-3.5 shrink-0" />
                          {Date.diff(booking.check_out_date, booking.check_in_date)} nocí
                        </span>
                      </div>
                      <div
                        :if={booking.rooms_list != []}
                        id={"booking-rooms-#{booking.id}"}
                        class="mt-1 flex min-w-0 items-center gap-1 text-xs text-primary-400"
                        title={"Pokoje: " <> Enum.map_join(booking.rooms_list, ", ", & &1.room_number)}
                      >
                        <.icon name="hero-key" class="size-3.5 shrink-0" />
                        <span class="truncate">Pokoj: {Enum.map_join(
                          booking.rooms_list,
                          ", ",
                          & &1.room_number
                        )}</span>
                      </div>
                    </td>
                    <.catering_cells
                      booking={booking}
                      variants={@menu_variants}
                      return_to={build_path_with_params(~p"/admin/bookings", @current_params)}
                      menu={@booking_menus[booking.id]}
                      error={@catering_errors[booking.id]}
                    />
                    <td class="min-w-0 py-2 align-top 2xl:px-2 2xl:py-3.5">
                      <div class="mb-1 text-xs font-medium text-primary-400 2xl:hidden">
                        Úhrada / fakturace
                      </div>
                      <div class="space-y-1.5">
                        <.billing_summary booking={booking} summary={booking.billing_summary} />
                        <.communication_summary booking={booking} summary={booking.communications} />
                        <button
                          :if={MapSet.member?(@pending_bank_bookings, booking.id)}
                          id={"booking-bank-pending-#{booking.id}"}
                          type="button"
                          phx-click="open-bank-payment"
                          phx-value-id={booking.id}
                          aria-haspopup="dialog"
                          aria-controls="booking-bank-payment-modal"
                          class="flex items-start gap-1.5 rounded text-left text-xs font-medium text-warning-dark hover:underline focus-visible:outline-2 focus-visible:outline-offset-2"
                          title="Nalezen návrh podle VS. Přijetí platby ještě není ověřeno."
                        >
                          <.icon name="hero-banknotes" class="size-3.5 shrink-0 mt-0.5" />
                          <span>Platba z banky k ověření</span>
                        </button>
                      </div>
                    </td>
                    <td class="col-span-2 min-w-0 py-2 text-right align-top 2xl:px-2 2xl:py-3.5">
                      <div class="flex justify-end gap-1">
                        <.link
                          id={"booking-view-#{booking.id}"}
                          navigate={
                            build_path_with_params(~p"/admin/bookings/#{booking}", @current_params)
                          }
                          title="Detail rezervace"
                          aria-label="Detail rezervace"
                          class="inline-flex size-7 items-center justify-center rounded text-tertiary-600 hover:bg-tertiary-100 focus-visible:outline-2"
                        >
                          <.icon name="hero-eye" class="size-4" />
                        </.link>
                        <.link
                          id={"booking-edit-#{booking.id}"}
                          patch={
                            build_path_with_params(
                              ~p"/admin/bookings/#{booking}/edit",
                              @current_params
                            )
                          }
                          title="Upravit rezervaci"
                          aria-label="Upravit rezervaci"
                          class="inline-flex size-7 items-center justify-center rounded text-tertiary-600 hover:bg-tertiary-100 focus-visible:outline-2"
                        >
                          <.icon name="hero-pencil-square" class="size-4" />
                        </.link>
                        <button
                          id={"booking-delete-#{booking.id}"}
                          type="button"
                          phx-click={JS.push("delete", value: %{id: booking.id})}
                          data-confirm="Are you sure? This will not delete associated orders."
                          title="Smazat rezervaci"
                          aria-label="Smazat rezervaci"
                          class="inline-flex size-7 items-center justify-center rounded text-error hover:bg-error-light focus-visible:outline-2"
                        >
                          <.icon name="hero-trash" class="size-4" />
                        </button>
                      </div>
                    </td>
                  </tr>
                <% end %>
              </tbody>
            </table>
          </div>
          <!-- Pagination -->
          <.pagination meta={@meta} path={~p"/admin/bookings"} />
        </div>

        <.modal
          :if={@bank_booking}
          id="booking-bank-payment-modal"
          show
          on_cancel={JS.push("close-bank-payment")}
        >
          <.live_component
            module={CozyCheckoutWeb.BillingLive.BankPaymentDialog}
            id={"booking-bank-payment-#{@bank_booking.id}"}
            booking={@bank_booking}
          />
        </.modal>
      </div>
      <section
        :if={@live_action in [:new, :edit]}
        id="booking-editor-page"
        class="mx-auto max-w-3xl rounded-xl bg-white p-4 sm:p-6"
      >
        <.link
          patch={build_path_with_params(~p"/admin/bookings", @current_params)}
          class="link mb-4 inline-block"
        >← Zpět na rezervace</.link>
        <.live_component
          module={CozyCheckoutWeb.BookingLive.FormComponent}
          id={@booking.id || :new}
          title={@page_title}
          action={@live_action}
          booking={@booking}
          patch={build_path_with_params(~p"/admin/bookings", @current_params)}
        />
      </section>
    </Layouts.app>
    """
  end

  attr :booking, :map, required: true
  attr :summary, :map, required: true

  defp communication_summary(assigns) do
    ~H"""
    <div
      id={"booking-emails-#{@booking.id}"}
      class="flex flex-wrap items-center gap-x-3 gap-y-1 text-xs"
    >
      <.link
        id={"booking-invoice-email-#{@booking.id}"}
        navigate={~p"/admin/bookings/#{@booking.id}/billing"}
        class={[
          "inline-flex min-h-6 items-center gap-1 rounded hover:underline focus-visible:outline-2",
          cond do
            @summary.invoice_failed > 0 -> "font-semibold text-error"
            @summary.invoice_pending > 0 -> "text-warning-dark"
            true -> "text-primary-500"
          end
        ]}
        title="Odeslání faktur: přijato poskytovatelem k odeslání nebo předáno ručně. Podrobnosti ve fakturaci."
      >
        <.icon name="hero-banknotes" class="size-3.5 shrink-0" />
        <%= if @summary.invoice_count == 0 do %>
          Bez faktur
        <% else %>
          Odesláno {@summary.invoice_sent}/{@summary.invoice_count}
        <% end %>
        <span :if={@summary.invoice_pending > 0}>· čeká {@summary.invoice_pending}</span>
        <span :if={@summary.invoice_failed > 0} class="font-semibold text-error">· chyba {@summary.invoice_failed}</span>
      </.link>
      <.link
        id={"booking-welcome-email-#{@booking.id}"}
        navigate={~p"/admin/bookings/#{@booking.id}"}
        class={[
          "inline-flex min-h-6 items-center gap-1 rounded hover:underline focus-visible:outline-2",
          case @summary.welcome do
            :failed -> "text-error"
            :unsent -> "text-warning-dark"
            :sent -> "text-success-dark"
            _ -> "text-primary-400"
          end
        ]}
        title={"Uvítací e-mail: " <> welcome_label(@summary.welcome)}
        aria-label={"Uvítací e-mail: " <> welcome_label(@summary.welcome)}
      >
        <.icon name="hero-hand-raised" class="size-3.5 shrink-0" />
        <span :if={@summary.welcome == :failed}>Chyba uvítání</span>
        <.icon
          :if={@summary.welcome != :failed}
          name={welcome_icon(@summary.welcome)}
          class="size-4 shrink-0"
        />
      </.link>
    </div>
    """
  end

  defp welcome_label(:sent), do: "odesláno"
  defp welcome_label(:pending), do: "čeká na odeslání"
  defp welcome_label(:failed), do: "chyba odeslání"
  defp welcome_label(:unsent), do: "neodesláno"

  defp welcome_icon(:sent), do: "hero-check"
  defp welcome_icon(:pending), do: "hero-clock"
  defp welcome_icon(:unsent), do: "hero-envelope"

  defp stay_label("upcoming"), do: "Přijede"
  defp stay_label("active"), do: "Na místě"
  defp stay_label("completed"), do: "Odjel"
  defp stay_label("cancelled"), do: "Zrušeno"
  defp stay_label(status), do: status

  defp billing_row_class(booking, today) do
    summary = booking.billing_summary

    stay_ended? =
      booking.status != "cancelled" and
        (booking.status == "completed" or
           (not is_nil(booking.check_out_date) and Date.before?(booking.check_out_date, today)))

    missing_final? = summary.final_count < summary.account_count or summary.state == "no_document"

    cond do
      summary.state == "personal" ->
        "even:bg-secondary-50 hover:bg-secondary-100"

      summary.overdue ->
        "bg-error/5 even:bg-error/10 hover:bg-error/15 even:hover:bg-error/15"

      summary.payment_state == "overpaid" or
        (summary.final_count > 0 and summary.payment_state in ["unpaid", "partial"]) or
          (stay_ended? and missing_final?) ->
        "bg-warning/5 even:bg-warning/10 hover:bg-warning/15 even:hover:bg-warning/15"

      true ->
        "even:bg-secondary-50 hover:bg-secondary-100"
    end
  end

  defp document_label(%{state: "personal"}), do: "Soukromý"
  defp document_label(%{final_count: 0} = summary), do: BookingSummary.label(summary.state)

  defp document_label(summary) do
    "Faktury #{summary.final_count}/#{summary.account_count}"
  end

  defp status_badge_class("upcoming"), do: "bg-tertiary-100 text-tertiary-800"
  defp status_badge_class("active"), do: "bg-success-light text-success-dark"
  defp status_badge_class("completed"), do: "bg-secondary-100 text-primary-500"
  defp status_badge_class("cancelled"), do: "bg-error-light text-error-dark"
  defp status_badge_class(_), do: "bg-secondary-100 text-primary-500"

  attr :booking, :map, required: true
  attr :summary, :map, required: true

  defp billing_summary(assigns) do
    assigns = assign(assigns, :status, assigns.summary.payment_state || assigns.summary.state)

    ~H"""
    <div id={"booking-billing-#{@booking.id}"} phx-hook="BillingPopover" class="text-xs">
      <button
        id={"booking-billing-trigger-#{@booking.id}"}
        type="button"
        popovertarget={"booking-billing-details-#{@booking.id}"}
        aria-haspopup="dialog"
        aria-controls={"booking-billing-details-#{@booking.id}"}
        aria-expanded="false"
        aria-label={"Podrobnosti fakturace: " <> BookingSummary.label(@status)}
        class={[
          "group flex max-w-full flex-wrap items-center gap-1.5 rounded-md text-left hover:opacity-80 focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-tertiary-500"
        ]}
      >
        <span
          id={if @summary.payment_state, do: "booking-payment-#{@booking.id}"}
          class={[
            "inline-flex min-w-0 items-center gap-1 rounded-full px-2 py-0.5 font-bold leading-5",
            if(@summary.overdue,
              do: "bg-error-light text-error-dark",
              else: billing_badge_class(@status)
            )
          ]}
        >
          <span>{BookingSummary.label(@status)}</span>
          <.icon
            :if={@summary.overdue}
            name="hero-exclamation-circle"
            class="size-3.5 shrink-0 text-error"
          />
        </span>
        <span
          :if={@summary.payment_state}
          id={"booking-document-status-#{@booking.id}"}
          class="inline-flex items-center gap-1 text-primary-500"
        >
          <.icon name="hero-document-text" class="size-3.5 shrink-0" />
          {document_label(@summary)}
        </span>
        <span :if={@summary.overdue} class="font-semibold text-error">Po splatnosti</span>
      </button>
      <div
        id={"booking-billing-details-#{@booking.id}"}
        popover="auto"
        role="dialog"
        aria-labelledby={"booking-billing-heading-#{@booking.id}"}
        class={[
          "booking-billing-popover rounded-xl border border-secondary-200 bg-white p-0 text-primary-500 shadow-xl"
        ]}
      >
        <div class={["border-b border-secondary-200 bg-secondary-50 px-4 py-3"]}>
          <div class="flex items-center gap-1">
            <p id={"booking-billing-heading-#{@booking.id}"} class={["font-semibold"]}>
              {BookingSummary.label(@summary.state)}
            </p>

            <CozyCheckoutWeb.BillingComponents.abra_balance_freshness
              :if={@summary.abra_checked_at}
              id={"booking-freshness-#{@booking.id}"}
              checked_at={@summary.abra_checked_at}
              error={@summary.abra_error}
            />
          </div>
          <p :if={@summary.final_number} class={["mt-1 break-all font-mono text-xs text-primary-400"]}>
            {@summary.final_number}
          </p>
        </div>
        <div class={["space-y-3 px-4 py-3 text-sm"]}>
          <p>
            {@summary.account_count - @summary.final_count} plátci čekají na fakturu · {@summary.paid_count}/{@summary.final_count} faktur uhrazeno
          </p>
          <p :if={@summary.payment_state} class={["flex items-center justify-between gap-4"]}>
            <span class={["text-primary-400"]}>Stav úhrady</span>
            <span class={[
              "rounded-full px-2 text-xs font-semibold leading-5",
              billing_badge_class(@status)
            ]}>
              {BookingSummary.label(@status)}
            </span>
          </p>
          <p
            :if={@summary.outstanding}
            id={"booking-balance-#{@booking.id}"}
            class={["flex items-center justify-between gap-4"]}
          >
            <span class={["text-primary-400"]}>
              {if Decimal.lt?(@summary.outstanding, 0), do: "Přeplatek", else: "K úhradě"}
            </span>
            <span class={["whitespace-nowrap font-semibold tabular-nums"]}>
              {CozyCheckoutWeb.CurrencyHelper.format_currency(Decimal.abs(@summary.outstanding))}
            </span>
          </p>

          <p :if={@summary.abra_account_count > 0} class="text-xs text-primary-400">
            Úhrady ABRA ověřeny pro {@summary.abra_account_count}/{@summary.account_count} plátců.
          </p>
          <p
            :if={@summary.overdue}
            id={"booking-overdue-#{@booking.id}"}
            class={["flex items-center gap-1.5 text-xs font-medium text-error"]}
          >
            <.icon name="hero-exclamation-circle" class="size-4 shrink-0" />Po splatnosti
          </p>
          <p :if={@summary.state == "personal"} class={["text-xs text-primary-400"]}>
            Bez finanční evidence. Obsazenost a stravování zůstávají zachované.
          </p>
          <.link
            id={"booking-billing-link-#{@booking.id}"}
            navigate={~p"/admin/bookings/#{@booking.id}/billing"}
            class={[
              "flex items-center justify-between gap-3 border-t border-secondary-200 pt-3 font-medium text-tertiary-700 hover:text-tertiary-800 focus-visible:outline-2 focus-visible:outline-offset-2"
            ]}
          >
            Kalkulace, doklady a platby <.icon name="hero-arrow-up-right" class="size-4" />
          </.link>
        </div>
      </div>
    </div>
    """
  end

  defp billing_badge_class("personal"), do: "bg-secondary-100 text-primary-500"
  defp billing_badge_class("unpaid"), do: "bg-warning-light text-warning-dark"
  defp billing_badge_class("paid"), do: "bg-success-light text-success-dark"

  defp billing_badge_class(state) when state in ["partial", "advance_received", "overpaid"],
    do: "bg-warning-light text-warning-dark"

  defp billing_badge_class("final"), do: "bg-tertiary-100 text-tertiary-800"
  defp billing_badge_class(_), do: "bg-secondary-100 text-primary-500"

  # Convert Phoenix indexed map params (e.g., %{"0" => "value"}) to arrays for Flop
  defp normalize_flop_params(params) do
    params
    |> normalize_array_param("order_by")
    |> normalize_array_param("order_directions")
  end

  defp normalize_array_param(params, key) do
    case Map.get(params, key) do
      # If it's a map with string keys "0", "1", etc., convert to array
      value when is_map(value) ->
        array =
          value
          |> Enum.sort_by(fn {k, _v} -> String.to_integer(k) end)
          |> Enum.map(fn {_k, v} -> v end)

        Map.put(params, key, array)

      # Otherwise, leave it as is
      _ ->
        params
    end
  end

  defp catering_result(socket, id, {:ok, _}) do
    {:noreply,
     socket
     |> assign(:catering_errors, Map.delete(socket.assigns.catering_errors, id))
     |> push_patch(to: build_path_with_params(~p"/admin/bookings", socket.assigns.current_params))}
  end

  defp catering_result(socket, id, {:error, reason}) do
    message =
      case reason do
        %Ecto.Changeset{} = cs ->
          cond do
            Keyword.has_key?(cs.errors, :check_out_date) ->
              "Nejdřív doplňte datum odjezdu v detailu."

            Keyword.has_key?(cs.errors, :first_meal) or Keyword.has_key?(cs.errors, :last_meal) ->
              "Upravte první a poslední jídlo v detailu rezervace."

            true ->
              "Počet musí být celé nezáporné číslo. Prázdné pole znamená neznámý počet."
          end

        {:invalid_menu, errors} ->
          Enum.join(errors, " ")

        :cancelled ->
          "Zrušené rezervaci nelze měnit stravování."

        _ ->
          "Menu nelze přiřadit. Obnovte seznam a zkontrolujte termín a stravování."
      end

    {:noreply,
     assign(socket, :catering_errors, Map.put(socket.assigns.catering_errors, id, message))}
  end

  attr :booking, :map, required: true
  attr :variants, :list, required: true
  attr :return_to, :string, required: true
  attr :menu, :any, default: nil
  attr :error, :string, default: nil

  defp catering_cells(assigns) do
    suitable = MenuPlanning.suitable_variants(assigns.booking, assigns.variants)
    catered = assigns.booking.meal_plan in ["half_board", "full_board"]
    stale = MenuPlanning.stale?(assigns.menu, assigns.booking)

    selected =
      if assigns.menu && not stale &&
           Enum.any?(suitable, &(&1.id == assigns.menu.menu_variant_id)),
         do: assigns.menu.menu_variant_id,
         else: ""

    assigns =
      assigns
      |> assign(:suitable, suitable)
      |> assign(:catered, catered)
      |> assign(:stale, stale)
      |> assign(:disabled, assigns.booking.status == "cancelled")
      |> assign(
        :catering_form,
        to_form(
          Map.take(assigns.booking, [:meal_plan, :meal_adults, :meal_children])
          |> Map.new(fn {k, v} -> {to_string(k), v || ""} end),
          as: :inline
        )
      )
      |> assign(:menu_form, to_form(%{"variant_id" => selected}, as: :selection))

    ~H"""
    <td class="min-w-0 py-2 align-top text-sm 2xl:px-2 2xl:py-3.5">
      <div class="mb-1 text-xs font-medium text-primary-400 2xl:hidden">Stravování</div>
      <div class="flex min-w-0 items-center gap-1">
        <.form
          for={@catering_form}
          id={"catering-plan-#{@booking.id}"}
          phx-change="update_catering"
          phx-value-id={@booking.id}
          class="min-w-0 flex-1"
        >
          <.input
            field={@catering_form[:meal_plan]}
            id={"catering-plan-input-#{@booking.id}"}
            type="select"
            aria-label="Stravování"
            class="h-9 w-full min-w-0 rounded-md border border-secondary-300 bg-white px-2 text-xs text-primary-500 focus:border-tertiary-500 focus:outline-none focus:ring-1 focus:ring-tertiary-500 disabled:opacity-50"
            disabled={@disabled}
            options={[
              {"Nezadáno", ""},
              {"Bez stravy", "none"},
              {"Polopenze", "half_board"},
              {"Plná penze", "full_board"}
            ]}
          />
        </.form>
        <.link
          navigate={~p"/admin/bookings/#{@booking.id}/edit"}
          title="Upravit podrobnosti stravování"
          aria-label="Upravit podrobnosti stravování"
          class="inline-flex size-6 shrink-0 items-center justify-center rounded text-tertiary-600 hover:bg-tertiary-100 focus-visible:outline-2"
        ><.icon name="hero-adjustments-horizontal" class="size-4" /></.link>
      </div>
      <p :if={@error} id={"catering-error-#{@booking.id}"} role="alert" class="mt-2 text-error">
        {@error}
      </p>
    </td>
    <td class="min-w-0 py-2 align-top text-sm 2xl:px-2 2xl:py-3.5">
      <div class="mb-1 text-xs font-medium text-primary-400 2xl:hidden">Menu</div>
      <div class="flex min-w-0 items-center gap-1">
        <.form
          :if={@catered and is_nil(@menu) and length(@suitable) <= 30}
          for={@menu_form}
          id={"catering-menu-#{@booking.id}"}
          phx-change="assign_menu"
          phx-value-id={@booking.id}
          class="min-w-0 flex-1"
        >
          <.input
            field={@menu_form[:variant_id]}
            id={"catering-menu-input-#{@booking.id}"}
            type="select"
            aria-label="Menu rezervace"
            title={if @menu, do: @menu.variant_name, else: "Vybrat vhodné menu"}
            class="h-9 w-full min-w-0 rounded-md border border-secondary-300 bg-white px-2 text-xs text-primary-500 focus:border-tertiary-500 focus:outline-none focus:ring-1 focus:ring-tertiary-500 disabled:opacity-50"
            disabled={@disabled or @suitable == []}
            prompt={if @suitable == [], do: "Žádné vhodné menu", else: "Vybrat menu"}
            options={Enum.map(@suitable, &{&1.name, &1.id})}
          />
        </.form>
        <span :if={not @catered}>—</span>
        <div :if={@catered and not @disabled} class="flex min-w-0 items-center gap-1">
          <p :if={@menu} class="truncate text-xs" title={MenuPlanning.source_name(@menu)}>
            {MenuPlanning.source_name(@menu)}
          </p>
          <.link
            id={"booking-menu-action-#{@booking.id}"}
            navigate={~p"/admin/bookings/#{@booking.id}/menu?#{%{return_to: @return_to}}"}
            title={if @menu, do: "Upravit menu", else: "Vytvořit menu"}
            aria-label={if @menu, do: "Upravit menu", else: "Vytvořit menu"}
            class="inline-flex size-9 shrink-0 items-center justify-center rounded text-tertiary-700 hover:bg-tertiary-100 focus-visible:outline-2"
          ><.icon name="hero-pencil-square" class="size-4" /></.link>
          <span
            :if={@menu && Enum.any?(@menu.items, & &1.manually_edited)}
            id={"booking-menu-edited-#{@booking.id}"}
            title="Menu obsahuje ruční úpravy"
            aria-label="Menu obsahuje ruční úpravy"
            class="inline-flex shrink-0 text-warning"
          ><.icon name="hero-adjustments-horizontal" class="size-4" /></span>
        </div>
      </div>
      <p
        :if={
          @catered and not is_nil(@menu) and
            MenuPlanning.menu_status(@menu, @booking) not in [nil, "Upravené"]
        }
        id={"catering-stale-#{@booking.id}"}
        class="mt-1 text-xs text-warning"
      >
        {MenuPlanning.menu_status(@menu, @booking)}
      </p>
    </td>
    <td class="min-w-0 py-2 align-top text-sm 2xl:px-2 2xl:py-3.5">
      <.form
        :if={@catered}
        for={@catering_form}
        id={"catering-counts-#{@booking.id}"}
        phx-change="update_catering"
        phx-value-id={@booking.id}
        class={[
          "grid min-w-0 grid-cols-2 gap-2 2xl:items-center 2xl:[&_.fieldset>label]:flex 2xl:[&_.fieldset>label]:items-center 2xl:[&_.fieldset>label]:gap-1 2xl:[&_.label]:mb-0 2xl:[&_.label]:shrink-0"
        ]}
      >
        <.input
          field={@catering_form[:meal_adults]}
          id={"catering-adults-#{@booking.id}"}
          type="number"
          label="Dosp."
          aria-label="Dospělí ke stravování"
          class="h-9 w-full min-w-0 rounded-md border border-secondary-300 bg-white px-1.5 text-sm text-primary-500 focus:border-tertiary-500 focus:outline-none focus:ring-1 focus:ring-tertiary-500 disabled:opacity-50"
          min="0"
          step="1"
          placeholder="?"
          phx-debounce="blur"
          disabled={@disabled}
        />
        <.input
          field={@catering_form[:meal_children]}
          id={"catering-children-#{@booking.id}"}
          type="number"
          label="Děti"
          aria-label="Děti ke stravování"
          class="h-9 w-full min-w-0 rounded-md border border-secondary-300 bg-white px-1.5 text-sm text-primary-500 focus:border-tertiary-500 focus:outline-none focus:ring-1 focus:ring-tertiary-500 disabled:opacity-50"
          min="0"
          step="1"
          placeholder="?"
          phx-debounce="blur"
          disabled={@disabled}
        />
      </.form>
      <p
        :if={@catered and (is_nil(@booking.meal_adults) or is_nil(@booking.meal_children))}
        id={"catering-missing-counts-#{@booking.id}"}
        class="mt-1 flex items-center gap-1 text-xs text-warning"
        title="Doplňte dospělé i děti včetně nul. Do té doby se porce nezapočítávají."
      >
        <.icon name="hero-exclamation-triangle" class="size-3.5 shrink-0" /> Chybí počty
      </p>
      <span :if={not @catered}>—</span>
    </td>
    """
  end
end
