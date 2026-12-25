defmodule CozyCheckoutWeb.MealComponents do
  use CozyCheckoutWeb, :html

  def meal_plan_options do
    [
      {"Stravování nevyplněno", ""},
      {"Bez stravy", "none"},
      {"Polopenze", "half_board"},
      {"Plná penze", "full_board"}
    ]
  end

  def meal_options, do: [{"Snídaně", "breakfast"}, {"Oběd", "lunch"}, {"Večeře", "dinner"}]

  def meal_plan_label(plan) do
    Enum.find_value(meal_plan_options(), "Stravování nevyplněno", fn {label, value} ->
      if value == plan, do: label
    end)
  end

  def meal_label(meal) do
    Enum.find_value(meal_options(), "—", fn {label, value} -> if value == meal, do: label end)
  end

  attr :id, :string, required: true
  attr :counts, :map, required: true
  attr :incomplete, :boolean, default: false

  def portion_count(assigns) do
    ~H"""
    <div id={@id} class="mb-2 text-sm text-primary-500">
      <span class="font-semibold">{@counts.total} porcí</span>
      <span class="block text-xs text-primary-400">
        {@counts.adults} dospělí · {@counts.children} děti
      </span>
      <span :if={@incomplete} class="block text-xs font-semibold text-warning">
        Neúplný součet
      </span>
    </div>
    """
  end

  attr :bookings, :list, required: true

  def incomplete_catering_notice(assigns) do
    ~H"""
    <aside
      :if={@bookings != []}
      id="incomplete-catering"
      class="mb-6 rounded-lg border border-warning bg-warning-light p-4 text-primary-500"
      aria-label="Neúplné údaje o stravování"
    >
      <p class="font-semibold">Počty porcí nejsou úplné</p>
      <p class="mt-1 text-sm">
        Tyto rezervace nemají úplné údaje o stravování a nejsou zahrnuty do součtů:
      </p>
      <ul class="mt-2 space-y-1">
        <li :for={booking <- @bookings}>
          <.link
            id={"incomplete-catering-#{booking.id}"}
            navigate={~p"/admin/bookings/#{booking.id}/edit"}
            class="text-sm underline hover:text-tertiary-600"
          >
            {booking.guest.name} ({Calendar.strftime(booking.check_in_date, "%d.%m. %Y")} – {if booking.check_out_date,
              do: Calendar.strftime(booking.check_out_date, "%d.%m. %Y"),
              else: "odjezd nevyplněn"})
          </.link>
        </li>
      </ul>
    </aside>
    """
  end

  attr :id, :string, required: true
  attr :groups, :list, required: true
  attr :portion_settings, :map, required: true

  def group_menus(assigns) do
    ~H"""
    <div :if={@groups != []} id={@id} class="mt-3 space-y-3">
      <article
        :for={group <- @groups}
        id={"#{@id}-#{group.id}"}
        class="min-w-0 break-words rounded-lg border border-secondary-200 bg-secondary-50 p-3"
      >
        <.link
          navigate={
            CozyCheckoutWeb.FoodNavigation.with_context(
              ~p"/admin/bookings/#{group.booking.id}/menu",
              %{
                "week" => Date.to_iso8601(group.date),
                "booking" => group.booking.id,
                "origin" => "planner"
              }
            )
          }
          class="text-sm font-semibold text-tertiary-600 underline"
        >{group.booking.guest.name}</.link>
        <.portion_count id={"#{@id}-portions-#{group.id}"} counts={group.counts} />
        <p class="whitespace-pre-line text-sm text-primary-500">
          <.menu_recipe_name
            recipe_id={group.recipe_id}
            name={group.menu_text || "Chybí hlavní recept"}
            counts={group.counts}
            factor={recipe_child_factor(@portion_settings, group.meal_type)}
            context={CozyCheckoutWeb.FoodNavigation.for_booking(group.booking)}
          />
        </p>
        <p :for={recipe <- group.supplement_recipes} class="mt-1 text-xs text-primary-400">
          <.menu_recipe_name
            recipe_id={recipe.id}
            name={recipe.name}
            counts={group.counts}
            factor={recipe_child_factor(@portion_settings, group.meal_type)}
            context={CozyCheckoutWeb.FoodNavigation.for_booking(group.booking)}
          />
        </p>
        <p :if={Map.get(group, :note)} class="mt-1 text-xs text-primary-400">
          Poznámka: {group.note}
        </p>
        <p :if={Map.get(group, :legacy?)} class="mt-1 text-xs text-amber-800">
          Původní text čeká na kontrolu; nákup může být neúplný: {Map.get(group, :legacy_text)}
        </p>
        <.link
          navigate={
            CozyCheckoutWeb.FoodNavigation.with_context(
              ~p"/admin/recipes/menu/booking/#{group.id}",
              %{
                "week" => Date.to_iso8601(group.date),
                "booking" => group.booking.id,
                "origin" => "planner"
              }
            )
          }
          class="mt-2 inline-block text-xs font-semibold text-tertiary-600 underline"
        >Suroviny pro skupinu</.link>
        <CozyCheckoutWeb.KitchenComponents.freezer_notice
          items={Map.get(group, :freezer_items, [])}
          context={%{"week" => Date.to_iso8601(group.date), "booking" => group.booking.id}}
        />
        <p :if={group.manually_edited} class="mt-1 text-xs font-semibold text-tertiary-600">
          Ruční úprava
        </p>
      </article>
    </div>
    """
  end

  attr :recipe_id, :string, default: nil
  attr :name, :string, required: true
  attr :counts, :map, required: true
  attr :factor, :any, required: true
  attr :context, :map, required: true

  def menu_recipe_name(assigns) do
    ~H"""
    <.link
      :if={@recipe_id}
      href={CozyCheckoutWeb.FoodNavigation.recipe_path(@recipe_id, @counts, @factor, @context)}
      target="_blank"
      rel="noopener noreferrer"
      title="Otevřít recept v nové záložce"
      class="text-tertiary-700 underline hover:text-tertiary-900"
    >{@name}</.link>
    <span :if={is_nil(@recipe_id)}>{@name}</span>
    """
  end

  defp recipe_child_factor(settings, "breakfast"), do: settings.breakfast_child_factor
  defp recipe_child_factor(settings, _), do: settings.hot_child_factor

  attr :issues, :list, required: true

  def menu_issues(assigns) do
    ~H"""
    <aside
      :if={@issues != []}
      id="booking-menu-issues"
      class="mb-6 rounded-lg border border-secondary-200 bg-white p-4"
    >
      <p class="font-semibold text-primary-500">Menu skupin vyžaduje doplnění</p>
      <ul class="mt-2 space-y-1">
        <li
          :for={issue <- @issues}
          id={"booking-menu-issue-#{issue.booking.id}"}
          class="text-sm text-primary-400"
        >
          <.link
            navigate={~p"/admin/bookings/#{issue.booking.id}/menu"}
            class="text-tertiary-600 underline"
          >{issue.booking.guest.name}</.link>
          · {issue.reason}
        </li>
      </ul>
    </aside>
    """
  end
end
