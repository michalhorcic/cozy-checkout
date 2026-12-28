defmodule CozyCheckoutWeb.ShoppingLive.Index do
  use CozyCheckoutWeb, :live_view
  alias CozyCheckout.{Recipes, Repo}
  alias CozyCheckout.Kitchen.ShoppingList
  alias CozyCheckout.Recipes.Recipe
  import CozyCheckoutWeb.KitchenComponents

  @impl true
  def mount(params, _, socket) do
    excluded =
      if socket.assigns.live_action == :print,
        do: decode_exclusions(params["excluded"]),
        else: []

    {:ok,
     socket
     |> assign(:creation_token, Ecto.UUID.generate())
     |> assign(:excluded_recipes, excluded)
     |> assign(:search, "")
     |> assign(:category, "")
     |> assign(:mode, "")
     |> assign(:edit_ingredient, nil)
     |> assign(:range_error, nil)}
  end

  @impl true
  def handle_params(params, _, socket) do
    socket = assign(socket, :food_context, CozyCheckoutWeb.FoodNavigation.context(params))
    {first, last} = default_weekend()
    first = params["from"] || Date.to_iso8601(first)
    last = params["to"] || Date.to_iso8601(last)
    booking_id = params["booking"] || ""
    variant_id = params["variant"] || ""

    selection = %{
      "from" => first,
      "to" => last,
      "booking" => booking_id,
      "variant" => variant_id,
      "adults" => params["adults"] || "1",
      "children" => params["children"] || "0"
    }

    socket =
      socket
      |> assign(:variant_id, variant_id)
      |> assign(:page_title, "Nákup pro kuchyň")
      |> assign(
        :print_unchecked,
        socket.assigns.live_action == :print && params["unchecked"] == "true"
      )
      |> assign(:checked_items, decode_checks(params["checked"]))
      |> assign(:search, Map.get(params, "search", socket.assigns.search))
      |> assign(:category, Map.get(params, "category", socket.assigns.category))
      |> assign(:mode, Map.get(params, "mode", socket.assigns.mode))
      |> assign(
        :range_form,
        to_form(selection, as: :range)
      )
      |> assign(:expanded, MapSet.new())
      |> assign(:edit_ingredient, nil)

    case ShoppingList.from_params(selection) do
      {:ok, result} ->
        {:noreply, assign_result(socket, result, booking_id)}

      {:error, error} ->
        {:noreply,
         socket
         |> assign(:range_error, error_message(error))
         |> assign(:result, nil)
         |> assign(:booking_options, [{"Všechny skupiny", ""}])
         |> assign(:visible_count, 0)
         |> stream(:rows, [], reset: true)}
    end
  end

  @impl true
  def handle_event("apply_range", %{"range" => p}, socket) do
    case ShoppingList.from_params(p) do
      {:ok, _} ->
        {:noreply, push_patch(socket, to: shopping_path(socket.assigns.live_action, p))}

      {:error, error} ->
        {:noreply,
         socket
         |> assign(:range_error, error_message(error))
         |> assign(:range_form, to_form(p, as: :range))
         |> assign(:result, nil)}
    end
  end

  def handle_event("save_list", _, %{assigns: %{variant_id: id}} = socket) when id != "",
    do: {:noreply, socket}

  def handle_event("save_list", _, %{assigns: %{result: nil}} = socket), do: {:noreply, socket}

  def handle_event("save_list", %{"checks" => checks} = params, socket) when is_map(checks) do
    alias CozyCheckout.Kitchen.ShoppingLists
    a = socket.assigns

    token =
      case Ecto.UUID.cast(params["creation_token"]) do
        {:ok, token} -> token
        _ -> a.creation_token
      end

    case ShoppingLists.create(
           a.result,
           a.booking_id,
           a.excluded_recipes,
           checks,
           token,
           ShoppingLists.signature(a.result)
         ) do
      {:ok, list} ->
        {:noreply, push_navigate(socket, to: ~p"/admin/kitchen-shopping/lists/#{list.id}")}

      {:error, :changed_sources} ->
        p = a.range_form.params

        socket =
          case ShoppingList.from_params(p) do
            {:ok, result} -> assign_result(socket, result, p["booking"])
            _ -> socket
          end

        {:noreply,
         put_flash(socket, :error, "Podklady se změnily. Zkontrolujte seznam a uložte ho znovu.")}

      _ ->
        {:noreply, put_flash(socket, :error, "Seznam se nepodařilo uložit. Zkuste to znovu.")}
    end
  end

  def handle_event("filter", %{"filter" => p}, socket) do
    filters = %{search: p["search"] || "", category: p["category"] || "", mode: p["mode"] || ""}

    # WebKit emits change again when the search field loses focus. Resetting
    # unchanged stream rows between mousedown and mouseup cancels the click.
    if Enum.all?(filters, fn {key, value} -> socket.assigns[key] == value end) do
      {:noreply, socket}
    else
      {:noreply, socket |> assign(filters) |> filter_rows()}
    end
  end

  def handle_event("restore_excluded_recipes", %{"ids" => ids}, socket) when is_list(ids) do
    {:noreply, update_exclusions(socket, Enum.filter(ids, &is_binary/1))}
  end

  def handle_event("clear_excluded_recipes", _, socket) do
    {:noreply,
     socket
     |> update_exclusions([])
     |> push_event("shopping-exclusions-saved", %{ids: []})}
  end

  def handle_event("toggle_recipe", %{"id" => id}, socket) do
    ids = socket.assigns.excluded_recipes
    ids = if id in ids, do: List.delete(ids, id), else: [id | ids]

    {:noreply,
     socket
     |> update_exclusions(ids)
     |> push_event("shopping-exclusions-saved", %{ids: ids})}
  end

  def handle_event("toggle_sources", %{"id" => id}, socket) do
    row = Enum.find(socket.assigns.result.rows, &(&1.id == id))

    if row && MapSet.member?(socket.assigns.visible_ids, id) do
      expanded =
        if MapSet.member?(socket.assigns.expanded, id),
          do: MapSet.delete(socket.assigns.expanded, id),
          else: MapSet.put(socket.assigns.expanded, id)

      row =
        row
        |> Map.put(:expanded, MapSet.member?(expanded, id))
        |> Map.put(:category_start, MapSet.member?(socket.assigns.category_starts, id))

      {:noreply, socket |> assign(:expanded, expanded) |> stream_insert(:rows, row)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("refresh", _, socket) do
    p = socket.assigns.range_form.params

    case ShoppingList.from_params(p) do
      {:ok, result} ->
        {:noreply, assign_result(socket, result, p["booking"])}

      {:error, error} ->
        {:noreply, socket |> assign(:range_error, error_message(error)) |> assign(:result, nil)}
    end
  end

  def handle_event("edit_purchase", %{"id" => id}, socket) do
    case Enum.find(socket.assigns.result.rows, &(&1.id == id)) do
      nil ->
        {:noreply, socket}

      row ->
        ingredient = Recipes.get_ingredient!(row.id)

        {:noreply,
         socket
         |> assign(:edit_ingredient, ingredient)
         |> assign(
           :purchase_form,
           to_form(CozyCheckout.Recipes.Ingredient.changeset(ingredient, %{}))
         )}
    end
  end

  def handle_event("close_purchase", _, socket),
    do: {:noreply, assign(socket, :edit_ingredient, nil)}

  def handle_event("save_purchase", %{"ingredient" => attrs}, socket) do
    case Recipes.update_ingredient(
           socket.assigns.edit_ingredient,
           Map.take(attrs, ["purchase_mode", "package_size"])
         ) do
      {:ok, _} ->
        p = socket.assigns.range_form.params

        case ShoppingList.from_params(p) do
          {:ok, result} ->
            {:noreply,
             socket
             |> assign(:edit_ingredient, nil)
             |> assign_result(result, p["booking"])
             |> put_flash(:success, "Nákupní nastavení uloženo.")}

          {:error, error} ->
            {:noreply,
             socket
             |> assign(:edit_ingredient, nil)
             |> assign(:range_error, error_message(error))
             |> assign(:result, nil)}
        end

      {:error, %Ecto.Changeset{} = cs} ->
        {:noreply, assign(socket, :purchase_form, to_form(cs))}

      _ ->
        {:noreply, put_flash(socket, :error, "Nastavení se mezitím změnilo. Otevřete ho znovu.")}
    end
  end

  defp update_exclusions(socket, ids) do
    socket = assign(socket, :excluded_recipes, ids)

    if socket.assigns.result do
      assign_result(socket, socket.assigns.unfiltered_result, socket.assigns.booking_id)
    else
      socket
    end
  end

  defp assign_result(socket, result, booking_id) do
    recipes = result.meal_services |> Enum.flat_map(& &1.recipes) |> Enum.uniq_by(& &1.id)

    socket =
      socket
      |> assign(:unfiltered_result, result)
      |> assign(:recipe_options, Enum.sort_by(recipes, &Recipes.normalize(&1.name)))

    result = ShoppingList.exclude_recipes(result, socket.assigns.excluded_recipes)

    options = [
      {"Všechny skupiny", ""}
      | Enum.map(result.booking_options, fn b ->
          {"#{b.guest.name} · #{ShoppingList.date_label(b.check_in_date)}", b.id}
        end)
    ]

    socket
    |> assign(
      :food_context,
      CozyCheckoutWeb.FoodNavigation.context(%{
        "from" => if(result.start_date, do: Date.to_iso8601(result.start_date)),
        "to" => if(result.end_date, do: Date.to_iso8601(result.end_date)),
        "booking" => booking_id,
        "variant" => socket.assigns.variant_id,
        "adults" => socket.assigns.range_form.params["adults"],
        "children" => socket.assigns.range_form.params["children"]
      })
    )
    |> assign(
      :freezer,
      CozyCheckout.Kitchen.Freezer.presentation(
        if(socket.assigns.variant_id == "",
          do: Enum.map(result.meal_services, & &1.item),
          else: []
        )
      )
    )
    |> assign(:result, result)
    |> assign(:range_error, nil)
    |> assign(:booking_id, booking_id || "")
    |> assign(:booking_options, options)
    |> assign(:categories, result.rows |> Enum.map(& &1.ingredient.category.name) |> Enum.uniq())
    |> assign(:signatures, Map.new(result.rows, &{&1.id, &1.fingerprint}) |> Jason.encode!())
    |> assign(
      :checklist_scope,
      "#{result.start_date}:#{result.end_date}:#{booking_id}:#{socket.assigns.variant_id}:#{Map.get(result, :adults)}:#{Map.get(result, :children)}"
    )
    |> assign(:buffet_recipe, Repo.get_by(Recipe, source_key: "kitchen:breakfast-buffet:v1"))
    |> filter_rows()
  end

  defp filter_rows(socket) do
    rows = ShoppingList.visible_rows(socket.assigns.result, socket.assigns)

    rows = Enum.map(rows, &Map.put(&1, :expanded, MapSet.member?(socket.assigns.expanded, &1.id)))

    socket
    |> assign(:visible_ids, MapSet.new(rows, & &1.id))
    |> assign(:category_starts, rows |> Enum.filter(& &1.category_start) |> MapSet.new(& &1.id))
    |> assign(:visible_count, length(rows))
    |> assign(
      :filter_form,
      to_form(
        %{
          "search" => socket.assigns.search,
          "category" => socket.assigns.category,
          "mode" => socket.assigns.mode
        },
        as: :filter
      )
    )
    |> stream(:rows, rows, reset: true)
  end

  defp decode_checks(value) when is_binary(value) do
    case Jason.decode(value) do
      {:ok, checks} when is_map(checks) -> checks
      _ -> %{}
    end
  end

  defp decode_checks(_), do: %{}

  defp decode_exclusions(value) when is_binary(value) do
    case Jason.decode(value) do
      {:ok, ids} when is_list(ids) -> Enum.filter(ids, &is_binary/1)
      _ -> []
    end
  end

  defp decode_exclusions(_), do: []

  defp shopping_path(action, p, filters \\ %{}) do
    params =
      Map.merge(
        Map.take(p, ["from", "to", "booking", "variant", "adults", "children"]),
        Map.reject(filters, fn {_key, value} -> value == "" end)
      )

    case action do
      :pdf -> ~p"/admin/kitchen-shopping/pdf?#{params}"
      :print -> ~p"/admin/kitchen-shopping/print?#{params}"
      _ -> ~p"/admin/kitchen-shopping?#{params}"
    end
  end

  defp default_weekend do
    today = Date.utc_today()
    monday = Date.add(today, 1 - Date.day_of_week(today))
    {Date.add(monday, 4), Date.add(monday, 6)}
  end

  defp error_message(:invalid_variant),
    do:
      "Menu není dostupné nebo počty nejsou platné. Zadejte nezáporné celé počty a alespoň jednu osobu."

  defp error_message(:booking_unavailable),
    do: "Vybraná rezervace v období není dostupná. Vyberte jinou skupinu nebo všechny skupiny."

  defp error_message(_),
    do: "Zvolte platné období: od prvního do posledního dne, nejvýše 366 dnů."

  defp quantity(value, unit), do: Recipes.format_quantity(value, unit)

  defp number(value),
    do: value |> Decimal.normalize() |> Decimal.to_string(:normal) |> String.replace(".", ",")

  defp menu_item_path(item, ""), do: ~p"/admin/recipes/menu/booking/#{item.id}"
  defp menu_item_path(item, _variant), do: ~p"/admin/recipes/menu/variant/#{item.id}"

  defp recipe_path(source, range) do
    ~p"/admin/recipes/#{source.recipe.id}?#{Map.merge(CozyCheckoutWeb.FoodNavigation.context(range), %{"origin" => "shopping", "adults" => source.adults, "children" => source.children, "percent" => Decimal.to_string(Decimal.mult(source.factor, 100), :normal)})}"
  end
end
