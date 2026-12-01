defmodule CozyCheckoutWeb.RecipeLive.Categories do
  use CozyCheckoutWeb, :live_view
  alias CozyCheckout.Recipes
  alias CozyCheckout.Recipes.IngredientCategory
  import CozyCheckoutWeb.KitchenComponents

  @impl true
  def mount(_, _, socket), do: {:ok, assign(socket, :food_context, %{})}

  @impl true
  def handle_params(params, _, socket) do
    category =
      case socket.assigns.live_action do
        :new -> %IngredientCategory{}
        :edit -> Recipes.get_ingredient_category!(params["id"])
        _ -> nil
      end

    {:noreply,
     socket
     |> load()
     |> assign(:category, category)
     |> assign(:form, if(category, do: to_form(IngredientCategory.changeset(category, %{}))))}
  end

  defp load(socket) do
    socket
    |> assign(:page_title, "Kategorie surovin")
    |> assign(:categories, Recipes.list_ingredient_categories(true))
    |> assign(:counts, Recipes.ingredient_category_counts())
  end

  @impl true
  def handle_event("validate", %{"ingredient_category" => attrs}, socket),
    do:
      {:noreply,
       assign(
         socket,
         :form,
         to_form(IngredientCategory.changeset(socket.assigns.category, attrs), action: :validate)
       )}

  def handle_event("save", %{"ingredient_category" => attrs}, socket) do
    result =
      if socket.assigns.category.id,
        do: Recipes.update_ingredient_category(socket.assigns.category, attrs),
        else: Recipes.create_ingredient_category(attrs)

    case result do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:success, "Kategorie uložena")
         |> push_patch(to: ~p"/admin/ingredient-categories")}

      {:error, %Ecto.Changeset{} = cs} ->
        {:noreply, assign(socket, :form, to_form(cs))}

      {:error, :stale} ->
        {:noreply, put_flash(socket, :error, "Kategorie se mezitím změnila. Znovu ji otevřete.")}
    end
  end

  def handle_event(event, %{"id" => id}, socket) when event in ["archive", "restore"] do
    # Use the displayed version so a stale action cannot overwrite another administrator.
    category = Enum.find(socket.assigns.categories, &(&1.id == id))

    result =
      if category do
        if event == "archive",
          do: Recipes.archive_ingredient_category(category),
          else: Recipes.restore_ingredient_category(category)
      else
        {:error, :stale}
      end

    case result do
      {:ok, _} ->
        {:noreply, socket |> load() |> put_flash(:success, "Kategorie aktualizována")}

      {:error, :in_use} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Nejprve přesuňte všechny suroviny do jiné kategorie (včetně archivovaných)."
         )}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Kategorie se mezitím změnila. Obnovte stránku.")}
    end
  end
end
