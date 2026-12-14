defmodule CozyCheckoutWeb.RecipeLive.Procedure do
  use CozyCheckoutWeb, :live_view
  alias CozyCheckout.{Recipes, Repo}
  alias CozyCheckout.Recipes.{Procedure, AI, AIRun}

  @impl true
  def mount(%{"id" => id}, _, socket) do
    if connected?(socket), do: Phoenix.PubSub.subscribe(CozyCheckout.PubSub, "recipe-ai:#{id}")
    recipe = Recipes.get_recipe!(id) |> Recipes.procedures()

    method = List.first(recipe.methods)

    {:ok,
     socket
     |> assign(
       page_title: "Postup",
       recipe: recipe,
       ingredient_queries: %{},
       related: [],
       related_query: "",
       method: method,
       runs: AI.runs(id),
       ai_run: nil,
       error: nil,
       dirty: false,
       issues: [],
       doc: if(method, do: method.document, else: Procedure.empty()),
       name: if(method, do: method.name, else: "Sporák"),
       status: if(method, do: method.status, else: "draft"),
       ai_instruction: "",
       web_url: Recipes.source_url(recipe) || "",
       ai_scope: nil
     )}
  end

  @impl true
  def handle_event("default_method", _, %{assigns: %{dirty: true}} = socket),
    do: {:noreply, assign(socket, :error, "Nejprve uložte nebo zahoďte změny.")}

  def handle_event("default_method", _, socket) do
    case Recipes.make_default_method(socket.assigns.recipe, socket.assigns.method) do
      {:ok, recipe} ->
        method = Enum.find(recipe.methods, &(&1.id == socket.assigns.method.id))
        {:noreply, assign(socket, recipe: recipe, method: method, error: nil)}

      {:error, _} ->
        {:noreply, assign(socket, :error, "Postupy se změnily. Otevřete editor znovu.")}
    end
  end

  def handle_event("archive_method", _, socket) do
    if socket.assigns.method do
      case Recipes.archive_method(socket.assigns.recipe, socket.assigns.method) do
        {:ok, _} ->
          recipe = Recipes.get_recipe!(socket.assigns.recipe.id) |> Recipes.procedures()

          {:noreply,
           assign(socket,
             recipe: recipe,
             method: nil,
             ai_run: nil,
             doc: Procedure.empty(),
             name: "Sporák",
             status: "draft"
           )}

        _ ->
          {:noreply, assign(socket, :error, "Postup se změnil. Otevřete jej znovu.")}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_event("ai_step", %{"id" => id}, socket) do
    if socket.assigns.method &&
         Enum.any?(socket.assigns.method.document["steps"], &(&1["id"] == id)) do
      {:noreply, assign(socket, :ai_scope, id)}
    else
      {:noreply, assign(socket, :error, "Nejprve uložte krok.")}
    end
  end

  def handle_event("retry_ai", %{"id" => id}, socket) do
    run = Repo.get!(AIRun, id)

    if run.recipe_id == socket.assigns.recipe.id do
      case AI.retry(run) do
        {:ok, _} ->
          {:noreply, assign(socket, :runs, AI.runs(run.recipe_id))}

        _ ->
          {:noreply,
           assign(
             socket,
             :error,
             "Návrh nelze opakovat; změnil se podklad nebo byl dosažen limit."
           )}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_event("search_related", %{"related_query" => query}, socket) do
    {:noreply,
     assign(socket, related_query: query, related: Recipes.search_recipes(query).recipes)}
  end

  def handle_event("recommend", %{"id" => id}, socket) do
    update_metadata(socket, %{"recommended_side_id" => if(id == "", do: nil, else: id)})
  end

  def handle_event("metadata", %{"metadata" => params}, socket) do
    update_metadata(socket, %{
      "cooking_notes" =>
        Map.merge(socket.assigns.recipe.cooking_notes, Map.take(params, ~w(storage assumptions)))
    })
  end

  def handle_event("variant", %{"variant_name" => name}, socket) do
    case Recipes.create_variant(socket.assigns.recipe, name) do
      {:ok, recipe} -> {:noreply, push_navigate(socket, to: ~p"/admin/recipes/#{recipe.id}/edit")}
      _ -> {:noreply, assign(socket, :error, "Variantu nelze založit. Zkontrolujte název.")}
    end
  end

  def handle_event("reorder", %{"id" => id, "before" => target}, socket) do
    steps = socket.assigns.doc["steps"]
    step = Enum.find(steps, &(&1["id"] == id))
    rest = Enum.reject(steps, &(&1["id"] == id))
    index = Enum.find_index(rest, &(&1["id"] == target))

    if step && index do
      {:noreply,
       assign(socket,
         doc:
           Map.put(
             socket.assigns.doc,
             "steps",
             reorder_steps(steps, List.insert_at(rest, index, step))
           ),
         dirty: true
       )}
    else
      {:noreply, socket}
    end
  end

  def handle_event("method", _, %{assigns: %{dirty: true}} = socket) do
    {:noreply, assign(socket, :error, "Nejprve uložte změny nebo je zahoďte.")}
  end

  def handle_event("discard", _, socket) do
    method = socket.assigns.method

    {:noreply,
     assign(socket,
       doc: if(method, do: method.document, else: Procedure.empty()),
       name: if(method, do: method.name, else: "Sporák"),
       status: if(method, do: method.status, else: "draft"),
       dirty: false,
       ai_run: nil,
       ai_scope: nil
     )}
  end

  def handle_event("method", %{"id" => id}, socket) do
    method = Enum.find(socket.assigns.recipe.methods, &(&1.id == id))

    {:noreply,
     assign(socket,
       method: method,
       ai_scope: nil,
       doc: if(method, do: method.document, else: Procedure.empty()),
       name: if(method, do: method.name, else: "Sporák"),
       status: if(method, do: method.status, else: "draft"),
       ai_run: nil,
       dirty: false,
       issues: [],
       error: nil
     )}
  end

  def handle_event("change", %{"procedure" => params}, socket) do
    doc = parse(params, socket.assigns.doc, socket.assigns.recipe.lines)

    {:noreply,
     assign(socket,
       doc: doc,
       ingredient_queries: params["ingredient_queries"] || socket.assigns.ingredient_queries,
       dirty: true,
       name: params["name"],
       status: params["status"],
       issues: Procedure.issues(doc, socket.assigns.recipe.lines)
     )}
  end

  def handle_event("add", _, socket) do
    doc =
      Map.update!(socket.assigns.doc, "steps", fn steps ->
        step = Procedure.step()

        step =
          if List.last(steps),
            do:
              Map.put(step, "after", [
                %{"id" => List.last(steps)["id"], "event" => "done", "delay" => 0}
              ]),
            else: step

        steps ++ [step]
      end)

    {:noreply, assign(socket, doc: doc, dirty: true)}
  end

  def handle_event("add_use", %{"step" => id, "line" => line_id}, socket) do
    if Enum.any?(socket.assigns.recipe.lines, &(&1.id == line_id)) do
      steps =
        Enum.map(socket.assigns.doc["steps"], fn step ->
          if step["id"] == id and not Enum.any?(step["uses"], &(&1["line_id"] == line_id)),
            do:
              Map.update!(
                step,
                "uses",
                &(&1 ++ [%{"line_id" => line_id, "share" => "0", "preparation" => ""}])
              ),
            else: step
        end)

      {:noreply, assign(socket, doc: Map.put(socket.assigns.doc, "steps", steps), dirty: true)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("clear_maximum", %{"id" => id}, socket) do
    steps =
      Enum.map(socket.assigns.doc["steps"], fn step ->
        if step["id"] == id, do: Map.put(step, "maximum", nil), else: step
      end)

    {:noreply, assign(socket, doc: Map.put(socket.assigns.doc, "steps", steps), dirty: true)}
  end

  def handle_event("sequential", _, socket) do
    {:noreply,
     assign(socket,
       doc: Map.put(socket.assigns.doc, "steps", sequential(socket.assigns.doc["steps"])),
       dirty: true
     )}
  end

  def handle_event("remaining", %{"step" => id, "line" => line_id}, socket) do
    other =
      socket.assigns.doc["steps"]
      |> Enum.reject(&(&1["id"] == id))
      |> Enum.flat_map(& &1["uses"])
      |> Enum.filter(&(&1["line_id"] == line_id))

    used =
      Enum.reduce(other, Decimal.new(0), fn row, total ->
        case Decimal.parse(row["share"]) do
          {share, ""} -> Decimal.add(total, share)
          _ -> total
        end
      end)

    share = Decimal.sub(1, used) |> to_string()

    steps =
      Enum.map(socket.assigns.doc["steps"], fn step ->
        if step["id"] == id do
          row =
            Map.merge(%{"line_id" => line_id, "preparation" => ""}, use_for(step, line_id))
            |> Map.put("share", share)

          Map.put(step, "uses", Enum.reject(step["uses"], &(&1["line_id"] == line_id)) ++ [row])
        else
          step
        end
      end)

    {:noreply, assign(socket, doc: Map.put(socket.assigns.doc, "steps", steps), dirty: true)}
  end

  def handle_event("remove", %{"id" => id}, socket) do
    doc =
      Map.update!(socket.assigns.doc, "steps", fn steps ->
        steps
        |> Enum.reject(&(&1["id"] == id))
        |> Enum.map(
          &Map.update!(&1, "after", fn deps -> Enum.reject(deps, fn d -> d["id"] == id end) end)
        )
      end)

    {:noreply, assign(socket, doc: doc, dirty: true)}
  end

  def handle_event("move", %{"id" => id, "direction" => direction}, socket) do
    steps = socket.assigns.doc["steps"]
    i = Enum.find_index(steps, &(&1["id"] == id))
    j = if direction == "up", do: i - 1, else: i + 1

    steps =
      if j >= 0 and j < length(steps),
        do:
          steps |> List.replace_at(i, Enum.at(steps, j)) |> List.replace_at(j, Enum.at(steps, i)),
        else: steps

    {:noreply,
     assign(socket,
       doc:
         Map.put(socket.assigns.doc, "steps", reorder_steps(socket.assigns.doc["steps"], steps)),
       dirty: true
     )}
  end

  def handle_event("save", %{"procedure" => params}, socket) do
    doc = parse(params, socket.assigns.doc, socket.assigns.recipe.lines)
    a = socket.assigns

    result =
      if a.ai_run do
        AI.accept(a.ai_run, a.recipe, a.method, doc, params["name"])
      else
        Recipes.save_method(a.recipe, a.method, %{
          "name" => params["name"],
          "status" => params["status"],
          "document" => doc
        })
      end

    case result do
      {:ok, method} ->
        {:noreply,
         socket
         |> assign(
           method: method,
           recipe: Recipes.get_recipe!(a.recipe.id) |> Recipes.procedures(),
           doc: method.document,
           name: method.name,
           status: method.status,
           dirty: false,
           ai_scope: nil,
           ai_run: nil,
           error: nil
         )
         |> put_flash(:success, "Postup uložen")}

      {:error, _} ->
        {:noreply,
         assign(
           socket,
           :error,
           "Postup nelze uložit. Zkontrolujte vazby, množství a změny v jiném okně."
         )}
    end
  end

  def handle_event("ai", _, %{assigns: %{dirty: true, doc: %{"steps" => [_ | _]}}} = socket),
    do: {:noreply, assign(socket, :error, "Před generováním nejprve uložte změny postupu.")}

  def handle_event("ai", %{"ai" => params}, socket) do
    case AI.enqueue(
           socket.assigns.recipe,
           socket.assigns.method,
           params["intent"],
           "Metoda: " <> socket.assigns.name <> ". " <> (params["instruction"] || ""),
           socket.assigns.ai_scope,
           String.trim(params["url"] || "")
         ) do
      {:ok, _} ->
        {:noreply, assign(socket, :runs, AI.runs(socket.assigns.recipe.id))}

      {:error, :unsafe_url} ->
        {:noreply, assign(socket, :error, CozyCheckout.Recipes.WebSource.message(:unsafe_url))}

      {:error, :input_limit} ->
        {:noreply,
         assign(
           socket,
           :error,
           "Podklady jsou příliš dlouhé. Zkraťte zadání nebo poznámky receptu."
         )}

      {:error, _} ->
        {:noreply, assign(socket, :error, "AI není dostupná nebo byl dosažen limit.")}
    end
  end

  def handle_event("refresh", _, socket),
    do: {:noreply, assign(socket, :runs, AI.runs(socket.assigns.recipe.id))}

  def handle_event("review", %{"id" => id}, socket) do
    run = Repo.get!(AIRun, id)

    if (not socket.assigns.dirty or socket.assigns.doc["steps"] == []) and
         run.recipe_id == socket.assigns.recipe.id and
         run.status == "ready" and
         run.input["recipe_revision"] == socket.assigns.recipe.lock_version do
      method = Enum.find(socket.assigns.recipe.methods, &(&1.id == run.input["method_id"]))

      {:noreply,
       assign(socket,
         ai_run: run,
         method: method,
         doc: run.result,
         name: if(method, do: method.name, else: socket.assigns.name),
         status: "reviewed",
         issues: Procedure.issues(run.result, socket.assigns.recipe.lines)
       )}
    else
      {:noreply,
       assign(socket, :error, "Návrh je zastaralý nebo máte neuložené změny. Nejprve je uložte.")}
    end
  end

  @impl true
  def handle_info({:recipe_ai_changed, id}, socket) do
    if id == socket.assigns.recipe.id,
      do: {:noreply, assign(socket, :runs, AI.runs(id))},
      else: {:noreply, socket}
  end

  defp update_metadata(socket, attrs) do
    if attrs["recommended_side_id"] == socket.assigns.recipe.id do
      {:noreply, assign(socket, :error, "Vyberte jiný recept.")}
    else
      case Recipes.update_recipe(socket.assigns.recipe, attrs) do
        {:ok, recipe} ->
          {:noreply, assign(socket, recipe: Recipes.procedures(recipe), error: nil)}

        _ ->
          {:noreply, assign(socket, :error, "Recept se změnil; otevřete jej znovu.")}
      end
    end
  end

  defp parse(params, old, lines) do
    steps =
      Enum.map(old["steps"], fn step ->
        p = get_in(params, ["steps", step["id"]]) || %{}

        step =
          Enum.reduce(~w(title instruction phase result), step, fn key, acc ->
            Map.put(acc, key, p[key] || acc[key])
          end)

        step =
          Enum.reduce(~w(active wait maximum timer), step, fn key, acc ->
            value =
              cond do
                Map.has_key?(p, key <> "_min") or Map.has_key?(p, key <> "_sec") ->
                  parse_duration(p[key <> "_min"], p[key <> "_sec"])

                Map.has_key?(p, key) ->
                  if(p[key] in [nil, ""], do: nil, else: integer(p[key]))

                true ->
                  acc[key]
              end

            Map.put(acc, key, value)
          end)

        uses =
          (p["uses"] || %{})
          |> Enum.flat_map(fn {id, u} ->
            line = Enum.find(lines, &(&1.id == id))
            previous = use_for(step, id)

            share =
              cond do
                Map.has_key?(u, "quantity") and u["quantity"] in [nil, ""] ->
                  nil

                Map.has_key?(u, "quantity") and line ->
                  quantity_share(u["quantity"], line, previous)

                true ->
                  u["share"]
              end

            if share in [nil, ""],
              do: [],
              else: [
                %{
                  "line_id" => id,
                  "share" => share,
                  "preparation" => u["preparation"] || ""
                }
              ]
          end)

        deps =
          (p["after"] || %{})
          |> Enum.flat_map(fn {id, d} ->
            if d["enabled"] == "true",
              do: [%{"id" => id, "event" => d["event"] || "done", "delay" => integer(d["delay"])}],
              else: []
          end)

        parameters =
          Map.merge(
            step["parameters"] || %{},
            Map.take(p["parameters"] || %{}, ~w(temperature core_temperature mode humidity tip))
          )
          |> Map.reject(fn {_, value} -> value == "" end)

        step =
          if parameters == %{},
            do: Map.delete(step, "parameters"),
            else: Map.put(step, "parameters", parameters)

        step
        |> Map.put("uses", uses)
        |> Map.put("after", deps)
        |> Map.put(
          "equipment",
          String.split(p["equipment"] || "", ",", trim: true) |> Enum.map(&String.trim/1)
        )
      end)

    exceptions =
      (params["exceptions"] || %{})
      |> Enum.flat_map(fn {id, reason} ->
        if String.trim(reason) == "", do: [], else: [%{"line_id" => id, "reason" => reason}]
      end)

    Map.merge(old, %{
      "steps" => steps,
      "verified_for" => params["verified_for"] || "",
      "exceptions" => exceptions,
      "batch_servings" =>
        if(params["batch_servings"] in [nil, ""],
          do: nil,
          else: integer(params["batch_servings"])
        ),
      "questions" => String.split(params["questions"] || "", "\n", trim: true)
    })
  end

  defp sequential(steps) do
    Enum.with_index(steps)
    |> Enum.map(fn {step, index} ->
      deps =
        if index == 0,
          do: [],
          else: [%{"id" => Enum.at(steps, index - 1)["id"], "event" => "done", "delay" => 0}]

      Map.put(step, "after", deps)
    end)
  end

  defp reorder_steps(old, ordered) do
    if Enum.map(old, & &1["after"]) == Enum.map(sequential(old), & &1["after"]),
      do: sequential(ordered),
      else: ordered
  end

  defp available_lines(lines, step, query) do
    Enum.filter(lines, fn line ->
      use_for(step, line.id) == %{} and
        String.contains?(Recipes.normalize(line.ingredient.name), Recipes.normalize(query || ""))
    end)
    |> Enum.take(10)
  end

  defp quantity_share(value, line, previous) do
    with {amount, ""} <- Decimal.parse(String.replace(value, ",", ".")) do
      old = previous["share"]

      cond do
        old && Decimal.equal?(amount, Decimal.mult(line.quantity, old)) ->
          old

        Decimal.equal?(line.quantity, 0) ->
          if Decimal.equal?(amount, 0), do: "0", else: "invalid"

        true ->
          share = Decimal.div(amount, line.quantity)

          if Decimal.equal?(Decimal.mult(share, line.quantity), amount),
            do: to_string(share),
            else: "invalid"
      end
    else
      _ -> "invalid"
    end
  end

  defp quantity_for(step, line) do
    case use_for(step, line.id)["share"] do
      nil ->
        ""

      value ->
        case Decimal.parse(value) do
          {share, ""} -> Decimal.mult(line.quantity, share) |> to_string()
          _ -> ""
        end
    end
  end

  defp parse_duration(minutes, seconds) when minutes in [nil, ""] and seconds in [nil, ""],
    do: nil

  defp parse_duration(minutes, seconds) do
    with {m, ""} when m >= 0 <- Integer.parse(if(minutes in [nil, ""], do: "0", else: minutes)),
         {s, ""} when s in 0..59 <-
           Integer.parse(if(seconds in [nil, ""], do: "0", else: seconds)) do
      m * 60 + s
    else
      _ -> -1
    end
  end

  defp integer(s) do
    case Integer.parse(s || "0") do
      {n, ""} -> n
      _ -> 0
    end
  end

  defp exception_for(doc, id),
    do: Enum.find(doc["exceptions"] || [], &(&1["line_id"] == id)) || %{}

  defp use_for(step, id), do: Enum.find(step["uses"], &(&1["line_id"] == id)) || %{}
  defp dep_for(step, id), do: Enum.find(step["after"], &(&1["id"] == id)) || %{}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} food_section={:recipes}>
      <div class="recipe-workspace mx-auto max-w-4xl space-y-6">
        <.link navigate={~p"/admin/recipes/#{@recipe.id}"}>← {@recipe.name}</.link>
        <h1 class="text-2xl font-bold">Postup</h1>
        <div class="flex flex-wrap gap-2">
          <button
            :for={m <- @recipe.methods}
            type="button"
            class="btn"
            phx-click="method"
            phx-value-id={m.id}
          >{m.name}</button>
          <button type="button" class="btn" phx-click="method" phx-value-id="">+ Metoda</button>
        </div>
        <button :if={@method} type="button" class="btn min-h-12" phx-click="default_method">Použít tuto metodu jako výchozí</button>
        <button :if={@dirty} type="button" class="btn" phx-click="discard">Zahodit neuložené změny</button>
        <p :if={@error} role="alert" class="text-red-700">{@error}</p>
        <.form
          for={to_form(%{}, as: :procedure)}
          id="procedure-editor"
          phx-hook="ProcedureOrder"
          data-dirty={to_string(@dirty)}
          phx-change="change"
          phx-submit="save"
          class="space-y-4"
        >
          <div class="grid gap-3 sm:grid-cols-2">
            <.input name="procedure[name]" value={@name} label="Metoda" />
            <.input
              name="procedure[status]"
              value={@status}
              type="select"
              label="Stav"
              options={[{"Návrh", "draft"}, {"Zkontrolováno", "reviewed"}, {"Vyzkoušeno", "tried"}]}
            />
          </div>
          <div
            :for={{step, i} <- Enum.with_index(@doc["steps"])}
            id={"editor-step-#{step["id"]}"}
            data-procedure-step={step["id"]}
            draggable="true"
            class="rounded-lg border bg-white p-4 space-y-3"
          >
            <div class="flex items-center justify-between gap-2">
              <span>{i + 1}.
              <span :if={@ai_run} class="text-sm">{if step["origin"] == "source",
                do: "Převzato z podkladu",
                else: "Doplněno AI"}</span></span>
              <div class="flex gap-2">
                <button
                  type="button"
                  class="btn btn-sm"
                  phx-click="move"
                  phx-value-id={step["id"]}
                  phx-value-direction="up"
                  aria-label="Posunout nahoru"
                >↑</button>
                <button
                  type="button"
                  class="btn btn-sm"
                  phx-click="move"
                  phx-value-id={step["id"]}
                  phx-value-direction="down"
                  aria-label="Posunout dolů"
                >↓</button>
                <button type="button" class="btn btn-sm" phx-click="remove" phx-value-id={step["id"]}>Odebrat</button>
              </div>
            </div>
            <.input
              name={"procedure[steps][#{step["id"]}][title]"}
              value={step["title"]}
              label="Název"
            />
            <.input
              name={"procedure[steps][#{step["id"]}][instruction]"}
              value={step["instruction"]}
              type="textarea"
              label="Pokyn"
            />
            <details
              id={"procedure-step-options-#{@method && @method.id || "draft"}-#{step["id"]}"}
              phx-mounted={JS.ignore_attributes("open")}
            >
              <summary class="cursor-pointer">Čas, suroviny a návaznosti</summary>
              <button type="button" class="btn" phx-click="ai_step" phx-value-id={step["id"]}>Vybrat pro zpřesnění AI</button>
              <div class="mt-3 space-y-3">
                <.input
                  name={"procedure[steps][#{step["id"]}][phase]"}
                  value={step["phase"]}
                  type="select"
                  label="Fáze"
                  options={[
                    {"Den předem", "day_before"},
                    {"Před zapnutím sporáku", "prepare"},
                    {"Během vaření", "cook"},
                    {"Výdej", "serve"}
                  ]}
                />
                <div :for={
                  {key, label} <- [
                    {"active", "Práce"},
                    {"wait", "Proces / čekání"},
                    {"timer", "Připomenout kontrolu za"}
                  ]
                }>
                  <p>{label}</p>
                  <div class="grid grid-cols-2 gap-3">
                    <.input
                      name={"procedure[steps][#{step["id"]}][#{key}_min]"}
                      value={if is_integer(step[key]), do: div(step[key], 60)}
                      type="number"
                      min="0"
                      label="Minuty"
                    />
                    <.input
                      name={"procedure[steps][#{step["id"]}][#{key}_sec]"}
                      value={if is_integer(step[key]), do: rem(step[key], 60)}
                      type="number"
                      min="0"
                      max="59"
                      label="Sekundy"
                    />
                  </div>
                </div>
                <.input
                  :for={
                    {key, label} <- [
                      {"temperature", "Teplota zařízení (°C)"},
                      {"core_temperature", "Cílová teplota jádra (°C)"},
                      {"humidity", "Vlhkost (%)"},
                      {"mode", "Režim zařízení"},
                      {"tip", "Rada pro příště"}
                    ]
                  }
                  name={"procedure[steps][#{step["id"]}][parameters][#{key}]"}
                  value={get_in(step, ["parameters", key])}
                  label={label}
                />
                <.input
                  name={"procedure[steps][#{step["id"]}][result]"}
                  value={step["result"]}
                  label="Očekávaný výsledek"
                />
                <.input
                  name={"procedure[steps][#{step["id"]}][equipment]"}
                  value={Enum.join(step["equipment"], ", ")}
                  label="Vybavení (oddělit čárkou)"
                />
                <div
                  :for={line <- Enum.filter(@recipe.lines, &(use_for(step, &1.id) != %{}))}
                  class="grid gap-2 sm:grid-cols-[1fr_6rem_1fr] items-center"
                >
                  <span>{line.ingredient.name} · řádek {Enum.find_index(
                    @recipe.lines,
                    &(&1.id == line.id)
                  ) + 1}</span>
                  <button
                    type="button"
                    class="btn min-h-12"
                    phx-click="remaining"
                    phx-value-step={step["id"]}
                    phx-value-line={line.id}
                  >Vše zbývající</button>
                  <.input
                    name={"procedure[steps][#{step["id"]}][uses][#{line.id}][quantity]"}
                    value={quantity_for(step, line)}
                    label={"Množství z #{line.quantity} #{line.unit}"}
                  />
                  <.input
                    name={"procedure[steps][#{step["id"]}][uses][#{line.id}][preparation]"}
                    value={use_for(step, line.id)["preparation"]}
                    label="Úprava"
                  />
                </div>
                <section id={"ingredient-add-#{step["id"]}"}>
                  <h3 class="recipe-panel-title">
                    Přidat surovinu ze základní dávky
                  </h3>
                  <.input
                    name={"procedure[ingredient_queries][#{step["id"]}]"}
                    value={@ingredient_queries[step["id"]]}
                    label="Hledat surovinu"
                  />
                  <button
                    :for={
                      line <- available_lines(@recipe.lines, step, @ingredient_queries[step["id"]])
                    }
                    type="button"
                    class="btn min-h-12 m-1"
                    phx-click="add_use"
                    phx-value-step={step["id"]}
                    phx-value-line={line.id}
                  >
                    {line.ingredient.name} · řádek {Enum.find_index(
                      @recipe.lines,
                      &(&1.id == line.id)
                    ) + 1} · {line.quantity} {line.unit}
                  </button>
                  <p>
                    Zobrazeno nejvýše 10 výsledků. Pro další řádky upřesněte hledání. Prázdné množství surovinu z kroku odebere.
                  </p>
                </section>
                <p :if={step["maximum"]} class="text-amber-800">
                  Dřívější limit čekání {div(step["maximum"], 60)} min {rem(step["maximum"], 60)} s se nevyhodnocuje jako alarm.
                  <button
                    type="button"
                    class="btn min-h-12"
                    phx-click="clear_maximum"
                    phx-value-id={step["id"]}
                  >Zrušit uložený limit</button>
                </p>
                <section id={"dependencies-#{step["id"]}"}>
                  <h3 class="recipe-panel-title">
                    Pokročilé návaznosti · {length(step["after"])} vazeb
                  </h3>
                  <div
                    :for={prev <- Enum.reject(@doc["steps"], &(&1["id"] == step["id"]))}
                    class="grid gap-2 sm:grid-cols-3 items-center"
                  >
                    <.input
                      type="checkbox"
                      name={"procedure[steps][#{step["id"]}][after][#{prev["id"]}][enabled]"}
                      checked={dep_for(step, prev["id"]) != %{}}
                      label={prev["title"]}
                    />
                    <.input
                      type="select"
                      name={"procedure[steps][#{step["id"]}][after][#{prev["id"]}][event]"}
                      value={dep_for(step, prev["id"])["event"] || "done"}
                      options={[{"Po dokončení", "done"}, {"Po zahájení", "started"}]}
                    />
                    <.input
                      type="number"
                      min="0"
                      name={"procedure[steps][#{step["id"]}][after][#{prev["id"]}][delay]"}
                      value={dep_for(step, prev["id"])["delay"] || 0}
                      label="Prodleva (s)"
                    />
                  </div>
                </section>
              </div>
            </details>
          </div>
          <button type="button" class="btn min-h-12" phx-click="add">+ Krok</button>
          <section id="procedure-ordering">
            <h3 class="recipe-panel-title">Návaznosti a běžné pořadí</h3>
            <p>
              Běžné kroky následují po sobě a při přesunu mění návaznosti. Pokročilé souběžné vazby se zachovávají; upravte je u kroku.
            </p>
            <button
              type="button"
              class="btn"
              phx-click="sequential"
              data-confirm="Nahradit všechny pokročilé návaznosti běžným pořadím?"
            >Použít běžné pořadí</button>
          </section>
          <section id="procedure-checks">
            <h3 class="recipe-panel-title">Kontrola a další informace</h3>
            <p :for={proposal <- @doc["ingredient_proposals"]} class="text-amber-800">
              Návrh změny surovin (nepřebírá se): {proposal}
            </p>
            <p :for={issue <- @issues} class="text-amber-800">{issue}</p>
            <.input
              :for={line <- @recipe.lines}
              name={"procedure[exceptions][#{line.id}]"}
              value={exception_for(@doc, line.id)["reason"]}
              label={"Výjimka: #{line.ingredient.name}"}
            />
            <p :for={question <- @doc["questions"]} class="text-amber-800">
              Potřebuje rozhodnutí: {question}
            </p>
            <.input
              type="textarea"
              name="procedure[questions]"
              value={Enum.join(@doc["questions"], "\n")}
              label="Potřebuje rozhodnutí (každý bod na řádek)"
            />
            <.input
              name="procedure[batch_servings]"
              value={@doc["batch_servings"]}
              type="number"
              min="1"
              label="Dospělých porcí na jednu várku (volitelné)"
            />
            <.input
              name="procedure[verified_for]"
              value={@doc["verified_for"]}
              label="Ověřeno pro dávku a vybavení"
            />
          </section>
          <button class="btn btn-primary sticky bottom-3 z-10 min-h-12" type="submit">{if @ai_run,
            do: "Převzít zkontrolovaný postup",
            else: "Uložit postup"}</button>
        </.form>
        <details
          id="procedure-tools"
          class="recipe-disclosure"
          phx-mounted={JS.ignore_attributes("open")}
        >
          <summary>
            Další nástroje receptu
            <span class="recipe-panel-hint">Informace, varianty a AI návrhy</span>
          </summary>
          <div class="recipe-panel-stack">
            <section id="procedure-additional">
              <h2 class="recipe-panel-title">Další informace a varianty</h2>
              <button :if={@method} type="button" class="btn" phx-click="archive_method">Archivovat tuto metodu</button>
              <.form
                for={to_form(%{}, as: :metadata)}
                id="recipe-cooking-metadata"
                phx-submit="metadata"
                class="space-y-3 py-3"
              >
                <.input
                  type="textarea"
                  name="metadata[storage]"
                  value={@recipe.cooking_notes["storage"]}
                  label="Skladování a výdej"
                />
                <.input
                  type="textarea"
                  name="metadata[assumptions]"
                  value={@recipe.cooking_notes["assumptions"]}
                  label="Provozní předpoklady"
                />
                <p :for={experience <- @recipe.cooking_notes["experiences"] || []}>
                  {experience["text"]}
                </p>
                <button class="btn">Uložit informace</button>
              </.form>
              <.form for={%{}} id="related-recipe-search" phx-change="search_related">
                <.input
                  name="related_query"
                  value={@related_query}
                  phx-debounce="250"
                  label="Doporučená příloha — hledat recept"
                />
              </.form>
              <button
                :for={r <- @related}
                type="button"
                class="btn my-1"
                phx-click="recommend"
                phx-value-id={r.id}
              >{r.name}</button>
              <button
                :if={@recipe.recommended_side_id}
                type="button"
                class="btn"
                phx-click="recommend"
                phx-value-id=""
              >Zrušit doporučenou přílohu</button>
              <.form for={%{}} id="recipe-variant" phx-submit="variant" class="space-y-3 py-3">
                <.input name="variant_name" value="" label="Název samostatné varianty" />
                <button class="btn">Založit variantu</button>
              </.form>
            </section>
            <section id="procedure-ai">
              <h2 class="recipe-panel-title">AI návrh</h2>
              <p :if={@ai_scope}>
                Zpřesnit vybraný krok: {Enum.find(@doc["steps"], &(&1["id"] == @ai_scope))["title"]}
              </p>
              <.form for={to_form(%{}, as: :ai)} id="recipe-ai" phx-submit="ai" class="space-y-3 py-3">
                <.input
                  type="select"
                  name="ai[intent]"
                  value="organize"
                  options={[
                    {"Uspořádat poznámky", "organize"},
                    {"Doplnit chybějící postup", "missing"},
                    {"Zpřesnit tuto metodu", "refine"}
                  ]}
                />
                <.input
                  type="url"
                  name="ai[url]"
                  value={@web_url}
                  label="Odkaz na recept"
                  placeholder="https://…"
                />
                <.input
                  type="textarea"
                  name="ai[instruction]"
                  value=""
                  label="Vložený postup nebo zadání"
                />
                <button type="submit" class="btn">Navrhnout</button>
              </.form>
              <button type="button" class="btn" phx-click="refresh">Obnovit výsledky</button>
              <div :for={run <- @runs} class="flex flex-wrap items-start gap-3 py-2">
                <span>{case run.status do
                  "queued" -> "Čeká"
                  "running" -> "Připravuji návrh"
                  "ready" -> "Připraveno"
                  "stale" -> "Podklad se změnil"
                  "accepted" -> "Převzato"
                  _ -> "Nepodařilo se"
                end}</span>
                <details
                  :if={run.input["web_source"]}
                  id={"procedure-web-source-#{run.id}"}
                  phx-mounted={JS.ignore_attributes("open")}
                  class="w-full min-w-0 text-sm"
                >
                  <summary>Podklad z webu</summary>
                  <a
                    href={run.input["web_source"]["url"]}
                    target="_blank"
                    rel="noopener noreferrer"
                    class="underline"
                  >Zdroj receptu</a>
                  <p class="whitespace-pre-line break-words">{run.input["web_source"]["text"]}</p>
                </details>
                <button
                  :if={run.status == "failed"}
                  type="button"
                  class="btn"
                  phx-click="retry_ai"
                  phx-value-id={run.id}
                >Opakovat placený požadavek</button><span :if={run.error}>{run.error}</span>
                <button
                  :if={run.status == "ready"}
                  type="button"
                  class="btn"
                  phx-click="review"
                  phx-value-id={run.id}
                >Zkontrolovat</button>
              </div>
            </section>
            <section id="procedure-source-notes">
              <h3 class="recipe-panel-title">Původní poznámky</h3><p class="whitespace-pre-line">
                {@recipe.notes}
              </p>
            </section>
          </div>
        </details>
      </div>
    </Layouts.app>
    """
  end
end
