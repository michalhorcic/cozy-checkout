defmodule CozyCheckoutWeb.ShoppingListsLive.Index do
  use CozyCheckoutWeb, :live_view
  alias CozyCheckout.Kitchen.ShoppingLists
  import CozyCheckoutWeb.KitchenComponents

  def mount(_, _, socket) do
    {:ok,
     assign(socket,
       page_title: "Uložené seznamy",
       search: "",
       archived: false,
       lists: ShoppingLists.list()
     )}
  end

  def handle_event("filter", params, socket) do
    archived = params["archived"] == "true"
    search = params["search"] || ""

    {:noreply,
     assign(socket,
       search: search,
       archived: archived,
       lists: ShoppingLists.list(archived, search)
     )}
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} food_section={:shopping} show_header={false}>
      <.kitchen_header title="Uložené seznamy">
        <:actions>
          <.link navigate={~p"/admin/kitchen-shopping"} class="btn btn-ghost">Aktuální výpočet</.link>
        </:actions>
      </.kitchen_header>
      <form
        id="saved-shopping-lists-filter"
        phx-change="filter"
        class="mb-4 flex flex-wrap items-center gap-3"
      >
        <.input
          name="search"
          value={@search}
          type="search"
          placeholder="Hledat seznam…"
          phx-debounce="200"
        />
        <label class="flex gap-2"><input
          type="checkbox"
          name="archived"
          value="true"
          checked={@archived}
        />Archivované</label>
      </form>
      <p :if={@lists == []} class="p-4">Žádné uložené seznamy.</p>
      <.link
        :for={{list, remaining} <- @lists}
        navigate={~p"/admin/kitchen-shopping/lists/#{list.id}"}
        class="mb-3 block rounded-lg border border-secondary-200 bg-white p-4"
      >
        <strong>{list.name}</strong>
        <p class="mt-1 text-sm">{list.start_date} – {list.end_date} · K nákupu: {remaining}</p>
      </.link>
    </Layouts.app>
    """
  end
end
