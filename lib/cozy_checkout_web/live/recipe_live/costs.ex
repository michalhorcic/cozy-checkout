defmodule CozyCheckoutWeb.RecipeLive.Costs do
  use CozyCheckoutWeb, :live_view
  alias CozyCheckout.{KitchenCosts, Recipes}
  alias CozyCheckoutWeb.FoodNavigation
  import CozyCheckoutWeb.KitchenComponents
  import CozyCheckoutWeb.KitchenCostsLive.Helpers, only: [money: 1, number: 1, source: 1]

  @impl true
  def mount(_, _, socket), do: {:ok, socket}

  @impl true
  def handle_params(%{"id" => id} = params, _, socket) do
    recipe = Recipes.get_recipe!(id)

    {:noreply,
     socket
     |> assign(:page_title, "Nákladovost · #{recipe.name}")
     |> assign(:recipe, recipe)
     |> assign(:food_context, FoodNavigation.context(params))
     |> assign(:drafts, %{})
     |> assign(:errors, %{})
     |> load_costs()}
  end

  @impl true
  def handle_event("edit_estimate", %{"price" => attrs}, socket) do
    id = attrs["ingredient_id"]

    if Enum.any?(socket.assigns.missing, &(&1.id == id)) do
      {:noreply,
       socket
       |> assign(:drafts, Map.put(socket.assigns.drafts, id, attrs["unit_price"] || ""))
       |> assign(:errors, Map.delete(socket.assigns.errors, id))}
    else
      {:noreply, socket}
    end
  end

  def handle_event("save_estimate", %{"price" => attrs}, socket) do
    id = attrs["ingredient_id"]
    row = Enum.find(socket.assigns.missing, &(&1.id == id))

    if row do
      value = attrs["unit_price"] || ""

      case KitchenCosts.create_manual_price(%{
             "ingredient_id" => row.id,
             "unit_price" => String.replace(value, ",", "."),
             "valid_from" => Date.utc_today(),
             "note" => "Odhad z nákladovosti receptu: #{socket.assigns.recipe.name}"
           }) do
        {:ok, _} ->
          {:noreply,
           socket
           |> assign(:drafts, Map.delete(socket.assigns.drafts, id))
           |> assign(:errors, Map.delete(socket.assigns.errors, id))
           |> load_costs()
           |> put_flash(:success, "Odhad pro #{row.ingredient.name} uložen do ceníku.")}

        {:error, _} ->
          {:noreply,
           socket
           |> assign(:drafts, Map.put(socket.assigns.drafts, id, value))
           |> assign(
             :errors,
             Map.put(
               socket.assigns.errors,
               id,
               "Zadejte cenu větší než 0. Pokud už byl dnešní odhad uložen jinde, obnovte stránku."
             )
           )}
      end
    else
      {:noreply, put_flash(socket, :error, "Tato surovina nepatří mezi chybějící ceny receptu.")}
    end
  end

  defp load_costs(socket) do
    settings = Recipes.settings()
    today = Date.utc_today()
    hot = KitchenCosts.recipe_cost(socket.assigns.recipe, today, settings.hot_child_factor)

    breakfast =
      KitchenCosts.recipe_cost(socket.assigns.recipe, today, settings.breakfast_child_factor)

    {missing, priced} = Enum.split_with(hot.adult.quantities, &is_nil(&1.cost))

    priced =
      Enum.sort(priced, fn a, b -> Decimal.compare(a.cost, b.cost) != :lt end)

    socket
    |> assign(:date, today)
    |> assign(:adult, hot.adult)
    |> assign(:children, [{"Teplé jídlo", hot.child}, {"Snídaně", breakfast.child}])
    |> assign(:priced, priced)
    |> assign(:missing, missing)
    |> assign(:issues, Enum.uniq(hot.adult.issues -- Enum.flat_map(missing, & &1.price.warnings)))
  end

  defp share(cost, total) do
    if Decimal.equal?(total, 0),
      do: "—",
      else:
        CozyCheckoutWeb.CurrencyHelper.format_number(
          cost |> Decimal.mult(100) |> Decimal.div(total),
          precision: 1
        ) <> " %"
  end
end
