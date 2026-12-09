defmodule CozyCheckoutWeb.MailContactComponent do
  use CozyCheckoutWeb, :live_component
  alias CozyCheckout.Correspondence.Contacts
  alias CozyCheckout.Guests

  @impl true
  def update(assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign_new(:open, fn -> false end)
     |> assign_new(:results, fn -> [] end)
     |> assign_new(:error, fn -> nil end)
     |> assign_new(:query, fn -> "" end)
     |> assign_new(:linked, fn -> false end)
     |> assign_new(:form, fn ->
       to_form(Guests.change_guest(%Guests.Guest{}, %{"name" => assigns.person["name"] || ""}),
         as: :guest,
         id: assigns.id <> "-guest"
       )
     end)}
  end

  @impl true
  def handle_event("open", _, socket), do: {:noreply, assign(socket, open: true)}
  def handle_event("close", _, socket), do: {:noreply, assign(socket, open: false)}

  def handle_event("search", %{"query" => query}, socket),
    do: {:noreply, assign(socket, query: query, results: Guests.search_guests(query))}

  def handle_event("link", %{"id" => id}, socket) do
    if Enum.any?(socket.assigns.results, &(&1.id == id)),
      do: finish(socket, Contacts.link(socket.assigns.person["address"], id)),
      else: {:noreply, assign(socket, error: "Vyhledejte hosta znovu.")}
  end

  def handle_event("create", %{"guest" => attrs}, socket),
    do: finish(socket, Contacts.create(socket.assigns.person["address"], attrs))

  defp finish(socket, {:ok, _}) do
    send(self(), :mail_contacts_changed)
    {:noreply, assign(socket, open: false, error: nil, linked: true)}
  end

  defp finish(socket, {:error, %Ecto.Changeset{} = cs}),
    do:
      {:noreply,
       assign(socket,
         form: to_form(%{cs | action: :insert}, as: :guest, id: socket.assigns.id <> "-guest"),
         error: "Hosta nelze uložit. Zkontrolujte údaje."
       )}

  defp finish(socket, _), do: {:noreply, assign(socket, error: "Propojení se nepodařilo uložit.")}

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} class="mail-contact text-sm">
      <button
        :if={!@open && !@linked}
        type="button"
        class="btn btn-sm mail-action max-w-full h-auto py-1.5 text-left"
        title={@person["address"]}
        aria-label={"Propojit s hostem: #{@person["address"]}"}
        phx-click="open"
        phx-target={@myself}
      ><.icon name="hero-user-plus" class="size-4 shrink-0" /><span class="min-w-0"><span class="block">Propojit s hostem</span><span class="block truncate text-xs font-normal text-primary-400">{@person[
        "address"
      ]}</span></span></button>
      <div :if={@open} class="mail-assignment-panel space-y-3">
        <div class="flex justify-between gap-2">
          <h4 class="font-semibold">Host pro {@person["address"]}</h4><button
            type="button"
            class="mail-icon-button"
            phx-click="close"
            phx-target={@myself}
            aria-label="Zavřít propojení"
          ><.icon name="hero-x-mark" class="size-4" /></button>
        </div>
        <p :if={@error} role="alert" class="text-error">{@error}</p>
        <form id={@id <> "-search"} phx-change="search" phx-target={@myself}>
          <.input
            id={@id <> "-query"}
            name="query"
            value={@query}
            label="Vyhledat existujícího hosta"
            placeholder="Alespoň 3 znaky jména nebo e-mailu"
            phx-debounce="300"
          />
        </form>
        <p :if={String.length(String.trim(@query)) >= 3 && @results == []}>Žádný host nenalezen.</p>
        <button
          :for={guest <- @results}
          type="button"
          class="btn btn-sm mail-action"
          phx-click="link"
          phx-value-id={guest.id}
          phx-target={@myself}
        >{guest.name} · {guest.email}</button>
        <.form for={@form} id={@id <> "-create"} phx-submit="create" phx-target={@myself}>
          <.input field={@form[:name]} label="Jméno nového hosta" required />
          <.input
            id={@id <> "-email"}
            name="email"
            value={@person["address"]}
            label="E-mail"
            readonly
          />
          <button type="submit" class="btn btn-sm btn-primary">Vytvořit hosta a propojit</button>
        </.form>
      </div>
      <span :if={@linked} role="status">Host propojen</span>
    </div>
    """
  end
end
