defmodule CozyCheckoutWeb.MealPlannerLive.Print do
  use CozyCheckoutWeb, :live_view

  alias CozyCheckout.Meals
  alias CozyCheckout.Bookings
  alias CozyCheckout.Meals.MenuPlanning
  import CozyCheckoutWeb.MealComponents

  @impl true
  def mount(%{"booking" => id}, _session, socket) do
    booking = Bookings.get_booking!(id)
    menu = MenuPlanning.get_booking_menu(id)
    items = if menu, do: menu.items, else: []

    counts =
      case items do
        [] ->
          %{}

        _ ->
          dates = Enum.map(items, & &1.date)

          CozyCheckout.Meals.PortionCounts.for_range(
            [booking],
            Enum.min(dates, Date),
            Enum.max(dates, Date)
          )
      end

    rows =
      Enum.map(items, fn item ->
        display = CozyCheckout.Meals.MenuRecipes.display(item)

        %{
          date: item.date,
          meal_type: item.meal_type,
          name: booking.guest.name,
          menu_text: display.main,
          supplements: display.supplements,
          note: item.note,
          legacy_text: display.original,
          counts: counts[item.date][item.meal_type]
        }
      end)

    {:ok,
     assign(socket,
       compact: true,
       booking: booking,
       compact_rows: rows,
       stale_menu: MenuPlanning.stale?(menu, booking),
       page_title: "Jídelníček skupiny"
     )}
  end

  def mount(%{"week" => week_string}, _session, socket) do
    week_start = Date.from_iso8601!(week_string)

    socket =
      socket
      |> assign(:week_start, week_start)
      |> load_week_data()

    {:ok, socket}
  end

  def mount(_params, _session, socket) do
    # Default to current week if no week param provided
    today = Date.utc_today()
    week_start = Meals.start_of_week(today)

    socket =
      socket
      |> assign(:week_start, week_start)
      |> load_week_data()

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _url, socket) do
    {:noreply,
     assign(
       socket,
       :compact,
       not is_nil(socket.assigns[:booking]) or params["compact"] == "true"
     )}
  end

  defp load_week_data(socket) do
    week_start = socket.assigns.week_start
    week_end = Date.add(week_start, 6)

    portion_counts = Meals.get_portion_counts_for_range(week_start, week_end)
    kitchen = MenuPlanning.kitchen_for_range(week_start, week_end)

    # Load guest counts for the week
    occupancy_map = Bookings.get_occupancy_for_range(week_start, week_end)

    # Load dietary restrictions
    dietary_restrictions = Meals.get_dietary_restrictions_for_week(week_start)

    # Generate week days (Sunday to Saturday)
    week_days =
      Date.range(week_start, week_end)
      |> Enum.map(fn date ->
        %{
          date: date,
          guest_count: Map.get(occupancy_map, date, 0),
          portions: Map.fetch!(portion_counts, date),
          group_menus:
            Map.new(["breakfast", "lunch", "dinner"], fn type ->
              {type, Map.get(kitchen.groups, {date, type}, [])}
            end)
        }
      end)

    compact_rows =
      for day <- week_days,
          type <- ["breakfast", "lunch", "dinner"],
          group <- day.group_menus[type] do
        %{
          date: day.date,
          meal_type: type,
          name: group.booking.guest.name,
          menu_text: group.menu_text,
          supplements: group.supplements,
          note: Map.get(group, :note),
          legacy_text: Map.get(group, :legacy_text),
          counts: group.counts
        }
      end

    socket
    |> assign(:booking, nil)
    |> assign(:compact_rows, compact_rows)
    |> assign(:week_days, week_days)
    |> assign(:portion_settings, CozyCheckout.Recipes.settings())
    |> assign(:menu_issues, kitchen.issues)
    |> assign(
      :incomplete_bookings,
      portion_counts
      |> Map.values()
      |> Enum.flat_map(& &1.incomplete_bookings)
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(& &1.check_in_date, Date)
    )
    |> assign(:dietary_restrictions, dietary_restrictions)
    |> assign(:generated_date, Date.utc_today())
    |> assign(:page_title, "Týdenní jídelníček · #{Calendar.strftime(week_start, "%d.%m. %Y")}")
  end

  defp day_name(date) do
    Enum.at(~w(Pondělí Úterý Středa Čtvrtek Pátek Sobota Neděle), Date.day_of_week(date) - 1)
  end

  defp format_date(date) do
    Calendar.strftime(date, "%d.%m. %Y")
  end

  defp meal_type_label(type) do
    case type do
      "breakfast" -> "Snídaně"
      "lunch" -> "Oběd"
      "dinner" -> "Večeře"
      _ -> type
    end
  end
end
