defmodule CozyCheckoutWeb.MailBookingLive do
  use CozyCheckoutWeb, :live_view
  alias CozyCheckout.Correspondence.BookingCreations

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    case BookingCreations.open(token) do
      {:ok, origin} ->
        if booking = BookingCreations.completed(origin) do
          {:ok, push_navigate(socket, to: ~p"/admin/bookings/#{booking.id}?communication=true")}
        else
          {:ok,
           assign(socket,
             page_title: "Rezervace z pošty",
             origin: origin,
             sources: BookingCreations.page(origin),
             selected_ids: BookingCreations.default_selection(origin),
             booking: %CozyCheckout.Bookings.Booking{}
           )}
        end

      _ ->
        {:ok,
         socket
         |> put_flash(:error, "Odkaz už není platný. Otevřete jej znovu z pošty.")
         |> push_navigate(to: ~p"/admin/correspondence")}
    end
  end

  @impl true
  def handle_info({:guest_prepared, attrs}, socket) do
    send_update(CozyCheckoutWeb.BookingLive.FormComponent, id: :mail_new, guest_prepared: attrs)
    {:noreply, socket}
  end

  def handle_info({CozyCheckoutWeb.BookingLive.FormComponent, {:saved, _}}, socket),
    do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div :if={assigns[:origin]} class="max-w-3xl mx-auto">
        <.link navigate={~p"/admin/correspondence?scope=all"} class="btn btn-sm mb-3">Zpět do pošty</.link>
        <.live_component
          module={CozyCheckoutWeb.BookingLive.FormComponent}
          id={:mail_new}
          title="Nová rezervace z pošty"
          booking={@booking}
          action={:new}
          mail_origin={@origin}
          mail_sources={@sources}
          mail_selected_ids={@selected_ids}
          mail_contact={BookingCreations.contact(@sources.entries)}
          patch={~p"/admin/correspondence?scope=all"}
        />
      </div>
    </Layouts.app>
    """
  end
end
