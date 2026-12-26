defmodule CozyCheckoutWeb.RecipePrintComponents do
  use CozyCheckoutWeb, :html

  attr :recipe, :any, required: true
  attr :timings, :map, required: true

  def recipe_directions(assigns) do
    ~H"""
    <section :if={@recipe.methods != []} class="recipe-directions">
      <h2 class="font-bold">Postup</h2>
      <section
        :for={method <- @recipe.methods}
        id={"recipe-method-#{method.id}"}
      >
        <h3 class="recipe-panel-title">
          {method.name} · {case method.status do
            "tried" -> "Vyzkoušeno"
            "reviewed" -> "Zkontrolováno"
            _ -> "Návrh"
          end}
        </h3>
        <p class="py-2 text-sm">
          Práce {time_label(@timings[method.id].active)} · čekání {time_label(
            @timings[method.id].wait
          )} · nejdříve {time_label(@timings[method.id].earliest)}
        </p>
        <p :if={method.document["verified_for"] != ""} class="text-sm">
          Ověřeno pro: {method.document["verified_for"]}
        </p>
        <div class="recipe-direction-list">
          <p :for={step <- method.document["steps"]} class="recipe-direction">
            <strong>{step["title"]}</strong>
            {step["instruction"]}
            <span :if={get_in(step, ["parameters", "temperature"]) not in [nil, ""]}> · {step[
              "parameters"
            ]["temperature"]} °C zařízení</span>
            <span :if={get_in(step, ["parameters", "mode"]) not in [nil, ""]}> · {step[
              "parameters"
            ]["mode"]}</span>
            <span :if={get_in(step, ["parameters", "core_temperature"]) not in [nil, ""]}> · jádro {step[
              "parameters"
            ]["core_temperature"]} °C</span>
            <span :if={get_in(step, ["parameters", "humidity"]) not in [nil, ""]}> · vlhkost {step[
              "parameters"
            ]["humidity"]} %</span>
            <span :if={get_in(step, ["parameters", "tip"]) not in [nil, ""]} class="block">Rada: {step[
              "parameters"
            ]["tip"]}</span>
          </p>
        </div>
      </section>
    </section>
    <section :if={@recipe.methods == []} class="recipe-directions recipe-missing-method">
      <.icon name="hero-book-open" class="h-8 w-8 text-tertiary-500" />
      <h2 class="mt-4 font-bold">Postup zatím chybí</h2>
      <p class="recipe-muted">
        Suroviny už máte. Doplňte postup a recept vás příště provede vařením.
      </p>
      <.link navigate={~p"/admin/recipes/#{@recipe.id}/procedure"} class="btn mt-4">Doplnit postup</.link>
    </section>
    """
  end

  defp time_label(nil), do: "nezadaná"
  defp time_label(seconds), do: "#{div(seconds, 60)} min #{rem(seconds, 60)} s"
end
