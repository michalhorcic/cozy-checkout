defmodule CozyCheckoutWeb.BookingLive.Menu do
  use CozyCheckoutWeb, :live_view
  alias CozyCheckout.Bookings
  alias CozyCheckout.Meals.{BookingMenu, MenuPlanning}
  import CozyCheckoutWeb.MealComponents

  import CozyCheckoutWeb.KitchenComponents,
    only: [kitchen_header: 1, searchable_picker: 1, freezer_notice: 1]

  @impl true
  def mount(%{"booking_id" => id} = params, _, socket) do
    context = CozyCheckoutWeb.FoodNavigation.context(params)

    back =
      case params["return_to"] && URI.parse(params["return_to"]) do
        %URI{path: "/admin/bookings", host: nil, scheme: nil} -> params["return_to"]
        _ -> CozyCheckoutWeb.FoodNavigation.back_path(context, ~p"/admin/bookings/#{id}")
      end

    {:ok,
     socket
     |> assign(
       booking_id: id,
       request_context: context,
       return_to: back,
       focus_item: params["edit_item"],
       page_title: "Menu pobytu"
     )
     |> load_state()}
  end

  @impl true
  def handle_event("create_custom", _, socket), do: {:noreply, open_editor(socket)}
  def handle_event("adjust_schedule", _, socket), do: {:noreply, open_editor(socket)}

  def handle_event("select_variant", %{"id" => id}, socket) do
    if Enum.any?(socket.assigns.variants, &(&1.id == id)) do
      {:noreply,
       assign(socket,
         selected_variant: id,
         variant_query: nil,
         variant_open: false,
         preview: nil,
         selection_form: to_form(%{"variant_id" => id}, as: :selection)
       )}
    else
      {:noreply, socket}
    end
  end

  def handle_event("search_variants", %{"variant_search" => %{"0" => query}}, socket),
    do: {:noreply, assign(socket, variant_query: query, variant_open: true)}

  def handle_event("open_variant_search", _, socket),
    do: {:noreply, assign(socket, :variant_open, true)}

  def handle_event("close_variant_search", _, socket),
    do: {:noreply, assign(socket, :variant_open, false)}

  def handle_event("preview", %{"selection" => %{"variant_id" => id}}, socket) do
    case Enum.any?(socket.assigns.variants, &(&1.id == id)) &&
           MenuPlanning.preview(socket.assigns.booking_id, id) do
      {:ok, preview} ->
        {:noreply, assign(socket, preview: preview, selected_variant: id)}

      _ ->
        {:noreply,
         put_flash(socket, :error, "Vyberte dostupnou variantu menu. Seznam byl obnoven.")
         |> load_state()}
    end
  end

  def handle_event("apply", _, %{assigns: %{preview: nil}} = socket), do: {:noreply, socket}

  def handle_event("apply", _, socket) do
    preview = socket.assigns.preview

    case MenuPlanning.apply_variant(
           socket.assigns.booking_id,
           preview.variant.id,
           preview.token,
           preview.removed != []
         ) do
      {:ok, _} ->
        {:noreply, socket |> load_state() |> put_flash(:success, "Menu přiřazeno.")}

      {:error, :stale_preview} ->
        {:noreply,
         socket
         |> load_state()
         |> put_flash(:error, "Podklady se od náhledu změnily. Vytvořte nový náhled.")}

      _ ->
        {:noreply,
         socket |> load_state() |> put_flash(:error, "Menu nelze použít. Zkontrolujte náhled.")}
    end
  end

  def handle_event("allow_replacement", %{"id" => id}, socket) do
    item = if socket.assigns.menu, do: Enum.find(socket.assigns.menu.items, &(&1.id == id))

    result =
      if item,
        do:
          MenuPlanning.allow_item_replacement(
            socket.assigns.booking_id,
            id,
            MenuPlanning.item_version(item)
          )

    case result do
      {:ok, _} -> {:noreply, socket |> load_state() |> put_flash(:success, "Přepsání povoleno.")}
      _ -> {:noreply, put_flash(socket, :error, "Jídlo se mezitím změnilo. Obnovte menu.")}
    end
  end

  @impl true
  def handle_info({:menu_saved, _}, socket),
    do: {:noreply, socket |> load_state() |> put_flash(:success, "Menu uloženo.")}

  defp open_editor(socket) do
    case MenuPlanning.booking_draft(socket.assigns.booking_id) do
      {:ok, proposal} -> assign(socket, proposal: proposal, editing: true)
      _ -> put_flash(socket, :error, "Doplňte termín a stravování rezervace.")
    end
  end

  defp load_state(socket) do
    booking = Bookings.get_booking!(socket.assigns.booking_id)
    menu = MenuPlanning.get_booking_menu(booking.id)
    variants = MenuPlanning.suitable_variants(booking, MenuPlanning.list_variants())
    stale = MenuPlanning.stale?(menu, booking)

    requested = socket.assigns.request_context["variant"]

    selected =
      cond do
        requested && Enum.any?(variants, &(&1.id == requested)) -> requested
        menu && Enum.any?(variants, &(&1.id == menu.menu_variant_id)) -> menu.menu_variant_id
        true -> ""
      end

    proposal =
      case MenuPlanning.booking_draft(booking.id) do
        {:ok, proposal} -> proposal
        _ -> nil
      end

    socket
    |> assign(
      freezer:
        CozyCheckout.Kitchen.Freezer.presentation(
          if menu && not stale && booking.status != "cancelled", do: menu.items, else: []
        ),
      booking: booking,
      menu: menu,
      stale_menu: stale,
      variants: variants,
      proposal: proposal,
      editing: menu != nil and not stale and proposal != nil,
      editor_record: menu || %BookingMenu{items: []},
      selected_variant: selected,
      variant_query: nil,
      variant_open: false,
      preview: nil,
      variant_options: Enum.map(variants, &%{id: &1.id, name: &1.name}),
      selection_form: to_form(%{"variant_id" => selected}, as: :selection),
      food_context:
        CozyCheckoutWeb.FoodNavigation.for_booking(booking)
        |> Map.merge(socket.assigns.request_context)
    )
  end
end
