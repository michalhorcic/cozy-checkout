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
      nil ->
        {:noreply, socket}

      item ->
        if editing?(socket.assigns.editor, item),
          do: {:noreply, socket},
          else: {:noreply, edit(socket, item)}
    end
  end

  def handle_event("add", _, %{assigns: %{editor: :new}} = socket), do: {:noreply, socket}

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
      {:ok, item} ->
        socket = socket |> reload() |> assign(editor: nil, error: nil)

        socket =
          if a.editor == :new, do: assign(socket, search: "", view: "pending"), else: socket

        {:noreply, push_event(socket, "shopping-item-saved", %{id: item.id})}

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
               attrs["remove"] ->
                 socket = assign(socket, :last_removed, id)

                 if editing?(socket.assigns.editor, item),
                   do: assign(socket, editor: nil, error: nil),
                   else: socket

               attrs["restore"] ->
                 assign(socket, :last_removed, nil)

               true ->
                 socket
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

  defp editing?(%{id: id}, item), do: id == item.id
  defp editing?(_, _), do: false

  defp rows(list, search, view, editor) do
    Enum.filter(list.items, fn item ->
      editing?(editor, item) ||
        (String.contains?(
           Recipes.normalize(item.name <> " " <> (item.notes || "")),
           Recipes.normalize(search)
         ) &&
           case view do
             "removed" -> not is_nil(item.deleted_at)
             "all" -> is_nil(item.deleted_at)
             _ -> is_nil(item.deleted_at) && is_nil(item.checked_at)
           end)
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

  defp current_path(%{snapshot: %{"menu" => menu}}) when is_map(menu),
    do:
      ~p"/admin/kitchen-shopping?#{%{variant: menu["id"], adults: menu["adults"], children: menu["children"]}}"

  defp current_path(list),
    do:
      ~p"/admin/kitchen-shopping?#{%{from: Date.to_iso8601(list.start_date), to: Date.to_iso8601(list.end_date), booking: list.snapshot["booking_id"] || list.booking_id || ""}}"

  attr :editor, :any, required: true
  attr :form, :any, required: true
  attr :error, :any, required: true
  attr :conflict, :boolean, required: true
  attr :creating, :boolean, required: true
  attr :ingredients, :list, required: true
  attr :query, :any, required: true
  attr :picker_open, :boolean, required: true
  attr :duplicate, :any, required: true
  attr :disabled, :boolean, required: true

  defp item_editor(assigns) do
    ~H"""
    <div
      id="shopping-item-editor"
      phx-mounted={
        JS.focus(to: if(@editor == :new, do: "#item_ingredient_id-search", else: "#item_quantity"))
      }
    >
      <h2 id="shopping-item-editor-title" class="mb-3 text-lg font-bold">
        {if @editor == :new, do: "Přidat položku", else: @editor.name}
      </h2>
      <p :if={@error} role="alert" class="mb-3 text-sm text-red-700">{@error}</p>
      <div :if={@conflict} class="mb-3 rounded-lg bg-amber-50 p-3 text-sm">
        Aktuálně: {amount(@editor.quantity, @editor.base_unit)} · {@editor.notes}
      </div>
      <.form
        for={@form}
        id="shopping-item-form"
        phx-submit="save"
        phx-change="draft"
        class="space-y-3"
      >
        <div :if={@editor == :new && !@creating}>
          <.ingredient_picker
            field={@form[:ingredient_id]}
            ingredients={@ingredients}
            index="0"
            query={@query}
            open={@picker_open}
          />
          <button type="button" phx-click="new_ingredient" class="btn btn-ghost btn-sm mt-2">+ Nová surovina</button>
        </div>
        <div :if={@creating} class="space-y-3">
          <.input field={@form[:name]} label="Název nové suroviny" required maxlength="200" />
          <div
            :for={ingredient <- similar(@ingredients, @form[:name].value)}
            class="rounded-lg bg-amber-50 p-2 text-sm"
          >
            {ingredient.name} · {ingredient.base_unit} · {ingredient.category.name}
            <span :if={ingredient.archived_at}>Archivovaná surovina</span>
            <button
              :if={!ingredient.archived_at}
              type="button"
              phx-click="select_ingredient"
              phx-value-id={ingredient.id}
              class="btn btn-sm"
            >Použít existující</button>
          </div>
          <.input
            field={@form[:base_unit]}
            label="Základní jednotka"
            type="select"
            options={~w(kg l ks)}
          />
          <.live_component
            module={CozyCheckoutWeb.RecipeLive.CategoryPicker}
            id="shopping-category"
            field={@form[:category_id]}
          />
        </div>
        <div :if={@duplicate} class="rounded-lg bg-amber-50 p-3">
          <p>
            {@duplicate.name} už v seznamu je: {amount(
              @duplicate.quantity,
              @duplicate.base_unit
            )} · {@duplicate.notes}
          </p>
          <button
            :if={!@duplicate.deleted_at}
            type="button"
            phx-click="edit"
            phx-value-id={@duplicate.id}
            class="btn btn-sm"
          >Upravit existující</button>
          <button
            :if={@duplicate.deleted_at}
            type="button"
            phx-click="restore"
            phx-value-id={@duplicate.id}
            class="btn btn-sm"
          >Vrátit odebranou</button>
        </div>
        <div class="grid grid-cols-2 gap-3">
          <.input field={@form[:quantity]} label="Množství" inputmode="decimal" required />
          <.input
            field={@form[:unit]}
            label="Jednotka"
            type="select"
            options={~w(kg g l ml ks)}
          />
        </div>
        <.input
          field={@form[:notes]}
          type="textarea"
          label="Poznámka"
          maxlength="1000"
          placeholder="Obchod, akční cena…"
        />
        <p class="hidden text-sm text-amber-700 [.phx-disconnected_&]:block">
          Spojení přerušeno. Změny nejsou uložené.
        </p>
        <div class="flex justify-end gap-2">
          <button type="button" phx-click="cancel" class="btn btn-ghost">Zrušit</button>
          <button
            type="submit"
            disabled={@disabled}
            phx-disable-with="Ukládám…"
            class="btn btn-primary"
          >{if @creating,
            do: "Vytvořit a přidat",
            else: "Uložit"}</button>
        </div>
      </.form>
    </div>
    """
  end
end
