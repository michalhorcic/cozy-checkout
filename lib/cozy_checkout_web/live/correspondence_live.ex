defmodule CozyCheckoutWeb.CorrespondenceLive do
  use CozyCheckoutWeb, :live_view

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, assign(socket, :page_title, "Nepřiřazené zprávy")}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <h1 class="text-2xl font-bold">Nepřiřazené zprávy</h1>
      <.link navigate={~p"/admin/bookings"} class="link">Rezervace</.link>
      <.live_component
        module={CozyCheckoutWeb.CorrespondenceComponent}
        id="unassigned-messages"
        booking_id={nil}
      />
    </Layouts.app>
    """
  end
end
