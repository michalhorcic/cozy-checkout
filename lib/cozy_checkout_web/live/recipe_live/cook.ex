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
        waiting: false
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

        {:error, _} ->
          {:noreply, assign(socket, :error, "Chybí platný postup některé části podání.")}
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
        {:noreply, socket |> assign(:error, nil) |> load(session)}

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

  defp load(socket, session) do
    now =
      if session.finished_at,
        do: DateTime.to_unix(session.finished_at),
        else: session.state["paused_at"] || System.system_time(:second)

    available =
      if session.state["paused_at"],
        do: [],
        else:
          Planner.available(
            session.snapshot["steps"],
            session.state,
            now,
            session.snapshot["capacities"]
          )

    running =
      Enum.find(session.snapshot["steps"], fn step ->
        status = get_in(session.state, ["steps", step["id"], "status"])
        at = get_in(session.state, ["steps", step["id"], "at"])
        status == "started" and (is_nil(step["active"]) or at + step["active"] > now)
      end)

    focus = running || List.first(available)
    meantime = if running, do: List.first(available), else: Enum.at(available, 1)

    next_step =
      Enum.find(session.snapshot["steps"], fn step ->
        is_nil(get_in(session.state, ["steps", step["id"]])) and step != focus and
          step != meantime
      end)

    suggestions =
      if session.state["paused_at"],
        do: [],
        else:
          Planner.during_wait(
            session.snapshot["steps"],
            session.state,
            now,
            session.snapshot["capacities"]
          )

    {:ok, remaining} =
      Planner.remaining(
        session.snapshot["steps"],
        session.state,
        now,
        session.snapshot["capacities"]
      )

    assign(socket,
      session: session,
      suggestions: suggestions,
      remaining: remaining,
      focus: focus,
      meantime: meantime,
      next_step: next_step,
      available: available,
      now: now,
      owned: session.controller == socket.assigns.device
    )
  end

  defp parse_capacity(s) do
    case Integer.parse(s) do
      {n, ""} when n in 1..20 -> n
      _ -> nil
    end
  end

  defp equipment(recipes),
    do:
      recipes
      |> Enum.flat_map(& &1.methods)
      |> Enum.flat_map(& &1.document["steps"])
      |> Enum.flat_map(& &1["equipment"])
      |> Enum.uniq()

  defp status(session, step), do: get_in(session.state, ["steps", step["id"], "status"])
  defp phase_label("day_before"), do: "Den předem"
  defp phase_label("prepare"), do: "Před zapnutím sporáku"
  defp phase_label("cook"), do: "Během vaření"
  defp phase_label("serve"), do: "Výdej"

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
  defp duration(seconds), do: "#{ceil(seconds / 60)} min"

  defp grouped(session, phase) do
    steps =
      Enum.filter(session.snapshot["steps"], fn s ->
        if phase == "prepare", do: s["phase"] in ~w(day_before prepare), else: s["phase"] == phase
      end)

    if session.state["single_step"],
      do: steps |> Enum.reject(&(status(session, &1) in ~w(done skipped))) |> Enum.take(1),
      else: steps
  end

  defp target_label(value) when value in [nil, ""], do: nil

  defp target_label(value) do
    case NaiveDateTime.from_iso8601(value <> if(byte_size(value) == 16, do: ":00", else: "")) do
      {:ok, dt} -> Calendar.strftime(dt, "%d.%m. %Y %H:%M")
      _ -> value
    end
  end

  defp target_plan(session) do
    now =
      if session.finished_at,
        do: DateTime.to_unix(session.finished_at),
        else: session.state["paused_at"] || System.system_time(:second)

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
        session.state["paused_at"] || System.system_time(:second),
        session.snapshot["capacities"]
      )

    seconds = Enum.map(remaining, & &1["finish"]) |> Enum.max(fn -> 0 end)
    duration(seconds)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} food_section={:recipes}>
      <div id="cooking-workspace" phx-hook="CookingWorkspace" class="mx-auto max-w-5xl space-y-5">
        <p :if={@error} role="alert" class="text-red-700">{@error}</p>
        <div :if={!@session} class="space-y-5">
          <.link navigate={@back}>← Zpět</.link>
          <h1 class="text-2xl font-bold">{Enum.map_join(@recipes, " + ", & &1.name)}</h1>
          <.form
            for={to_form(@values, as: :cooking)}
            id="start-cooking"
            phx-submit="start"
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
              <details
                :if={
                  Enum.any?(recipe.methods, &(&1.status == "draft" or &1.document["questions"] != []))
                }
                id={"cooking-method-review-#{recipe.id}"}
                phx-mounted={JS.ignore_attributes("open")}
              >
                <summary>Postup k ověření</summary>
                <div :for={method <- recipe.methods}>
                  <p>{method.name}</p><p :for={q <- method.document["questions"]}>{q}</p>
                  <p :for={
                    issue <- CozyCheckout.Recipes.Procedure.issues(method.document, recipe.lines)
                  }>
                    {issue}
                  </p>
                </div>
              </details>
              <.input
                :if={recipe.methods != [] and length(recipe.methods) <= 30}
                name={"cooking[methods][#{recipe.id}]"}
                value={List.first(recipe.methods).id}
                type="select"
                label={recipe.name}
                options={
                  Enum.map(
                    recipe.methods,
                    &{&1.name <> if(&1.status == "draft", do: " · návrh", else: ""), &1.id}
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
                  :for={name <- equipment(@recipes)}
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
          <details :if={@recent != []} id="cooking-recent" phx-mounted={JS.ignore_attributes("open")}>
            <summary>Rozvařené plány</summary>
            <.link
              :for={s <- @recent}
              navigate={~p"/admin/cooking/#{s.id}"}
              class="block py-3 underline"
            >{Enum.map_join(s.snapshot["components"], " + ", & &1["name"])}</.link>
          </details>
        </div>
        <div :if={@session} class="space-y-5">
          <.link navigate={@session.snapshot["back"] || "/admin/recipes"}>← Zpět</.link>
          <div class="flex flex-wrap justify-between items-center gap-3">
            <h1 class="text-2xl font-bold">
              {Enum.map_join(@session.snapshot["components"], " + ", & &1["name"])}
            </h1>
            <button type="button" data-cooking-print class="btn print:hidden">Tisk</button>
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
          <nav class="flex gap-2 print:hidden">
            <button
              :for={
                {phase, label} <- [{"prepare", "Připravit"}, {"cook", "Vařit"}, {"serve", "Vydat"}]
              }
              phx-click="phase"
              phx-value-phase={phase}
              disabled={!@owned || @session.finished_at != nil}
              class={if @session.state["phase"] == phase, do: "btn btn-primary", else: "btn"}
            >{label}</button>
          </nav>
          <div :if={@session.state["phase"] == "cook"} class="space-y-3 print:hidden">
            <p :if={@focus}><strong>Teď</strong> · {@focus["title"]}</p>
            <p :if={@meantime}><strong>Mezitím</strong> · {@meantime["title"]}</p>
            <p :if={@next_step}><strong>Potom</strong> · {@next_step["title"]}</p>
            <button class="btn" phx-click="waiting">Co stihnu během čekání?</button>
            <p :for={step <- if(@waiting, do: @suggestions, else: [])}>
              {step["recipe"]} · {step["title"]} · {duration(step["active"])}
            </p>
            <p :if={@waiting && @suggestions == []}>
              Nejprve dokončete běžící práci nebo uvolněte vybavení.
            </p>
          </div>
          <div :if={map_size(@session.state["timers"]) > 0} id="cooking-timers" class="space-y-3">
            <div
              :for={{id, timer} <- @session.state["timers"]}
              class="flex flex-wrap items-center gap-3 rounded-lg bg-amber-50 p-4"
            >
              <strong>{timer["name"]}</strong>
              <span
                data-cooking-countdown
                data-deadline={timer["deadline"]}
                data-remaining={timer["remaining"]}
                data-paused-at={@session.state["paused_at"]}
              ></span>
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
                class="btn btn-sm print:hidden"
                disabled={!@owned || @session.finished_at != nil}
                phx-click="timer"
                phx-value-id={id}
                phx-value-action={action}
              >{label}</button>
            </div>
          </div>
          <div class="space-y-3">
            <article
              :for={step <- grouped(@session, @session.state["phase"])}
              id={"cooking-step-#{step["id"]}"}
              class="rounded-lg border bg-white p-4 space-y-2"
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
                {if status(@session, step) == "waiting", do: "Čeká", else: "Probíhá"}
              </p>
              <p>{step["instruction"]}</p>
              <div :for={row <- step["ingredients"]} class="font-medium">
                <p>
                  {row["name"]} · {amount_label(row)}<span :if={row["preparation"] != ""}> · {row[
                    "preparation"
                  ]}</span>
                </p>
                <span
                  :if={row["notes"] && !Regex.match?(~r/^[0-9]/u, row["notes"])}
                  class="text-sm font-normal"
                >{row["notes"]}</span>
              </div>
              <p :if={step["result"] != ""}>Cíl: {step["result"]}</p>
              <p :if={step["equipment"] != []}>{Enum.join(step["equipment"], ", ")}</p>
              <div :if={!@session.finished_at} class="flex flex-wrap gap-2 print:hidden">
                <button
                  :if={status(@session, step) == "started"}
                  disabled={!@owned}
                  class="btn"
                  phx-click="step"
                  phx-value-id={step["id"]}
                  phx-value-action="waiting"
                >Teď čeká</button>
                <button
                  :if={is_nil(status(@session, step))}
                  disabled={!@owned}
                  class="btn"
                  phx-click="step"
                  phx-value-id={step["id"]}
                  phx-value-action="started"
                >Začít</button>
                <button
                  :if={status(@session, step) not in ~w(done skipped)}
                  disabled={!@owned}
                  class="btn btn-primary"
                  phx-click="step"
                  phx-value-id={step["id"]}
                  phx-value-action="done"
                >Hotovo</button>
                <button
                  :if={step["timer"] && !Map.has_key?(@session.state["timers"], step["id"])}
                  disabled={!@owned}
                  class="btn"
                  phx-click="timer"
                  phx-value-id={step["id"]}
                  phx-value-action="start"
                >Spustit {duration(step["timer"])}</button>
                <details
                  id={"cooking-step-actions-#{@session.id}-#{step["id"]}"}
                  phx-mounted={JS.ignore_attributes("open")}
                >
                  <summary class="cursor-pointer p-3">Další</summary>
                  <button
                    disabled={!@owned}
                    class="btn"
                    phx-click="step"
                    phx-value-id={step["id"]}
                    phx-value-action="skipped"
                  >Přeskočit</button>
                  <button
                    disabled={!@owned}
                    class="btn"
                    phx-click="step"
                    phx-value-id={step["id"]}
                    phx-value-action="undo"
                  >Vrátit</button>
                </details>
              </div>
            </article>
          </div>
          <div :if={@session.state["phase"] == "serve"} class="space-y-3">
            <p :for={c <- @session.snapshot["components"]}>{c["cooking_notes"]["storage"]}</p>
            <.form for={to_form(%{}, as: :experience)} id="cooking-experience" phx-submit="note">
              <.input
                name="experience"
                value={@session.state["experience"]}
                type="textarea"
                label="Zkušenost pro příště"
              />
              <button disabled={!@owned} class="btn">Uložit poznámku</button>
            </.form>
            <button
              :for={c <- @session.snapshot["components"]}
              :if={@session.state["experience"] not in [nil, ""]}
              disabled={!@owned}
              class="btn"
              phx-click="promote"
              phx-value-id={c["id"]}
            >Přenést zkušenost do {c["name"]}</button>
            <button
              :if={!@session.finished_at}
              disabled={!@owned}
              class="btn btn-primary"
              phx-click="finish"
            >Dokončit vaření</button>
          </div>
          <section class="hidden print:block space-y-3" id="cooking-print-plan">
            <article :for={step <- @session.snapshot["steps"]} class="break-inside-avoid">
              <h2 class="font-bold">
                {step["recipe"]} · {phase_label(step["phase"])} · {step["title"]}
              </h2>
              <p>{step["instruction"]}</p>
              <p :for={row <- step["ingredients"]}>
                {row["name"]} · {amount_label(row)} · {row[
                  "preparation"
                ]}
              </p>
              <p>{step["result"]}</p>
            </article>
          </section>
          <details id="cooking-plan" phx-mounted={JS.ignore_attributes("open")}>
            <summary>Suroviny a celý plán</summary>
            <p :if={target_plan(@session)}>
              {if elem(target_plan(@session), 1),
                do: "Výdej je ohrožený; odhad dokončení",
                else: "Orientační dokončení"}: {elem(target_plan(@session), 0)}
            </p>
            <p>Zbývá nejméně: {finish_time(@session)}</p>
            <p :if={Enum.any?(@session.snapshot["steps"], & &1["unknown_time"])}>
              Některé časy nejsou zadané.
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
                class="btn btn-sm print:hidden"
                disabled={!@owned}
                phx-click="order"
                phx-value-id={s["id"]}
                phx-value-direction="up"
                aria-label="Dříve"
              >↑</button>
              <button
                :if={!@session.finished_at}
                class="btn btn-sm print:hidden"
                disabled={!@owned}
                phx-click="order"
                phx-value-id={s["id"]}
                phx-value-direction="down"
                aria-label="Později"
              >↓</button>
            </p>
          </details>
          <details
            :if={!@session.finished_at}
            id="cooking-replan-settings"
            phx-mounted={JS.ignore_attributes("open")}
            class="print:hidden"
          >
            <summary>Změnit porce a přeplánovat</summary>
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
              <button class="btn" disabled={!@owned}>Přepočítat plán; zachovat hotové kroky</button>
            </.form>
          </details>

          <div :if={!@session.finished_at} class="flex gap-3 print:hidden">
            <button
              class="btn"
              disabled={!@owned}
              phx-click={if @session.state["paused_at"], do: "resume", else: "pause"}
            >{if @session.state["paused_at"], do: "Pokračovat", else: "Pauza"}</button>
            <button class="btn" disabled={!@owned} phx-click="single_step">{if @session.state[
                                                                                 "single_step"
                                                                               ],
                                                                               do: "Celý postup",
                                                                               else: "Jeden krok"}</button>
            <button class="btn" type="button" data-cooking-wake>Neuspávat displej</button>
            <button class="btn" type="button" data-cooking-sound>Vyzkoušet zvuk</button>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end
end
