defmodule CozyCheckout.Recipes.Consumption do
  @moduledoc "Unrounded ingredient consumption; no packaging, reserves or stock movements."
  alias CozyCheckout.Recipes
  alias CozyCheckout.Recipes.Links
  alias CozyCheckout.Meals.{MenuPlanning, PortionCounts}

  def calculate(recipes, adults, children, factor)
      when is_integer(adults) and adults >= 0 and is_integer(children) and children >= 0 do
    factor = Decimal.new(to_string(factor))

    if Decimal.compare(factor, 0) == :lt or Decimal.compare(factor, 1) == :gt,
      do: raise(ArgumentError, "Invalid child factor")

    effective = Decimal.add(adults, Decimal.mult(children, factor))

    {quantities, issues} =
      Enum.reduce(recipes, {%{}, []}, fn recipe, {totals, issues} ->
        Enum.reduce(recipe.lines, {totals, issues}, fn line, {acc, warnings} ->
          case Recipes.to_base(line.quantity, line.unit, line.ingredient.base_unit) do
            {:ok, quantity} ->
              amount = quantity |> Decimal.mult(effective) |> Decimal.div(recipe.base_servings)

              row = %{
                id: line.ingredient.id,
                ingredient: line.ingredient,
                quantity: amount,
                unit: line.ingredient.base_unit
              }

              {Map.update(acc, line.ingredient.id, row, fn old ->
                 %{old | quantity: Decimal.add(old.quantity, amount)}
               end), warnings}

            {:error, _} ->
              {acc, ["Neslučitelné jednotky u suroviny #{line.ingredient.name}" | warnings]}
          end
        end)
      end)

    %{
      actual: adults + children,
      adults: adults,
      children: children,
      effective: effective,
      factor: factor,
      quantities:
        quantities |> Map.values() |> Enum.sort_by(&Recipes.normalize(&1.ingredient.name)),
      issues: Enum.uniq(issues)
    }
  end

  @doc "A source range is advisory; it never replaces the catalogue quantity."
  def source_range_max(line) do
    case Regex.named_captures(
           ~r/^(?<minimum>[0-9]+(?:[.,][0-9]+)?)[–-](?<maximum>[0-9]+(?:[.,][0-9]+)?)\s*(?<unit>kg|g|ml|l|ks)\b/u,
           line.notes || ""
         ) do
      %{"minimum" => low, "maximum" => high, "unit" => unit} when unit == line.unit ->
        low = Decimal.new(String.replace(low, ",", "."))
        high = Decimal.new(String.replace(high, ",", "."))

        if Decimal.equal?(low, line.quantity) and Decimal.compare(high, low) != :lt do
          {:ok, amount} = Recipes.to_base(high, unit, line.ingredient.base_unit)
          amount
        end

      _ ->
        nil
    end
  end

  @doc "Unrounded quantities keyed by recipe line, preserving repeated ingredients."
  def by_line(recipe, adults, children, factor) do
    # Reuse the public calculator's validation, including child-factor bounds.
    result = calculate([recipe], adults, children, factor)

    Map.new(recipe.lines, fn line ->
      {:ok, quantity} = Recipes.to_base(line.quantity, line.unit, line.ingredient.base_unit)

      {line.id,
       %{
         quantity:
           quantity |> Decimal.mult(result.effective) |> Decimal.div(recipe.base_servings),
         range_max:
           if(source_range_max(line),
             do:
               source_range_max(line)
               |> Decimal.mult(result.effective)
               |> Decimal.div(recipe.base_servings)
           ),
         unit: line.ingredient.base_unit,
         name: line.ingredient.name,
         notes: line.notes
       }}
    end)
  end

  def for_booking_item(id) do
    item = Links.load!("booking", id)
    booking = item.booking_menu.booking

    cond do
      MenuPlanning.stale?(item.booking_menu, booking) ->
        {:error, :stale_menu}

      not CozyCheckout.Bookings.Booking.meal_details_complete?(booking) ->
        {:error, :incomplete_booking}

      booking.status == "cancelled" ->
        {:error, :cancelled_booking}

      true ->
        settings = Recipes.settings()

        factor =
          if item.meal_type == "breakfast",
            do: settings.breakfast_child_factor,
            else: settings.hot_child_factor

        counts =
          PortionCounts.for_range([booking], item.date, item.date)[item.date][item.meal_type]

        ids = Enum.reject([item.recipe_id | Links.supplement_ids(item)], &is_nil/1)
        recipes = Recipes.get_recipes(ids)
        result = calculate(recipes, counts.adults, counts.children, factor)
        issues = result.issues ++ CozyCheckout.Meals.MenuRecipes.issues(item)

        {:ok, Map.merge(result, %{item: item, recipes: recipes, issues: issues})}
    end
  end

  def parse_portions(params) do
    with true <- Enum.all?(["adults", "children", "percent"], &is_binary(params[&1])),
         {adults, ""} when adults >= 0 <- Integer.parse(params["adults"]),
         {children, ""} when children >= 0 <- Integer.parse(params["children"] || ""),
         {percent, ""} <- Decimal.parse(String.replace(params["percent"] || "", ",", ".")),
         true <- Decimal.compare(percent, 0) != :lt and Decimal.compare(percent, 100) != :gt do
      {:ok, adults, children, Decimal.div(percent, 100)}
    else
      _ -> :error
    end
  end
end
