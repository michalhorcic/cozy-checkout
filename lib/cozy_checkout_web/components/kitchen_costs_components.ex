defmodule CozyCheckoutWeb.KitchenCostsComponents do
  @moduledoc "Shared navigation for receipt imports, ingredient prices and cost reports."
  use CozyCheckoutWeb, :html
  import CozyCheckoutWeb.BillingComponents, only: [billing_info: 1]

  attr :active, :atom, required: true, values: [:history, :upload, :prices, :reports]

  def costs_header(assigns) do
    assigns =
      assign(assigns, :tabs, [
        {:history, "Podklady a historie", ~p"/admin/kitchen-costs"},
        {:upload, "Načíst ceny z účtenky", ~p"/admin/kitchen-costs/new"},
        {:prices, "Ceny a ruční odhady", ~p"/admin/kitchen-costs/prices"},
        {:reports, "Reporty nákladů", ~p"/admin/kitchen-costs/reports"}
      ])

    ~H"""
    <header class="space-y-4">
      <div class="flex items-center gap-2">
        <h1 class="text-2xl font-bold">Nákupy a ceny surovin</h1>
        <.billing_info id="kitchen-costs-info" label="O kalkulovaných nákladech">
          Kalkulované náklady na suroviny včetně DPH. Nezahrnují práci, energie ani skladové výdeje.
        </.billing_info>
      </div>
      <nav
        id="kitchen-costs-navigation"
        aria-label="Nákupy a ceny"
        class="grid grid-cols-2 gap-1 rounded-xl border border-secondary-200 bg-white p-1 sm:flex sm:flex-wrap"
      >
        <.link
          :for={{key, label, path} <- @tabs}
          navigate={path}
          aria-current={if @active == key, do: "page"}
          class={[
            "flex min-h-11 items-center justify-center rounded-lg px-3 py-2 text-center text-sm transition focus-visible:outline-2 focus-visible:outline-tertiary-500",
            if(@active == key,
              do: "bg-tertiary-100 font-semibold text-tertiary-800",
              else: "text-primary-500 hover:bg-secondary-50"
            )
          ]}
        >
          {label}
        </.link>
      </nav>
    </header>
    """
  end
end
