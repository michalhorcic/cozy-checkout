defmodule CozyCheckoutWeb.ShoppingListsLive.Show do
  use CozyCheckoutWeb, :live_view
  alias CozyCheckout.Recipes
  alias CozyCheckout.Kitchen.ShoppingLists
  import CozyCheckoutWeb.KitchenComponents

  def mount(%{"id" => id}, _, socket) do
    case ShoppingLists.get(id) do
      {:ok, list} ->
        {:ok,
         assign(socket,
           list: list,
           page_title: list.name,
           rename_name: list.name,
           search: "",
           view: "pending",
           editor: nil,
           form: nil,
           error: nil,
           picker_open: false,
           query: nil,
           ingredients: [],
           creating: false,
           conflict: false,
           duplicate: nil,
           last_removed: nil
         )}

      _ ->
        {:ok,
         socket
         |> put_flash(:error, "Seznam není dostupný.")
         |> push_navigate(to: ~p"/admin/kitchen-shopping/lists")}
    end
  end

  def handle_event("filter", p, socket),
    do: {:noreply, assign(socket, search: p["search"] || "", view: p["view"] || "pending")}

  def handle_event("edit", %{"id" => id}, socket) do
    case find(socket, id) do
      nil -> {:noreply, socket}
      item -> {:noreply, edit(socket, item)}
    end
  end

  def handle_event("add", _, socket) do
    {:noreply,
     assign(socket,
       editor: :new,
       ingredients: Recipes.list_ingredients("", true),
       creating: false,
       form:
         to_form(%{"ingredient_id" => "", "quantity" => "", "unit" => "kg", "notes" => ""},
           as: :item
         ),
       error: nil,
       query: nil,
       picker_open: true,
       conflict: false,
       duplicate: nil
     )}
  end

  def handle_event("cancel", _, socket), do: {:noreply, assign(socket, editor: nil, error: nil)}

  def handle_event("draft", %{"item" => p}, socket) do
    p =
      if socket.assigns.creating && p["base_unit"] != socket.assigns.form.params["base_unit"],
        do: Map.put(p, "unit", p["base_unit"]),
        else: p

    {:noreply, assign(socket, :form, to_form(p, as: :item))}
  end

  def handle_event("open_ingredient_search", _, socket),
    do: {:noreply, assign(socket, :picker_open, true)}

  def handle_event("close_ingredient_search", _, socket),
    do: {:noreply, assign(socket, :picker_open, false)}

  def handle_event("search_ingredients", %{"ingredient_search" => %{"0" => query}}, socket),
    do: {:noreply, assign(socket, query: query, picker_open: true)}

  def handle_event("select_ingredient", %{"id" => id}, socket) do
    case Enum.find(socket.assigns.ingredients, &(&1.id == id)) do
      nil ->
        {:noreply, socket}

      %{archived_at: archived} when not is_nil(archived) ->
        {:noreply, socket}

      ingredient ->
        p =
          Map.merge(socket.assigns.form.params, %{
            "ingredient_id" => id,
            "unit" => ingredient.base_unit
          })

        duplicate = Enum.find(socket.assigns.list.items, &(&1.ingredient_id == id))

        if duplicate && is_nil(duplicate.deleted_at) do
          {:noreply, edit(socket, duplicate)}
        else
          {:noreply,
           assign(socket,
             form: to_form(p, as: :item),
             picker_open: false,
             query: nil,
             duplicate: duplicate,
             creating: false
           )}
        end
    end
  end

  def handle_event("new_ingredient", _, socket) do
    p =
      Map.merge(socket.assigns.form.params, %{
        "name" => socket.assigns.query || "",
        "base_unit" => "kg",
        "category_id" => ""
      })

    {:noreply, assign(socket, creating: true, form: to_form(p, as: :item), duplicate: nil)}
  end

  def handle_event("save", _, %{assigns: %{editor: nil}} = socket), do: {:noreply, socket}

  def handle_event("save", %{"item" => attrs}, socket) do
    a = socket.assigns

    result =
      if a.editor == :new do
        new = if a.creating, do: Map.take(attrs, ~w(name base_unit category_id))
        ShoppingLists.add_item(a.list.id, attrs, new)
      else
        ShoppingLists.edit_item(a.list.id, a.editor, attrs)
      end

    case result do
      {:ok, _} ->
        {:noreply, socket |> reload() |> assign(editor: nil, error: nil)}

      {:error, reason} ->
        socket =
          socket |> reload() |> assign(form: to_form(attrs, as: :item), error: error(reason))

        socket =
          case reason do
            :stale ->
              assign(socket, editor: find(socket, a.editor.id), conflict: true)

            {:duplicate, id} ->
              assign(socket, duplicate: find(socket, id))

            %Ecto.Changeset{} ->
              if a.creating,
                do: assign(socket, :ingredients, Recipes.list_ingredients("", true)),
                else: socket

            _ ->
              socket
          end

        {:noreply, socket}
    end
  end

  def handle_event("check", %{"id" => id, "checked" => checked}, socket),
    do: write_item(socket, id, %{"checked" => checked == "true"})

  def handle_event("remove", %{"id" => id}, socket),
    do: write_item(socket, id, %{"remove" => true})

  def handle_event("restore", %{"id" => id}, socket),
    do: write_item(socket, id, %{"restore" => true})

  def handle_event("rename", %{"name" => name}, socket),
    do: write_list(assign(socket, :rename_name, name), %{name: name})

  def handle_event("archive", _, socket),
    do: write_list(socket, %{archived_at: DateTime.utc_now() |> DateTime.truncate(:second)})

  def handle_event("unarchive", _, socket), do: write_list(socket, %{archived_at: nil})

  defp write_list(socket, attrs) do
    result = ShoppingLists.update_list(socket.assigns.list, attrs)
    socket = reload(socket)

    {:noreply,
     case result do
       {:ok, _} -> socket
       {:error, reason} -> put_flash(socket, :error, error(reason))
     end}
  end

  defp write_item(socket, id, attrs) do
    case find(socket, id) do
      nil ->
        {:noreply, socket}

      item ->
        result = ShoppingLists.edit_item(socket.assigns.list.id, item, attrs)
        socket = reload(socket)

        {:noreply,
         case result do
           {:ok, _} ->
             cond do
               attrs["remove"] -> assign(socket, :last_removed, id)
               attrs["restore"] -> assign(socket, :last_removed, nil)
               true -> socket
             end

           {:error, reason} ->
             put_flash(socket, :error, error(reason))
         end}
    end
  end

  defp reload(socket) do
    {:ok, list} = ShoppingLists.get(socket.assigns.list.id)
    assign(socket, :list, list)
  end

  defp find(socket, id), do: Enum.find(socket.assigns.list.items, &(&1.id == id))

  defp edit(socket, item) do
    assign(socket,
      editor: item,
      creating: false,
      conflict: false,
      duplicate: nil,
      error: nil,
      form:
        to_form(
          %{
            "quantity" =>
              if(item.quantity, do: Decimal.to_string(item.quantity, :normal), else: ""),
            "unit" => item.base_unit,
            "notes" => item.notes || ""
          },
          as: :item
        )
    )
  end

  defp error(:stale),
    do:
      "Někdo seznam změnil. Zobrazená data jsou aktuální; rozepsaný návrh zůstal zachovaný. Zkontrolujte ho a uložte znovu."

  defp error(:invalid_quantity),
    do: "Zadejte kladné množství a odpovídající jednotku; kusy musí být celé."

  defp error(:archived), do: "Seznam je archivovaný. Nejprve jej obnovte."
  defp error(:ingredient_unavailable), do: "Surovina už není dostupná. Vyberte jinou."
  defp error(:removed), do: "Položka byla odebrána. Nejprve ji vraťte."

  defp error({:duplicate, _}),
    do: "Surovina už v seznamu je. Otevřete její úpravu nebo ji vraťte."

  defp error(%Ecto.Changeset{} = cs),
    do: cs.errors |> Enum.map_join(" · ", fn {field, {message, _}} -> "#{field}: #{message}" end)

  defp error(_), do: "Změnu se nepodařilo uložit. Zkontrolujte formulář a zkuste to znovu."

  defp rows(list, search, view) do
    Enum.filter(list.items, fn item ->
      String.contains?(
        Recipes.normalize(item.name <> " " <> (item.notes || "")),
        Recipes.normalize(search)
      ) &&
        case view do
          "removed" -> not is_nil(item.deleted_at)
          "all" -> is_nil(item.deleted_at)
          _ -> is_nil(item.deleted_at) && is_nil(item.checked_at)
        end
    end)
  end

  defp similar(ingredients, name) do
    normalized = Recipes.normalize(name || "")

    if normalized == "",
      do: [],
      else: Enum.filter(ingredients, &(Recipes.normalize(&1.name) == normalized))
  end

  defp remaining(list),
    do: Enum.count(list.items, &(is_nil(&1.deleted_at) && is_nil(&1.checked_at)))

  defp amount(nil, _), do: "Doplnit množství"
  defp amount(q, unit), do: Recipes.format_quantity(q, unit)

  defp current_path(list),
    do:
      ~p"/admin/kitchen-shopping?#{%{from: Date.to_iso8601(list.start_date), to: Date.to_iso8601(list.end_date), booking: list.snapshot["booking_id"] || list.booking_id || ""}}"
end
