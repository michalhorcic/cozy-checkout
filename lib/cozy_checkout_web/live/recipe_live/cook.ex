defmodule CozyCheckoutWeb.RecipeLive.Cook do
  use CozyCheckoutWeb, :live_view
  alias CozyCheckout.{Recipes, Cooking}
  alias CozyCheckout.Recipes.Consumption
  alias CozyCheckout.Cooking.Planner
  import CozyCheckoutWeb.KitchenComponents, only: [searchable_picker: 1]

  @impl true
  def mount(params, _, socket) do
    device = if connected?(socket), do: get_connect_params(socket)["cooking_device"], else: nil

    socket =
      assign(socket,
        page_title: "Vaření",
        device: device || Ecto.UUID.generate(),
        error: nil,
        session: nil,
        method_queries: %{},
        method_picker: nil,
        selected_methods: %{},
        recipes: [],
        result: nil,
        waiting: false,
        overview: false,
        selected_step: nil,
        note_drafts: %{}
      )

    case params do
      %{"session_id" => id} ->
        if connected?(socket), do: Phoenix.PubSub.subscribe(CozyCheckout.PubSub, "cooking:#{id}")
        session = Cooking.get!(id)

        if connected?(socket) and is_nil(session.finished_at),
          do: Process.send_after(self(), :clock, 5000)

        {:ok, load(socket, session)}

      %{"item_id" => id} ->
        case Consumption.for_booking_item(id) do
          {:ok, result} ->
            recipes = Recipes.procedures(result.recipes)

            {:ok,
             assign(socket,
               recipes: recipes,
               result: result,
               values: %{
                 "adults" => result.adults,
                 "children" => result.children,
                 "percent" => to_string(Decimal.mult(result.factor, 100))
               },
               back: "/admin/recipes/menu/booking/#{id}",
               menu_item: id,
               menu_version: CozyCheckout.Recipes.Links.version(result.item),
               menu_counts: {result.adults, result.children, result.factor},
               recent: Cooking.recent()
             )}

          _ ->
            {:ok,
             assign(socket,
               error: "Menu nebo počty porcí nejsou aktuální.",
               values: %{},
               back: "/admin/recipes",
               menu_item: nil,
               recent: []
             )}
        end

      %{"id" => id} ->
        recipe = Recipes.get_recipe!(id) |> Recipes.procedures()
        settings = Recipes.settings()

        values = %{
          "adults" => params["adults"] || to_string(recipe.base_servings |> Decimal.to_integer()),
          "children" => params["children"] || "0",
          "percent" =>
            params["percent"] || to_string(Decimal.mult(settings.hot_child_factor, 100))
        }

        {:ok,
         assign(socket,
           recipes: [recipe],
           values: values,
           back: "/admin/recipes/#{id}",
           menu_item: nil,
           recent: Cooking.recent()
         )}
    end
  end

  @impl true
  def handle_event("open_method", %{"index" => index}, socket),
    do: {:noreply, assign(socket, :method_picker, index)}

  def handle_event("close_method", _, socket), do: {:noreply, assign(socket, :method_picker, nil)}

  def handle_event(
        "search_methods",
        %{"method_search" => values, "_target" => ["method_search", index]},
        socket
      ) do
    {:noreply,
     assign(socket,
       method_queries: Map.put(socket.assigns.method_queries, index, values[index]),
       method_picker: index
     )}
  end

  def handle_event("select_method", %{"index" => index, "id" => id}, socket) do
    recipe = Enum.find(socket.assigns.recipes, &(&1.id == index))

    if recipe && Enum.any?(recipe.methods, &(&1.id == id)) do
      {:noreply,
       assign(socket,
         selected_methods: Map.put(socket.assigns.selected_methods, index, id),
         method_queries: Map.delete(socket.assigns.method_queries, index),
         method_picker: nil
       )}
    else
      {:noreply, socket}
    end
  end

  def handle_event("start_options", %{"cooking" => params}, socket),
    do:
      {:noreply,
       assign(socket,
         selected_methods: params["methods"] || socket.assigns.selected_methods,
         values: Map.merge(socket.assigns.values, Map.take(params, ~w(adults children percent)))
       )}

  def handle_event("start", %{"cooking" => params}, socket) do
    with {adults, ""} when adults >= 0 <- Integer.parse(params["adults"] || ""),
         {children, ""} when children >= 0 <- Integer.parse(params["children"] || ""),
         {percent, ""} <- Decimal.parse(params["percent"] || ""),
         true <- Decimal.compare(percent, 0) != :lt and Decimal.compare(percent, 100) != :gt do
      capacities =
        Map.new(params["capacity"] || %{}, fn {k, v} -> {k, parse_capacity(v)} end)
        |> Map.reject(fn {_, v} -> is_nil(v) end)

      opts = %{
        "target" => params["target"],
        "target_offset" => params["target_offset"] || "0",
        "back" => socket.assigns.back,
        "capacities" => capacities
      }

      result =
        if socket.assigns.menu_item do
          Cooking.start_for_menu(
            socket.assigns.menu_item,
            socket.assigns.menu_version,
            socket.assigns.menu_counts,
            params["methods"] || %{},
            adults,
            children,
            Decimal.div(percent, 100),
            socket.assigns.device,
            opts
          )
        else
          Cooking.start(
            Enum.map(socket.assigns.recipes, & &1.id),
            params["methods"] || %{},
            adults,
            children,
            Decimal.div(percent, 100),
            socket.assigns.device,
            opts
          )
        end

      case result do
        {:ok, session} ->
          {:noreply, push_navigate(socket, to: ~p"/admin/cooking/#{session.id}")}

        {:error, {:incomplete_procedure, name, issues}} ->
          {:noreply,
           assign(
             socket,
             :error,
             "#{name}: #{Enum.join(issues, "; ")}. Doplňte postup před vařením."
           )}

        {:error, {:missing_procedure, name}} ->
          {:noreply, assign(socket, :error, "#{name}: doplňte postup před vařením.")}

        {:error, _} ->
          {:noreply,
           assign(
             socket,
             :error,
             "Chybí platný postup některé části podání nebo se změnilo menu. Zkontrolujte podklady."
           )}
      end
    else
      _ -> {:noreply, assign(socket, :error, "Zkontrolujte počty porcí a koeficient.")}
    end
  end

  def handle_event("phase", %{"phase" => phase}, socket), do: command(socket, {:phase, phase})

  def handle_event("step", %{"id" => id, "action" => action}, socket),
    do: command(socket, {:step, id, action})

  def handle_event("timer", %{"id" => id, "action" => action}, socket) do
    action =
      case action do
        "start" -> :start
        "pause" -> :pause
        "resume" -> :resume
        "reset" -> :reset
        "plus" -> {:adjust, 60}
        "minus" -> {:adjust, -60}
      end

    command(socket, {:timer, id, action})
  end

  def handle_event("takeover", _, socket), do: command(socket, :takeover)
  def handle_event("pause", _, socket), do: command(socket, :pause)
  def handle_event("resume", _, socket), do: command(socket, :resume)
  def handle_event("finish", _, socket), do: command(socket, :finish)
  def handle_event("note", %{"experience" => note}, socket), do: command(socket, {:note, note})

  def handle_event("single_step", _, socket), do: command(socket, :single_step)

  def handle_event("order", %{"id" => id, "direction" => direction}, socket),
    do: command(socket, {:order, id, direction})

  def handle_event("promote", %{"id" => id}, socket) do
    case Cooking.promote_experience(socket.assigns.session, socket.assigns.device, id) do
      {:ok, _} ->
        {:noreply, put_flash(socket, :success, "Zkušenost uložena do receptu")}

      _ ->
        {:noreply,
         assign(socket, :error, "Nejprve uložte poznámku; případně obnovte aktuální stav.")}
    end
  end

  def handle_event("replan", %{"replan" => params}, socket) do
    with {a, ""} <- Integer.parse(params["adults"] || ""),
         {c, ""} <- Integer.parse(params["children"] || ""),
         {p, ""} <- Decimal.parse(params["percent"] || ""),
         {:ok, session} <-
           Cooking.replan(
             socket.assigns.session,
             socket.assigns.device,
             a,
             c,
             Decimal.div(p, 100)
           ) do
      {:noreply, load(socket, session)}
    else
      _ ->
        {:noreply,
         assign(socket, :error, "Přeplánování se nezdařilo. Zkontrolujte počty a aktuální stav.")}
    end
  end

  def handle_event("note_draft", %{"id" => id, "note" => params}, socket) do
    if Enum.any?(socket.assigns.session.snapshot["steps"], &(&1["id"] == id)) do
      {:noreply,
       assign(
         socket,
         :note_drafts,
         Map.put(socket.assigns.note_drafts, id, Map.take(params, ~w(text field value line_id)))
       )}
    else
      {:noreply, socket}
    end
  end

  def handle_event("step_note", %{"id" => id, "note" => params}, socket),
    do: command(socket, {:experience, id, params})

  def handle_event("review_notes", _, socket) do
    case Cooking.review_experiences(socket.assigns.session, socket.assigns.device) do
      {:ok, session} ->
        {:noreply, socket |> load(session) |> assign(:error, nil)}

      {:error, _} ->
        {:noreply,
         socket
         |> load(Cooking.get!(socket.assigns.session.id))
         |> assign(
           :error,
           "Porovnání nelze obnovit; krok nebo řádek mohl být odebrán. Poznámky zůstávají v historii."
         )}
    end
  end

  def handle_event("accept_notes", params, socket) do
    ids = Map.keys(params["selected"] || %{})

    case Cooking.accept_experiences(
           socket.assigns.session,
           socket.assigns.device,
           ids
         ) do
      {:ok, session} ->
        {:noreply,
         socket
         |> load(session)
         |> assign(:error, nil)
         |> put_flash(
           :success,
           "Vybrané změny uloženy do receptu. Toto vaření zachovává původní snímek."
         )}

      {:error, _} ->
        {:noreply,
         assign(
           socket,
           :error,
           "Recept nebo vaření se změnilo. Obnovte stav a porovnejte návrhy s aktuálním receptem; nic se nepřepsalo."
         )}
    end
  end

  def handle_event("overview", _, socket), do: {:noreply, update(socket, :overview, &(!&1))}

  def handle_event("inspect", %{"id" => id}, socket) do
    if Enum.any?(socket.assigns.session.snapshot["steps"], &(&1["id"] == id)) do
      {:noreply,
       socket |> assign(selected_step: id, overview: false) |> load(socket.assigns.session)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("recommended", _, socket),
    do: {:noreply, socket |> assign(:selected_step, nil) |> load(socket.assigns.session)}

  def handle_event("waiting", _, socket), do: {:noreply, assign(socket, :waiting, true)}
  @impl true
  def handle_info(:clock, socket) do
    if socket.assigns.session && is_nil(socket.assigns.session.finished_at) do
      Process.send_after(self(), :clock, 5000)
      {:noreply, load(socket, socket.assigns.session)}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:cooking_changed, id}, socket), do: {:noreply, load(socket, Cooking.get!(id))}

  defp command(socket, action) do
    case Cooking.command(socket.assigns.session, socket.assigns.device, action) do
      {:ok, session} ->
        {:noreply, socket |> assign(:error, nil) |> after_action(action) |> load(session)}

      {:error, error} ->
        text =
          case error do
            :other_device -> "Ovládá jiné zařízení. Pro úpravy převezměte ovládání."
            :stale -> "Stav se změnil. Zkontrolujte aktuální plán."
            :blocked -> "Nejprve dokončete předchozí práci nebo uvolněte vybavení."
            :unfinished -> "Některé kroky ještě nejsou dokončené."
            _ -> "Akci nelze provést v aktuálním stavu."
          end

        {:noreply,
         socket |> load(Cooking.get!(socket.assigns.session.id)) |> assign(:error, text)}
    end
  end

  defp after_action(socket, {:step, _, _}), do: assign(socket, selected_step: nil, card: nil)

  defp after_action(socket, {:experience, id, _}),
    do: assign(socket, :note_drafts, Map.delete(socket.assigns.note_drafts, id))

  defp after_action(socket, _), do: socket

  defp load(socket, session) do
    now =
      if session.finished_at,
        do: DateTime.to_unix(session.finished_at),
        else: System.system_time(:second)

    focus =
      Planner.current(
        session.snapshot["steps"],
        session.state,
        now,
        session.snapshot["capacities"]
      )

    suggestions =
      Planner.during_wait(
        session.snapshot["steps"],
        session.state,
        now,
        session.snapshot["capacities"]
      )

    selected = Enum.find(session.snapshot["steps"], &(&1["id"] == socket.assigns.selected_step))
    previous = socket.assigns[:card]

    previous =
      if previous && status(session, previous) not in ~w(done skipped),
        do: Enum.find(session.snapshot["steps"], &(&1["id"] == previous["id"])),
        else: nil

    card = selected || previous || focus

    assign(socket,
      session: session,
      suggestions: suggestions,
      card: card,
      availability:
        Planner.availability(
          session.snapshot["steps"],
          session.state,
          now,
          session.snapshot["capacities"]
        ),
      now: now,
      owned: session.controller == socket.assigns.device,
      steps_complete:
        Enum.all?(session.snapshot["steps"], &(status(session, &1) in ~w(done skipped)))
    )
  end

  defp parse_capacity(s) do
    case Integer.parse(s) do
      {n, ""} when n in 1..20 -> n
      _ -> nil
    end
  end

  defp equipment(recipes, selected),
    do:
      recipes
      |> Enum.flat_map(fn recipe ->
        Enum.filter(recipe.methods, &(&1.id == (selected[recipe.id] || hd(recipe.methods).id)))
      end)
      |> Enum.flat_map(& &1.document["steps"])
      |> Enum.flat_map(& &1["equipment"])
      |> Enum.uniq()

  defp status(session, step), do: get_in(session.state, ["steps", step["id"], "status"])
  defp phase_label("day_before"), do: "Den předem"
  defp phase_label("prepare"), do: "Před zapnutím sporáku"
  defp phase_label("cook"), do: "Během vaření"
  defp phase_label("serve"), do: "Výdej"

  defp component_lines(session, step) do
    Enum.find(
      session.snapshot["components"],
      &Enum.any?(&1["steps"], fn s -> s["id"] == step["id"] end)
    )["lines"]
  end

  defp method_status("tried"), do: "Vyzkoušeno"
  defp method_status("reviewed"), do: "Zkontrolováno"
  defp method_status(_), do: "Nevyzkoušený postup"

  defp norm_available?(session, step) do
    lines = component_lines(session, step)

    lines != [] and
      Enum.all?(lines, &(is_binary(&1["norm_quantity"]) and is_binary(&1["norm_unit"])))
  end

  defp proposal_fields(session, step) do
    fields = [
      {"Pouze poznámka v historii", ""},
      {"Pokyn", "instruction"},
      {"Rada u kroku", "tip"},
      {"Doba práce (min)", "active"},
      {"Doba procesu (min)", "wait"},
      {"Kontrolní minutka (min)", "timer"},
      {"Teplota zařízení (°C)", "temperature"},
      {"Cílová teplota jádra (°C)", "core_temperature"},
      {"Vlhkost (%)", "humidity"},
      {"Režim zařízení", "mode"}
    ]

    if norm_available?(session, step),
      do: fields ++ [{"Norma suroviny pro základní dávku", "quantity"}],
      else: fields
  end

  defp norm_context(session, note) do
    component = Enum.find(session.snapshot["components"], &(&1["id"] == note["recipe_id"]))
    row = Enum.find(component["lines"], &(&1["id"] == note["line_id"]))
    "#{row["name"]} [#{row["norm_unit"]}] · základní dávka #{component["base_servings"]} porcí"
  end

  defp skip_warning(session, step) do
    affected =
      Enum.filter(session.snapshot["steps"], fn s ->
        Enum.any?(s["after"], &(&1["id"] == step["id"]))
      end)

    "Přeskočit krok?" <>
      if(affected == [],
        do: "",
        else: " Uvolní návaznosti: " <> Enum.map_join(affected, ", ", & &1["title"])
      )
  end

  defp field_label(field),
    do:
      %{
        "instruction" => "Pokyn",
        "tip" => "Rada",
        "active" => "Práce",
        "wait" => "Proces",
        "timer" => "Kontrola",
        "temperature" => "Teplota zařízení (°C)",
        "core_temperature" => "Cílová teplota jádra (°C)",
        "humidity" => "Vlhkost (%)",
        "mode" => "Režim",
        "quantity" => "Norma základní dávky"
      }[field]

  defp proposal_label(field, value) when field in ~w(active wait timer), do: duration(value)
  defp proposal_label(_, nil), do: "nezadaná"
  defp proposal_label(_, value), do: to_string(value)

  defp blocked_label(session, {:dependency, id, delay}) do
    step = Enum.find(session.snapshot["steps"], &(&1["id"] == id))

    "Čeká na: #{step["recipe"]} · #{step["title"]}" <>
      if(delay > 0, do: " a odstup #{duration(delay)}", else: "")
  end

  defp blocked_label(session, {:cook, id}) do
    step = Enum.find(session.snapshot["steps"], &(&1["id"] == id))
    "Nejdřív dokončete práci: #{step["recipe"]} · #{step["title"]}"
  end

  defp blocked_label(_, {:equipment, name}), do: "Čeká na vybavení: #{name}"
  defp blocked_label(_, :paused), do: "Vaření je pozastavené."
  defp blocked_label(_, _), do: "Krok není dostupný."

  defp amount_label(row) do
    norm = Recipes.format_quantity(Decimal.new(row["quantity"]), row["unit"])

    if row["quantity_max"] do
      norm <>
        " – " <>
        Recipes.format_quantity(Decimal.new(row["quantity_max"]), row["unit"]) <>
        " (norma " <> norm <> ")"
    else
      norm
    end
  end

  defp duration(nil), do: "nezadaný"

  defp duration(seconds) do
    minutes = div(seconds, 60)
    rest = rem(seconds, 60)

    cond do
      rest == 0 -> "#{minutes} min"
      minutes == 0 -> "#{rest} s"
      true -> "#{minutes} min #{rest} s"
    end
  end

  defp target_label(value) when value in [nil, ""], do: nil

  defp target_label(value) do
    case NaiveDateTime.from_iso8601(value <> if(byte_size(value) == 16, do: ":00", else: "")) do
      {:ok, dt} -> Calendar.strftime(dt, "%d.%m. %Y %H:%M")
      _ -> value
    end
  end

  defp target_plan(session) do
    if Enum.any?(session.snapshot["steps"], & &1["unknown_time"]),
      do: nil,
      else: known_target_plan(session)
  end

  defp known_target_plan(session) do
    now =
      if session.finished_at,
        do: DateTime.to_unix(session.finished_at),
        else: System.system_time(:second)

    {:ok, remaining} =
      Planner.remaining(
        session.snapshot["steps"],
        session.state,
        now,
        session.snapshot["capacities"]
      )

    seconds = Enum.map(remaining, & &1["finish"]) |> Enum.max(fn -> 0 end)

    case DateTime.from_iso8601(session.snapshot["target_utc"] || "") do
      {:ok, target, _} ->
        estimate = DateTime.from_unix!(now + seconds)

        local =
          estimate
          |> DateTime.to_naive()
          |> NaiveDateTime.add(-60 * (session.snapshot["target_offset"] || 0))

        {Calendar.strftime(local, "%d.%m. %Y %H:%M"), DateTime.compare(estimate, target) == :gt}

      _ ->
        nil
    end
  end

  defp finish_time(session) do
    {:ok, remaining} =
      Planner.remaining(
        session.snapshot["steps"],
        session.state,
        System.system_time(:second),
        session.snapshot["capacities"]
      )

    seconds = Enum.map(remaining, & &1["finish"]) |> Enum.max(fn -> 0 end)
    duration(seconds)
  end

  defp step_dialog_id(step),
    do: "step-information-" <> Base.url_encode64(step["id"], padding: false)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      food_section={if @session, do: nil, else: :recipes}
      main_class="px-4 py-6"
      content_class="mx-auto max-w-4xl"
    >
      <div
        id="cooking-workspace"
        data-active={to_string(!is_nil(@session))}
        phx-hook="CookingWorkspace"
        class="recipe-workspace cooking-focus mx-auto w-full min-w-0 max-w-4xl space-y-5 break-words [&_.label]:whitespace-normal [&_.btn]:whitespace-normal [&_.btn]:h-auto [&_.btn]:max-w-full [&_input]:min-w-0 [&_label]:min-w-0"
      >
        <p :if={@error} role="alert" class="text-red-700">{@error}</p>
        <div :if={!@session} class="space-y-5">
          <.link navigate={@back}>← Zpět</.link>
          <h1 class="min-w-0 max-w-full break-words text-2xl font-bold">
            {Enum.map_join(@recipes, " + ", & &1.name)}
          </h1>
          <div :if={@menu_item}>
            <.link
              :for={s <- Enum.filter(@recent, &(&1.snapshot["menu_item_id"] == @menu_item))}
              navigate={~p"/admin/cooking/#{s.id}"}
              class="btn btn-primary min-h-12"
            >Pokračovat ve vaření podání</.link>
          </div>
          <.form
            for={to_form(@values, as: :cooking)}
            id="start-cooking"
            phx-submit="start"
            phx-change="start_options"
            class="space-y-4"
          >
            <div class="grid grid-cols-3 gap-3">
              <.input
                name="cooking[adults]"
                value={@values["adults"]}
                type="number"
                min="0"
                label="Dospělí"
              />
              <.input
                name="cooking[children]"
                value={@values["children"]}
                type="number"
                min="0"
                label="Děti"
              />
              <.input
                name="cooking[percent]"
                value={@values["percent"]}
                type="number"
                min="0"
                max="100"
                step="any"
                label="Dětská porce %"
              />
            </div>
            <div :for={recipe <- @recipes} class="space-y-2">
              <div
                :for={
                  method <-
                    Enum.filter(
                      recipe.methods,
                      &(&1.id == (@selected_methods[recipe.id] || hd(recipe.methods).id))
                    )
                }
                class="text-amber-800"
              >
                <p :if={method.status == "draft"}>Nevyzkoušený postup</p>
                <p :for={q <- method.document["questions"]}>Potřebuje rozhodnutí: {q}</p>
                <p :for={
                  issue <- CozyCheckout.Recipes.Procedure.issues(method.document, recipe.lines)
                }>
                  {issue} · doplňte nebo vysvětlete v editoru postupu.
                </p>
              </div>
              <p :if={length(recipe.methods) == 1}>
                {hd(recipe.methods).name} · {method_status(hd(recipe.methods).status)}
              </p>
              <input
                :if={length(recipe.methods) == 1}
                type="hidden"
                name={"cooking[methods][#{recipe.id}]"}
                value={hd(recipe.methods).id}
              />
              <.input
                :if={length(recipe.methods) > 1 and length(recipe.methods) <= 30}
                name={"cooking[methods][#{recipe.id}]"}
                value={@selected_methods[recipe.id] || List.first(recipe.methods).id}
                type="select"
                label={recipe.name}
                options={
                  Enum.map(
                    recipe.methods,
                    &{&1.name <> " · " <> method_status(&1.status), &1.id}
                  )
                }
              />
              <details
                :if={recipe.cooking_notes["unlinked_side"] && is_nil(recipe.recommended_side_id)}
                id={"cooking-unlinked-side-#{recipe.id}"}
                phx-mounted={JS.ignore_attributes("open")}
                class="text-amber-800"
              >
                <summary>Příloha v podkladu není propojená s menu</summary>{recipe.cooking_notes[
                  "unlinked_side"
                ]}
              </details>
              <.searchable_picker
                :if={length(recipe.methods) > 30}
                field={
                  to_form(%{recipe.id => @selected_methods[recipe.id] || hd(recipe.methods).id},
                    as: "cooking[methods]"
                  )[recipe.id]
                }
                options={Enum.map(recipe.methods, &%{id: &1.id, name: &1.name, hint: &1.status})}
                index={recipe.id}
                query={@method_queries[recipe.id]}
                open={@method_picker == recipe.id}
                label={recipe.name}
                search_name="method_search"
                search_event="search_methods"
                open_event="open_method"
                close_event="close_method"
                select_event="select_method"
              />
              <p :if={recipe.methods == []}>
                {recipe.name}: bez postupu.
                <.link navigate={~p"/admin/recipes/#{recipe.id}/procedure"} class="underline">Doplnit</.link>
              </p>
              <p
                :if={
                  recipe.recommended_side_id &&
                    not Enum.any?(@recipes, &(&1.id == recipe.recommended_side_id))
                }
                class="text-amber-800"
              >
                Doporučená příloha není součástí tohoto plánu.
              </p>
            </div>
            <p :for={issue <- if(@result, do: @result.issues, else: [])} class="text-amber-800">
              {issue}
            </p>
            <details id="cooking-settings" phx-mounted={JS.ignore_attributes("open")}>
              <summary class="cursor-pointer">Výdej a vybavení</summary>
              <div class="space-y-3 py-3">
                <input type="hidden" name="cooking[target_offset]" value="0" />
                <.input
                  name="cooking[target]"
                  value=""
                  type="datetime-local"
                  label="Cílový čas výdeje"
                />
                <.input
                  :for={name <- equipment(@recipes, @selected_methods)}
                  name={"cooking[capacity][#{name}]"}
                  value=""
                  type="number"
                  min="1"
                  max="20"
                  label={"#{name} · souběžné dávky"}
                />
              </div>
            </details>
            <button
              :if={@recipes != [] and Enum.all?(@recipes, &(&1.methods != []))}
              type="submit"
              class="btn btn-primary"
            >Začít vařit</button>
          </.form>
          <section :if={@recent != []} id="cooking-recent">
            <h3 class="recipe-panel-title">Rozvařené plány</h3>
            <.link
              :for={s <- @recent}
              navigate={~p"/admin/cooking/#{s.id}"}
              class="block py-3 underline"
            >{Enum.map_join(s.snapshot["components"], " + ", & &1["name"])}</.link>
          </section>
        </div>
        <div :if={@session} class="space-y-5">
          <div class="cooking-focus-toolbar">
            <.link navigate={@session.snapshot["back"] || "/admin/recipes"}>← Zpět</.link>
            <div class="flex items-center gap-2">
              <button type="button" class="recipe-quiet-action" phx-click="overview">{if @overview,
                do: "Zpět ke kroku",
                else: "Celý postup"}</button>
              <button
                id="open-cooking-tools"
                type="button"
                class="recipe-quiet-action"
                aria-haspopup="dialog"
                phx-click={JS.push_focus() |> JS.exec("data-show", to: "#cooking-information")}
              >Nástroje <.icon name="hero-adjustments-horizontal" class="h-5 w-5" /></button>
            </div>
          </div>
          <p class="cooking-connection hidden phx-connected:block text-sm">Připojeno</p>
          <p class="phx-connected:hidden text-amber-800" role="status">
            Spojení přerušeno. Změny vyčkejte do obnovení spojení; minutky dále běží.
          </p>
          <div class="flex flex-wrap justify-between items-center gap-3">
            <h1 class="min-w-0 max-w-full break-words text-2xl font-bold">
              {Enum.map_join(@session.snapshot["components"], " + ", & &1["name"])}
            </h1>
          </div>
          <p>
            {@session.snapshot["adults"]} dospělých + {@session.snapshot["children"]} dětí · {Decimal.mult(
              Decimal.new(@session.snapshot["factor"]),
              100
            )} %
          </p>
          <p :if={@session.snapshot["target"] not in [nil, ""]}>
            Výdej: {target_label(@session.snapshot["target"])}
          </p>
          <p :if={!@owned && !@session.finished_at} class="flex gap-3 items-center">
            Ovládá jiné zařízení <button class="btn" phx-click="takeover">Převzít ovládání</button>
          </p>
          <p :if={@selected_step} class="recipe-muted print:hidden">
            Prohlížíte vybraný krok.
            <button class="btn min-h-12" phx-click="recommended">Zpět k práci</button>
          </p>

          <p :if={!@card and !@session.finished_at and !@steps_complete}>
            Žádná dostupná práce. Otevřete celý postup a zkontrolujte návaznosti.
          </p>
          <div :if={map_size(@session.state["timers"]) > 0} id="cooking-timers" class="space-y-3">
            <div
              :for={
                {id, timer} <-
                  Enum.sort_by(@session.state["timers"], fn {_, t} ->
                    t["deadline"] || 9_999_999_999
                  end)
              }
              class="cooking-timer"
            >
              <strong class="min-w-0 max-w-full break-words">{timer["name"]}</strong>
              <button
                :if={timer["deadline"] && timer["deadline"] <= @now}
                class="btn min-h-12"
                phx-click="inspect"
                phx-value-id={id}
              >Zkontrolovat</button>
              <span
                data-cooking-countdown
                data-deadline={timer["deadline"]}
                data-remaining={timer["remaining"]}
              ></span>
              <details id={"timer-options-#{id}"} phx-mounted={JS.ignore_attributes("open")}>
                <summary class="cursor-pointer min-h-12 p-3">Upravit minutku</summary>
                <p :if={!timer["deadline"]}>Pozastaveno</p>
                <button
                  :for={
                    {action, label} <- [
                      {"minus", "−1 min"},
                      {"plus", "+1 min"},
                      {if(timer["deadline"], do: "pause", else: "resume"),
                       if(timer["deadline"], do: "Pozastavit", else: "Pokračovat")},
                      {"reset", "Zrušit"}
                    ]
                  }
                  class="btn min-h-12 print:hidden"
                  disabled={!@owned || @session.finished_at != nil}
                  phx-click="timer"
                  phx-value-id={id}
                  phx-value-action={action}
                >{label}</button>
              </details>
            </div>
          </div>
          <p :if={@card && status(@session, @card) in ~w(started waiting) && @suggestions != []}>
            Během čekání:
            <button class="btn min-h-12" phx-click="inspect" phx-value-id={hd(@suggestions)["id"]}>{hd(
              @suggestions
            )["recipe"]} · {hd(@suggestions)["title"]}</button>
          </p>
          <section
            :if={@steps_complete || @session.finished_at}
            id="cooking-completion"
            class="cooking-completion"
            aria-labelledby="cooking-completion-title"
          >
            <span class="cooking-completion-icon" aria-hidden="true"><.icon
              name="hero-check"
              class="h-7 w-7"
            /></span>
            <p class="recipe-eyebrow">
              {@session.snapshot["adults"] + @session.snapshot["children"]} porcí · {length(
                @session.snapshot["steps"]
              )} uzavřených kroků
            </p>
            <h2 id="cooking-completion-title" class="text-2xl font-bold">
              {if @session.finished_at, do: "Vaření dokončeno", else: "Máte dovařeno"}
            </h2>
            <p class="recipe-muted">
              {if @session.finished_at,
                do: "Průběh je uložený. Můžete se k němu kdykoliv vrátit.",
                else: "Všechny kroky jsou uzavřené. Zbývá potvrdit dokončení této dávky."}
            </p>
            <p :for={c <- @session.snapshot["components"]}>{c["cooking_notes"]["storage"]}</p>
            <p :if={@session.state["experience"] not in [nil, ""]}>
              Historická zkušenost: {@session.state["experience"]}
            </p>

            <div class="cooking-completion-actions">
              <button
                :if={!@session.finished_at}
                disabled={!@owned}
                class="btn btn-primary"
                phx-click="finish"
              >Dokončit vaření</button>
              <.link
                :if={@session.finished_at}
                id="cooking-completion-back"
                navigate={@session.snapshot["back"] || "/admin/recipes"}
                class="btn btn-primary"
              >{if @session.snapshot["menu_item_id"], do: "Zpět na podání", else: "Zpět na recept"}</.link>
              <button type="button" class="recipe-quiet-action" phx-click="overview">{if @overview,
                do: "Skrýt dokončené kroky",
                else: "Prohlédnout průběh"}</button>
              <button
                :if={(@session.state["step_notes"] || []) != []}
                type="button"
                class="recipe-quiet-action"
                phx-click={JS.push_focus() |> JS.exec("data-show", to: "#cooking-information")}
              >Poznámky a změny pro příště</button>
            </div>
          </section>
          <div class="space-y-3">
            <article
              :for={
                step <-
                  if(@overview,
                    do: @session.snapshot["steps"],
                    else: if(@card, do: [@card], else: [])
                  )
              }
              id={"cooking-step-#{step["id"]}"}
              class="cooking-focus-step min-w-0 break-words space-y-3"
            >
              <p class="text-sm text-primary-400">{step["recipe"]} · {phase_label(step["phase"])}</p>
              <h2 class="text-xl font-semibold">
                {step["title"]}
                <span :if={status(@session, step) in ~w(done skipped)}>{if status(@session, step) ==
                                                                             "done",
                                                                           do: "✓",
                                                                           else: "přeskočeno"}</span>
              </h2>
              <p :if={status(@session, step) in ~w(started waiting)} class="text-sm font-semibold">
                {if status(@session, step) == "waiting", do: "Proces běží", else: "Probíhá práce"}
              </p>
              <p
                :if={is_nil(status(@session, step)) and @availability[step["id"]] != :ready}
                class="text-amber-800"
                role="status"
              >
                {blocked_label(@session, @availability[step["id"]])}
              </p>
              <button
                :if={@overview}
                class="btn min-h-12"
                phx-click="inspect"
                phx-value-id={step["id"]}
              >Otevřít krok</button>
              <p class="cooking-instruction">
                {CozyCheckout.Cooking.StepText.scale(step["instruction"], @session.snapshot, step)}
              </p>
              <p
                :for={
                  {key, label} <- [
                    {"temperature", "Teplota zařízení (°C)"},
                    {"core_temperature", "Cílová teplota jádra (°C)"},
                    {"humidity", "Vlhkost (%)"},
                    {"mode", "Režim zařízení"}
                  ]
                }
                :if={get_in(step, ["parameters", key]) not in [nil, ""]}
              >
                {label}: {step["parameters"][key]}
              </p>
              <p :if={get_in(step, ["parameters", "tip"])} class="rounded bg-sky-50 p-3">
                {CozyCheckout.Cooking.StepText.scale(
                  step["parameters"]["tip"],
                  @session.snapshot,
                  step
                )}
              </p>
              <div :for={row <- step["ingredients"]} class="font-medium">
                <p>
                  {row["name"]} · {amount_label(row)}<span :if={row["preparation"] != ""}> · {CozyCheckout.Cooking.StepText.scale(
                    row["preparation"],
                    @session.snapshot,
                    step
                  )}</span>
                </p>
                <span
                  :if={
                    row["notes"] && !Regex.match?(~r/^[0-9]/u, row["notes"]) &&
                      !Regex.match?(~r/\bstřed\b/iu, row["notes"])
                  }
                  class="text-sm font-normal"
                >{row["notes"]}</span>
              </div>
              <p :if={step["result"] != ""}>
                Cíl: {CozyCheckout.Cooking.StepText.scale(step["result"], @session.snapshot, step)}
              </p>
              <p :if={step["equipment"] != []}>{Enum.join(step["equipment"], ", ")}</p>

              <.modal id={step_dialog_id(step)}>
                <div class="recipe-workspace recipe-information">
                  <h2 id={"#{step_dialog_id(step)}-title"} class="text-xl font-bold">
                    {step["title"]}
                  </h2>
                  <p id={"#{step_dialog_id(step)}-description"} class="recipe-muted">
                    Poznámky a další akce tohoto kroku.
                  </p>
                  <div :if={!@session.finished_at}>
                    <section id={"cooking-step-actions-#{@session.id}-#{step["id"]}"}>
                      <span class="sr-only">Další akce kroku</span>
                      <button
                        :if={
                          status(@session, step) == "started" and (step["wait"] || 0) > 0 and
                            step["active"] != 0
                        }
                        disabled={!@owned}
                        class="btn"
                        phx-click="step"
                        phx-value-id={step["id"]}
                        phx-value-action="waiting"
                      >Příprava hotová · nechat běžet</button>

                      <button
                        disabled={
                          !@owned or
                            (is_nil(status(@session, step)) and @availability[step["id"]] != :ready)
                        }
                        class="btn"
                        phx-click="step"
                        phx-value-id={step["id"]}
                        phx-value-action="skipped"
                        data-confirm={skip_warning(@session, step)}
                      >Přeskočit</button>
                      <button
                        :if={not is_nil(status(@session, step))}
                        disabled={!@owned}
                        class="btn min-h-12"
                        phx-click="step"
                        phx-value-id={step["id"]}
                        phx-value-action="undo"
                      >Vrátit</button>
                    </section>
                  </div>
                  <section
                    id={"note-step-#{step["id"]}"}
                    class="print:hidden"
                  >
                    <h3 class="recipe-panel-title">Poznámka ke kroku</h3>
                    <p :for={
                      note <-
                        Enum.filter(
                          @session.state["step_notes"] || [],
                          &(&1["step_id"] == step["id"])
                        )
                    }>
                      {note["text"]}
                    </p>
                    <.form
                      for={to_form(%{}, as: :note)}
                      id={"step-note-form-#{step["id"]}"}
                      phx-submit="step_note"
                      phx-change="note_draft"
                      phx-value-id={step["id"]}
                      class="space-y-3"
                    >
                      <.input
                        name="note[text]"
                        value={get_in(@note_drafts, [step["id"], "text"]) || ""}
                        type="textarea"
                        label="Zkušenost v této dávce"
                        required
                      />
                      <section id={"proposal-step-#{step["id"]}"}>
                        <h3 class="recipe-panel-title">
                          Navrhnout konkrétní změnu pro příště
                        </h3>
                        <.input
                          name="note[field]"
                          value={get_in(@note_drafts, [step["id"], "field"]) || ""}
                          type="select"
                          label="Co změnit"
                          options={proposal_fields(@session, step)}
                        />
                        <.input
                          name="note[value]"
                          value={get_in(@note_drafts, [step["id"], "value"]) || ""}
                          label="Navrhovaná hodnota (u časů minuty, např. 0,5 = 30 s)"
                        />
                        <section
                          :if={norm_available?(@session, step)}
                          id={"norm-proposal-#{step["id"]}"}
                        >
                          <h3 class="recipe-panel-title">
                            Pro změnu normy vyberte řádek základní dávky
                          </h3>
                          <label
                            :for={line <- component_lines(@session, step)}
                            class="flex min-h-12 items-center gap-3"
                          >
                            <input
                              type="radio"
                              name="note[line_id]"
                              value={line["id"]}
                              checked={get_in(@note_drafts, [step["id"], "line_id"]) == line["id"]}
                            />
                            {line["name"]} · řádek {if is_integer(line["position"]),
                              do: line["position"] + 1,
                              else: line["id"]} · {line["norm_quantity"]} {line["norm_unit"]} / základní dávka
                          </label>
                          <p>
                            Změna normy ovlivní příští nákup a náklady, také opětovný přepočet starších menu. Toto vaření ani finanční snímky se nezmění.
                          </p>
                        </section>
                      </section>
                      <button disabled={!@owned} class="btn min-h-12">Uložit poznámku a návrh</button>
                    </.form>
                  </section>
                </div>
              </.modal>
              <div :if={!@session.finished_at} class="flex flex-wrap gap-2 print:hidden">
                <button
                  :if={
                    is_nil(status(@session, step)) and is_integer(step["timer"]) and step["timer"] > 0
                  }
                  disabled={!@owned or @availability[step["id"]] != :ready}
                  class="btn btn-primary min-h-12"
                  phx-click="step"
                  phx-value-id={step["id"]}
                  phx-value-action="started"
                >Spustit proces · {duration(step["timer"])}</button>
                <button
                  :if={
                    status(@session, step) not in ~w(done skipped) and
                      (not is_nil(status(@session, step)) or (step["timer"] || 0) == 0)
                  }
                  disabled={
                    !@owned or
                      (is_nil(status(@session, step)) and @availability[step["id"]] != :ready)
                  }
                  class="btn btn-primary min-h-12"
                  phx-click="step"
                  phx-value-id={step["id"]}
                  phx-value-action="done"
                >Hotovo</button>
                <button
                  :if={
                    (status(@session, step) in ~w(started waiting) and
                       get_in(@session.state, ["timers", step["id"], "deadline"])) &&
                      @session.state["timers"][step["id"]]["deadline"] <= @now
                  }
                  disabled={!@owned}
                  class="btn min-h-12"
                  phx-click="timer"
                  phx-value-id={step["id"]}
                  phx-value-action="plus"
                >Ještě minutu</button>
              </div>

              <div class="cooking-note-entry print:hidden">
                <button
                  type="button"
                  class="recipe-quiet-action"
                  aria-haspopup="dialog"
                  phx-click={JS.push_focus() |> JS.exec("data-show", to: "##{step_dialog_id(step)}")}
                >Poznámka a další <.icon name="hero-ellipsis-horizontal" class="h-5 w-5" /></button>
              </div>
            </article>
          </div>
          <section class="hidden print:block space-y-3" id="cooking-print-plan">
            <article :for={step <- @session.snapshot["steps"]} class="break-inside-avoid">
              <h2 class="font-bold">
                {step["recipe"]} · {phase_label(step["phase"])} · {step["title"]}
              </h2>
              <p>
                {CozyCheckout.Cooking.StepText.scale(step["instruction"], @session.snapshot, step)}
              </p>
              <p :for={row <- step["ingredients"]}>
                {row["name"]} · {amount_label(row)} · {row[
                  "preparation"
                ]}
              </p>
              <p>{CozyCheckout.Cooking.StepText.scale(step["result"], @session.snapshot, step)}</p>
            </article>
          </section>

          <.modal id="cooking-information">
            <div class="recipe-workspace recipe-information">
              <h2 id="cooking-information-title" class="text-2xl font-bold">Nástroje vaření</h2>
              <p id="cooking-information-description" class="recipe-muted">
                Souhrn, změny pro příště a nastavení.
              </p>
              <section
                :if={(@session.state["step_notes"] || []) != []}
                id="cooking-improvements"
              >
                <h3 class="recipe-panel-title">Zkušenosti a změny pro příště</h3>
                <button type="button" class="btn min-h-12" phx-click="review_notes" disabled={!@owned}>Porovnat s aktuálním receptem</button>
                <.form
                  for={to_form(%{})}
                  id="accept-improvements"
                  phx-submit="accept_notes"
                  class="space-y-4"
                >
                  <div
                    :for={note <- @session.state["step_notes"] || []}
                    class="rounded border p-3 break-words"
                  >
                    <p>
                      {note["recipe_name"]} · {note["step_title"]} · {note["method_name"]}<br />
                      {note["text"]} · várka {note["batch"]} · {note["adults"]} dospělých + {note[
                        "children"
                      ]} dětí
                    </p>
                    <p :if={note["field"] == "quantity"}>{norm_context(@session, note)}</p>
                    <label
                      :if={note["field"] != "" and !note["applied"]}
                      class="flex min-h-12 items-center gap-3"
                    >
                      <input type="checkbox" name={"selected[#{note["id"]}]"} value="true" />
                      {field_label(note["field"])}: {proposal_label(note["field"], note["old"])} → {proposal_label(
                        note["field"],
                        note["new"]
                      )}
                    </label>
                    <p :if={Map.has_key?(note, "recorded_old")}>
                      Při vaření: {proposal_label(note["field"], note["recorded_old"])} · nyní v receptu: {proposal_label(
                        note["field"],
                        note["old"]
                      )}
                    </p>
                    <p :if={note["applied"]}>Uloženo do receptu</p>
                  </div>
                  <button class="btn btn-primary min-h-12" disabled={!@owned}>Uložit vybrané změny do receptu</button>
                  <p>
                    Uloží se pouze označené návrhy. Změněné parametry je nutné znovu ověřit při vaření.
                  </p>
                </.form>
              </section>
              <section id="cooking-plan">
                <h3 class="recipe-panel-title">Souhrn surovin a odhad</h3>
                <p :if={target_plan(@session)}>
                  {if elem(target_plan(@session), 1),
                    do: "Výdej je ohrožený; odhad dokončení",
                    else: "Orientační dokončení"}: {elem(target_plan(@session), 0)}
                </p>
                <p :if={!Enum.any?(@session.snapshot["steps"], & &1["unknown_time"])}>
                  Zbývá nejméně: {finish_time(@session)}
                </p>
                <p :if={Enum.any?(@session.snapshot["steps"], & &1["unknown_time"])}>
                  Čas dokončení nelze určit: některé doby nejsou zadané.
                </p>
                <p :if={Enum.any?(@session.snapshot["steps"], & &1["unknown_capacity"])}>
                  Kapacita vybavení není ověřená.
                </p>
                <div :for={c <- @session.snapshot["components"]} class="py-3">
                  <h2 class="font-bold">{c["name"]} · {c["method"]} · {c["batches"]} várek</h2>
                  <p :if={is_nil(c["batch_servings"])}>Kapacita várky nezadaná.</p>
                  <p :for={row <- c["lines"]}>
                    {row["name"]} · {amount_label(row)}
                    <span :if={row["notes"]}>· podklad: {row["notes"]}</span>
                  </p>
                </div>
                <details
                  :if={@session.state["replans"]}
                  id="cooking-replan-history"
                  phx-mounted={JS.ignore_attributes("open")}
                >
                  <summary>Předchozí množství zahájených a dokončených kroků</summary>
                  <div :for={revision <- @session.state["replans"]}>
                    <div :for={step <- revision["completed"]}>
                      <p>{step["title"]}</p>
                      <p :for={row <- step["ingredients"]}>
                        {row["name"]} · {Recipes.format_quantity(
                          Decimal.new(row["quantity"]),
                          row["unit"]
                        )}
                      </p>
                    </div>
                  </div>
                </details>
                <p :for={s <- @session.snapshot["steps"]}>
                  {duration(s["start"])} · {s["recipe"]} · {s["title"]}
                  <button
                    :if={!@session.finished_at}
                    class="btn min-h-12 print:hidden"
                    disabled={!@owned}
                    phx-click="order"
                    phx-value-id={s["id"]}
                    phx-value-direction="up"
                    aria-label="Dříve"
                  >↑</button>
                  <button
                    :if={!@session.finished_at}
                    class="btn min-h-12 print:hidden"
                    disabled={!@owned}
                    phx-click="order"
                    phx-value-id={s["id"]}
                    phx-value-direction="down"
                    aria-label="Později"
                  >↓</button>
                </p>
              </section>
              <section
                :if={!@session.finished_at and map_size(@session.state["steps"]) == 0}
                id="cooking-replan-settings"
                class="print:hidden"
              >
                <h3 class="recipe-panel-title">Změnit porce před zahájením práce</h3>
                <.form
                  for={to_form(%{}, as: :replan)}
                  id="cooking-replan"
                  phx-submit="replan"
                  class="space-y-3"
                >
                  <.input
                    type="number"
                    min="0"
                    name="replan[adults]"
                    value={@session.snapshot["adults"]}
                    label="Dospělí"
                  />
                  <.input
                    type="number"
                    min="0"
                    name="replan[children]"
                    value={@session.snapshot["children"]}
                    label="Děti"
                  />
                  <.input
                    type="number"
                    min="0"
                    max="100"
                    step="any"
                    name="replan[percent]"
                    value={Decimal.mult(Decimal.new(@session.snapshot["factor"]), 100)}
                    label="Dětská porce %"
                  />
                  <button class="btn" disabled={!@owned}>Přepočítat plán</button>
                </.form>
              </section>
              <section id="cooking-tools" class="print:hidden">
                <h3 class="recipe-panel-title">Nastavení</h3>
                <div class="flex flex-wrap gap-3">
                  <button type="button" data-cooking-print class="btn min-h-12">Tisk</button>
                  <button class="btn min-h-12" type="button" data-cooking-wake>Neuspávat displej</button>
                  <button class="btn min-h-12" type="button" data-cooking-sound>Zapnout a vyzkoušet zvuk</button>
                </div>
                <p>
                  Zvuk funguje na aktivní stránce. Zamčený telefon nebo stránka na pozadí nemusí upozornit.
                </p>
                <p>
                  Odchod nezastaví minutky. Návrat přes tuto adresu obnoví uložený stav; přístup zůstává chráněný PINem.
                </p>
              </section>
            </div>
          </.modal>
        </div>
      </div>
    </Layouts.app>
    """
  end
end
