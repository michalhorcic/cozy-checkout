defmodule CozyCheckoutWeb.RecipeLive.CategoryPicker do
  use CozyCheckoutWeb, :live_component
  alias CozyCheckout.Recipes
  import CozyCheckoutWeb.KitchenComponents, only: [searchable_picker: 1]

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       query: nil,
       open: false,
       creating: false,
       new_name: "",
       error: nil,
       selected: nil,
       parent_value: nil
     )}
  end

  @impl true
  def update(%{field: field} = assigns, socket) do
    # Keep a local selection through unrelated parent-form validation. The hidden
    # select participates in the parent form's normal change and submit payloads.
    selected =
      if field.value != socket.assigns.parent_value,
        do: field.value,
        else: socket.assigns.selected

    categories = Recipes.list_ingredient_categories(true)
    options = Enum.filter(categories, &(is_nil(&1.archived_at) || &1.id == selected))

    {:ok,
     socket
     |> assign(assigns)
     |> assign(:parent_value, field.value)
     |> assign(:selected, selected)
     |> assign(
       :options,
       Enum.map(
         options,
         &%{id: &1.id, name: &1.name, hint: if(&1.archived_at, do: "Archivovaná", else: "")}
       )
     )}
  end

  @impl true
  def handle_event("open", _, socket), do: {:noreply, assign(socket, :open, true)}
  def handle_event("close", _, socket), do: {:noreply, assign(socket, :open, false)}

  def handle_event("search", %{"category_search" => %{"0" => query}}, socket),
    do: {:noreply, assign(socket, query: query, open: true, selected: nil)}

  def handle_event("select", %{"id" => id}, socket) do
    if Enum.any?(socket.assigns.options, &(&1.id == id)) do
      {:noreply, assign(socket, selected: id, query: nil, open: false)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("new", _, socket), do: {:noreply, assign(socket, creating: true, error: nil)}
  def handle_event("cancel_new", _, socket), do: {:noreply, assign(socket, :creating, false)}

  def handle_event("name", %{"new_category_name" => name}, socket),
    do: {:noreply, assign(socket, :new_name, name)}

  def handle_event("create", _, socket) do
    case Recipes.create_ingredient_category(%{name: socket.assigns.new_name}) do
      {:ok, category} ->
        option = %{id: category.id, name: category.name, hint: ""}

        {:noreply,
         assign(socket,
           selected: category.id,
           query: nil,
           open: false,
           creating: false,
           new_name: "",
           error: nil,
           options: socket.assigns.options ++ [option]
         )}

      {:error, %Ecto.Changeset{} = cs} ->
        error =
          cs.errors |> Keyword.get(:name, {"Kategorii nelze uložit", []}) |> translate_error()

        {:noreply, assign(socket, :error, error)}
    end
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :selected_field, %{assigns.field | value: assigns.selected})

    ~H"""
    <div id={@id}>
      <.searchable_picker
        field={@selected_field}
        options={@options}
        query={@query}
        open={@open}
        target={@myself}
        label="Kategorie"
        prompt="Vyberte kategorii"
        count_label="kategorií"
        search_name="category_search"
        search_event="search"
        open_event="open"
        close_event="close"
        select_event="select"
        error_message={if @field.errors != [], do: "Vyberte aktivní kategorii"}
      />
      <button
        :if={!@creating}
        type="button"
        phx-click="new"
        phx-target={@myself}
        class="mt-2 text-sm text-tertiary-700"
      >Přidat kategorii</button>
      <div :if={@creating} class="mt-3 space-y-2 rounded-lg border border-secondary-200 p-3">
        <.input
          id={"#{@id}-new-name"}
          name="new_category_name"
          value={@new_name}
          label="Název nové kategorie"
          phx-change="name"
          phx-target={@myself}
          phx-debounce="0"
        />
        <p :if={@error} role="alert" class="text-sm text-red-700">{@error}</p>
        <button type="button" phx-click="create" phx-target={@myself} class="btn btn-primary btn-sm">Vytvořit a vybrat</button>
        <button type="button" phx-click="cancel_new" phx-target={@myself} class="btn btn-ghost btn-sm">Zrušit</button>
      </div>
    </div>
    """
  end
end
