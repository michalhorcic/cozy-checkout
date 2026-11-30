defmodule CozyCheckoutWeb.BookingLive.InvoiceComponent do
  use CozyCheckoutWeb, :live_component
  alias CozyCheckout.Billing.Presentation

  def update(assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign(
       :summary,
       CozyCheckout.Billing.BookingSummary.for_bookings([assigns.booking.id])[assigns.booking.id]
     )}
  end

  def render(assigns) do
    ~H"""
    <section
      id="booking-billing-summary"
      class="order-3 min-w-0 bg-white shadow rounded-lg p-4 space-y-3 lg:order-none"
    >
      <div class="flex items-center gap-1">
        <h2 class="min-w-0 text-lg font-bold text-primary-500">Kalkulace a fakturace pobytu</h2>

        <CozyCheckoutWeb.BillingComponents.abra_balance_freshness
          :if={@summary.state != "personal" and @summary.abra_checked_at}
          checked_at={@summary.abra_checked_at}
          error={@summary.abra_error}
        />
      </div>
      <p :if={@summary.state == "personal"} id="booking-personal">
        Soukromý pobyt · bez finanční evidence
      </p>
      <div :if={@summary.state != "personal"} class="space-y-2 text-sm">
        <p>{CozyCheckout.Billing.BookingSummary.label(@summary.payment_state)}</p>
        <p>
          {@summary.account_count - @summary.final_count} plátci čekají na fakturu · {@summary.paid_count}/{@summary.final_count} faktur uhrazeno
        </p>
        <p :if={@summary.outstanding}>
          {Presentation.balance_label(@summary.outstanding)}: {Presentation.balance_amount(
            @summary.outstanding
          )}
        </p>

        <p :if={is_nil(@booking.allocation_completed_at)}>Rozdělení zatím není dokončeno.</p>
      </div>
      <.link
        navigate={~p"/admin/bookings/#{@booking.id}/billing"}
        class="btn btn-primary h-auto min-h-10 py-2 text-center whitespace-normal"
      >Otevřít kalkulaci, doklady a platby</.link>
    </section>
    """
  end
end
