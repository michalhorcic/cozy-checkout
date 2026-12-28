defmodule CozyCheckout.Kitchen.ShoppingList do
  @moduledoc "Read-only kitchen shopping calculation, with a recipe/group trail for every quantity."
  import Ecto.Query
  alias CozyCheckout.{Repo, Recipes}
  alias CozyCheckout.Bookings.Booking
  alias CozyCheckout.Meals.{BookingMenu, MenuPlanning, PortionCounts, SlotSchedule}
  alias CozyCheckout.Recipes.Consumption

  def generate(start_date, end_date, booking_id \\ nil) do
    with :ok <- validate_range(start_date, end_date),
         :ok <- validate_id(booking_id) do
      bookings = bookings(start_date, end_date)

      selected =
        if booking_id in [nil, ""],
          do: bookings,
          else: Enum.filter(bookings, &(&1.id == booking_id))

      if booking_id not in [nil, ""] and selected == [] do
        {:error, :booking_unavailable}
      else
        {:ok, build(selected, bookings, start_date, end_date)}
      end
    end
  end

  @doc "Calculates a whole saved menu without creating or reading any booking."
  def generate_variant(id, adults, children) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         {:ok, adults} <- portion_count(adults),
         {:ok, children} <- portion_count(children),
         true <- adults + children > 0,
         variant when not is_nil(variant) <-
           Repo.one(
             from v in CozyCheckout.Meals.MenuVariant,
               where: v.id == ^id and is_nil(v.deleted_at),
               preload: [
                 items: [
                   recipe: [lines: [ingredient: ^Recipes.ingredient_query()]],
                   recipe_supplements: [
                     recipe: [lines: [ingredient: ^Recipes.ingredient_query()]]
                   ]
                 ]
               ]
           ) do
      settings = Recipes.settings()

      initial = %{
        totals: %{},
        issues: [],
        services: 0,
        covered_services: 0,
        portions: 0,
        meal_services: [],
        booking_summaries: [],
        buffet?: false
      }

      items = Map.new(variant.items, &{{&1.day_number, &1.meal_type}, &1})
      counts = %{adults: adults, children: children, total: adults + children}

      result =
        Enum.reduce(CozyCheckout.Meals.MenuVariant.slots(variant), initial, fn {day, type}, acc ->
          acc = %{acc | services: acc.services + 1, portions: acc.portions + counts.total}

          case items[{day, type}] do
            nil ->
              add_issue(acc, nil, nil, "V menu chybí den #{day}: #{label(type)}")

            item ->
              add_service(
                acc,
                nil,
                %{date: nil, type: type, counts: counts},
                item,
                settings
              )
          end
        end)

      {:ok,
       finish(result, [], [], nil, nil)
       |> Map.put(:variant, variant)
       |> Map.put(:adults, adults)
       |> Map.put(:children, children)}
    else
      _ -> {:error, :invalid_variant}
    end
  end

  def from_params(%{"variant" => id} = params) when id != "" do
    generate_variant(id, params["adults"], params["children"])
  end

  def from_params(params) do
    with {:ok, first} <- Date.from_iso8601(params["from"] || ""),
         {:ok, last} <- Date.from_iso8601(params["to"] || "") do
      generate(first, last, params["booking"])
    else
      _ -> {:error, :invalid_range}
    end
  end

  defp portion_count(value) when is_integer(value) and value >= 0, do: {:ok, value}

  defp portion_count(value) when is_binary(value) do
    case Integer.parse(value) do
      {number, ""} when number >= 0 -> {:ok, number}
      _ -> :error
    end
  end

  defp portion_count(_), do: :error

  def period_label(%{period_label: label}), do: label
  def period_label(%{variant: variant}), do: "#{variant.days} dnů menu"

  def period_label(result),
    do: "#{date_label(result.start_date)} – #{date_label(result.end_date)}"

  @doc "The same visible rows and category boundaries for the checklist and its print export."
  def visible_rows(result, filters) do
    rows =
      Enum.filter(result.rows, fn row ->
        String.contains?(
          Recipes.normalize(row.ingredient.name),
          Recipes.normalize(filters.search)
        ) and
          (filters.category == "" or row.ingredient.category.name == filters.category) and
          (filters.mode == "" or row.ingredient.purchase_mode == filters.mode) and
          not (filters.print_unchecked and not is_nil(row.buy_quantity) and
                 filters.checked_items[row.id] == row.fingerprint)
      end)

    {rows, _} =
      Enum.map_reduce(rows, nil, fn row, previous ->
        {Map.put(row, :category_start, row.ingredient.category.name != previous),
         row.ingredient.category.name}
      end)

    rows
  end

  @doc "Removes recipe contributions before rounding the remaining shopping quantities."
  def exclude_recipes(result, excluded_ids) do
    excluded = MapSet.new(excluded_ids)

    rows =
      Enum.flat_map(result.rows, fn row ->
        sources = Enum.reject(row.sources, &MapSet.member?(excluded, &1.recipe.id))

        if sources == [] do
          []
        else
          quantity = Enum.reduce(sources, Decimal.new(0), &Decimal.add(&1.quantity, &2))
          row = purchase(%{row | sources: sources, quantity: quantity})
          [Map.put(row, :fingerprint, fingerprint(row))]
        end
      end)

    purchase_issues =
      for row <- rows, row.purchase_issue do
        %{
          id: "ingredient-#{row.id}",
          booking: nil,
          item: nil,
          ingredient: row.ingredient,
          message: row.purchase_issue
        }
      end

    %{
      result
      | rows: rows,
        issues: Enum.reject(result.issues, &(not is_nil(&1.ingredient))) ++ purchase_issues,
        buffet?:
          Enum.any?(result.meal_services, fn service ->
            Enum.any?(
              service.recipes,
              &(&1.source_key == "kitchen:breakfast-buffet:v1" and
                  not MapSet.member?(excluded, &1.id))
            )
          end)
    }
  end

  def validate_range(%Date{} = first, %Date{} = last) do
    if Date.diff(last, first) in 0..365, do: :ok, else: {:error, :invalid_range}
  end

  def validate_range(_, _), do: {:error, :invalid_range}

  defp validate_id(id) when id in [nil, ""], do: :ok

  defp validate_id(id) do
    case Ecto.UUID.cast(id) do
      {:ok, _} -> :ok
      _ -> {:error, :booking_unavailable}
    end
  end

  defp bookings(first, last) do
    Repo.all(
      from b in Booking,
        where: is_nil(b.deleted_at) and b.status != "cancelled",
        where: is_nil(b.meal_plan) or b.meal_plan != "none",
        where:
          b.check_in_date <= ^last and (is_nil(b.check_out_date) or b.check_out_date >= ^first),
        order_by: [asc: b.check_in_date, asc: b.id],
        preload: :guest
    )
  end

  defp build(bookings, options, first, last) do
    ids = Enum.map(bookings, & &1.id)

    menus =
      Repo.all(
        from m in BookingMenu,
          where: m.booking_id in ^ids,
          preload: [
            items: [
              recipe: [lines: [ingredient: ^Recipes.ingredient_query()]],
              recipe_supplements: [recipe: [lines: [ingredient: ^Recipes.ingredient_query()]]]
            ]
          ]
      )
      |> Map.new(&{&1.booking_id, &1})

    settings = Recipes.settings()

    initial = %{
      totals: %{},
      issues: [],
      services: 0,
      covered_services: 0,
      portions: 0,
      meal_services: [],
      booking_summaries: [],
      buffet?: false
    }

    result =
      Enum.reduce(bookings, initial, fn booking, acc ->
        if Booking.meal_details_complete?(booking) do
          services =
            PortionCounts.for_range([booking], first, last)
            |> Enum.flat_map(fn {date, types} ->
              for type <- ~w(breakfast lunch dinner),
                  types[type].total > 0,
                  do: %{date: date, type: type, counts: types[type]}
            end)
            |> Enum.sort_by(&{Date.to_gregorian_days(&1.date), SlotSchedule.rank(&1.type)})

          acc = %{
            acc
            | services: acc.services + length(services),
              portions: acc.portions + Enum.reduce(services, 0, &(&1.counts.total + &2)),
              booking_summaries: [
                %{
                  booking_id: booking.id,
                  booking_name: booking.guest.name,
                  portions: Enum.reduce(services, 0, &(&1.counts.total + &2))
                }
                | acc.booking_summaries
              ]
          }

          menu = menus[booking.id]

          cond do
            services == [] ->
              acc

            is_nil(menu) ->
              add_issue(acc, booking, nil, "Rezervace nemá přiřazené menu")

            MenuPlanning.stale?(menu, booking) ->
              add_issue(acc, booking, nil, "Menu po změně pobytu vyžaduje novou kontrolu")

            true ->
              items = Map.new(menu.items, &{{&1.date, &1.meal_type}, &1})

              Enum.reduce(services, acc, fn service, acc ->
                case items[{service.date, service.type}] do
                  nil ->
                    add_issue(
                      acc,
                      booking,
                      nil,
                      "V menu chybí #{label(service.type)} #{date_label(service.date)}"
                    )

                  item ->
                    add_service(acc, booking, service, item, settings)
                end
              end)
          end
        else
          add_issue(acc, booking, nil, "Doplňte stravování a počty dospělých/dětí")
        end
      end)

    finish(result, bookings, options, first, last)
  end

  defp finish(result, bookings, options, first, last) do
    rows =
      result.totals
      |> Map.values()
      |> Enum.map(&purchase/1)
      |> Enum.sort_by(
        &{Recipes.normalize(&1.ingredient.category.name), Recipes.normalize(&1.ingredient.name)}
      )
      |> Enum.map(&Map.put(&1, :fingerprint, fingerprint(&1)))

    purchase_issues =
      for row <- rows,
          row.purchase_issue,
          do: %{
            id: "ingredient-#{row.id}",
            booking: nil,
            item: nil,
            ingredient: row.ingredient,
            message: row.purchase_issue
          }

    %{
      rows: rows,
      issues: Enum.reverse(result.issues) ++ purchase_issues,
      services: result.services,
      covered_services: result.covered_services,
      portions: result.portions,
      meal_services: Enum.reverse(result.meal_services),
      booking_summaries: Enum.reverse(result.booking_summaries),
      groups: length(bookings),
      booking_options: options,
      buffet?: result.buffet?,
      start_date: first,
      end_date: last
    }
  end

  defp add_service(acc, booking, service, item, settings) do
    recipes =
      Enum.reject([item.recipe | Enum.map(item.recipe_supplements, & &1.recipe)], &is_nil/1)
      |> Enum.uniq_by(& &1.id)

    issues = CozyCheckout.Meals.MenuRecipes.issues(item, is_nil(booking))

    factor =
      if service.type == "breakfast",
        do: settings.breakfast_child_factor,
        else: settings.hot_child_factor

    acc = %{
      acc
      | meal_services: [
          %{
            booking: booking,
            item: item,
            date: service.date,
            meal_type: service.type,
            counts: service.counts,
            factor: factor,
            recipes: recipes,
            issues: issues
          }
          | acc.meal_services
        ]
    }

    {acc, issues} =
      Enum.reduce(recipes, {acc, issues}, fn recipe, {acc, issues} ->
        consumption =
          Consumption.calculate([recipe], service.counts.adults, service.counts.children, factor)

        acc = %{acc | buffet?: acc.buffet? or recipe.source_key == "kitchen:breakfast-buffet:v1"}

        totals =
          Enum.reduce(consumption.quantities, acc.totals, fn row, totals ->
            if Decimal.compare(row.quantity, 0) == :gt do
              source = %{
                recipe: recipe,
                booking: booking,
                item: item,
                date: service.date,
                meal_type: service.type,
                adults: service.counts.adults,
                children: service.counts.children,
                effective: consumption.effective,
                factor: factor,
                quantity: row.quantity
              }

              row = Map.put(row, :sources, [source])

              Map.update(totals, row.id, row, fn previous ->
                %{
                  previous
                  | quantity: Decimal.add(previous.quantity, row.quantity),
                    sources: previous.sources ++ [source]
                }
              end)
            else
              totals
            end
          end)

        {%{acc | totals: totals}, issues ++ consumption.issues}
      end)

    acc = if issues == [], do: %{acc | covered_services: acc.covered_services + 1}, else: acc
    Enum.reduce(Enum.uniq(issues), acc, &add_issue(&2, booking, item, &1))
  end

  defp add_issue(acc, booking, item, message) do
    issue = %{
      id: "issue-#{length(acc.issues)}",
      booking: booking,
      item: item,
      ingredient: nil,
      message: message
    }

    %{acc | issues: [issue | acc.issues]}
  end

  # The sheet rounds the aggregate ratio to 10 decimals before rounding packages up.
  # Ongoing purchases stay visible at consumption quantity, separately from bulk buying.
  def purchase(row) do
    ingredient = row.ingredient

    {quantity, packages, issue} =
      cond do
        ingredient.purchase_mode not in ["Sezona", "Průběžně"] ->
          {nil, nil, "Zvolte způsob nákupu"}

        ingredient.package_size && Decimal.compare(ingredient.package_size, 0) != :gt ->
          {nil, nil, "Opravte velikost balení"}

        ingredient.purchase_mode == "Sezona" and not is_nil(ingredient.package_size) ->
          packages =
            row.quantity
            |> Decimal.div(ingredient.package_size)
            |> Decimal.round(10)
            |> Decimal.round(0, :ceiling)

          {Decimal.mult(packages, ingredient.package_size), packages, nil}

        row.unit == "ks" ->
          {Decimal.round(row.quantity, 0, :ceiling), nil, nil}

        true ->
          {row.quantity, nil, nil}
      end

    Map.merge(row, %{buy_quantity: quantity, packages: packages, purchase_issue: issue})
  end

  def fingerprint(row) do
    payload =
      {row.id, row.ingredient.name, row.unit, Decimal.to_string(Decimal.normalize(row.quantity)),
       row.buy_quantity, row.ingredient.purchase_mode, row.ingredient.package_size,
       Enum.map(
         row.sources,
         &{&1.recipe.id, &1.recipe.name, &1.booking && &1.booking.id, &1.item.id,
          item_date_label(&1.item), &1.date, &1.meal_type, &1.quantity, &1.adults, &1.children,
          &1.factor}
       )
       |> Enum.sort()}

    :crypto.hash(:sha256, :erlang.term_to_binary(payload)) |> Base.url_encode64(padding: false)
  end

  def label("breakfast"), do: "Snídaně"
  def label("lunch"), do: "Oběd"
  def label("dinner"), do: "Večeře"
  def item_date_label(%{day_number: day}), do: "Den #{day}"
  def item_date_label(%{date: date}), do: date_label(date)
  def date_label(date), do: Calendar.strftime(date, "%d.%m. %Y")
end
