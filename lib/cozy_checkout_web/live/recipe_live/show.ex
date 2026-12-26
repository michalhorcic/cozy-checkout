defmodule CozyCheckoutWeb.RecipeLive.Show do
  use CozyCheckoutWeb, :live_view
  alias CozyCheckout.Recipes
  alias CozyCheckout.Recipes.Consumption
  import CozyCheckoutWeb.KitchenComponents
  import CozyCheckoutWeb.RecipePrintComponents
  @impl true
  def mount(_, _, socket), do: {:ok, socket}
  @impl true
  def handle_params(%{"id" => id} = params, _, socket) do
    socket = assign(socket, :food_context, CozyCheckoutWeb.FoodNavigation.context(params))

    recipe =
      Recipes.get_recipe!(id)
      |> Recipes.procedures()
      |> CozyCheckout.Repo.preload([:variant_of, :recommended_side])

    factor = Recipes.settings().hot_child_factor

    defaults = %{
      "adults" => to_string(max(Decimal.to_integer(recipe.base_servings), 1)),
      "children" => "0",
      "percent" => Decimal.to_string(Decimal.mult(factor, 100), :normal)
    }

    values = Map.merge(defaults, Map.take(params, ["adults", "children", "percent"]))

    {values, adults, children, factor} =
      case Consumption.parse_portions(values) do
        {:ok, a, c, f} -> {values, a, c, f}
        _ -> {defaults, String.to_integer(defaults["adults"]), 0, factor}
      end

    {:noreply,
     socket
     |> assign(:back, CozyCheckoutWeb.FoodNavigation.back_path(params, "/admin/recipes"))
     |> assign(:back_label, CozyCheckoutWeb.FoodNavigation.back_label(params, "Zpět na recepty"))
     |> assign(:page_title, recipe.name)
     |> assign(:recipe, recipe)
     |> assign(:print_notes, CozyCheckout.Recipes.Print.notes_for_print(recipe.notes))
     |> assign(:timings, Map.new(recipe.methods, &{&1.id, Recipes.method_timing(&1)}))
     |> assign(:error, nil)
     |> assign(
       :calculator,
       to_form(
         values,
         as: :calculator
       )
     )
     |> assign(:result, Consumption.calculate([recipe], adults, children, factor))}
  end

  @impl true
  def handle_event("calculate", %{"calculator" => params}, socket) do
    with {:ok, adults, children, factor} <- Consumption.parse_portions(params) do
      {:noreply,
       socket
       |> assign(:error, nil)
       |> assign(:calculator, to_form(params, as: :calculator))
       |> assign(
         :result,
         Consumption.calculate(
           [socket.assigns.recipe],
           adults,
           children,
           factor
         )
       )}
    else
      _ ->
        {:noreply,
         assign(
           socket,
           :error,
           "Zadejte celé nezáporné počty osob a velikost dětské porce od 0 do 100 %."
         )}
    end
  end
end
