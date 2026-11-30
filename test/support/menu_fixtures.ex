defmodule CozyCheckout.MenuFixtures do
  alias CozyCheckout.{Bookings, Guests}
  alias CozyCheckout.Meals.{MenuPlanning, SlotSchedule}

  def variant_attrs(overrides \\ %{}) do
    settings =
      Map.merge(
        %{
          name: "Varianta #{System.unique_integer([:positive])}",
          days: 3,
          meal_plan: "full_board",
          first_meal: "dinner",
          last_meal: "breakfast"
        },
        overrides
      )

    # Recipes have a unique name. Each sandbox transaction must own its default
    # soup instead of waiting on a recipe inserted by another parallel test.
    soup_name = "Zeleninová polévka #{System.unique_integer([:positive])}"

    items =
      Enum.map(
        SlotSchedule.slots(
          settings.days,
          settings.meal_plan,
          settings.first_meal,
          settings.last_meal
        ),
        fn {day, type} ->
          %{
            day_number: day,
            meal_type: type,
            menu_text: "#{settings.name} – den #{day} #{type}",
            supplements: if(type == "lunch", do: soup_name, else: nil)
          }
        end
      )

    Map.put_new(settings, :items, items)
  end

  def variant_fixture(overrides \\ %{}) do
    attrs = variant_attrs(overrides)
    ingredient = CozyCheckout.RecipeFixtures.ingredient_fixture()

    names =
      Enum.flat_map(attrs.items, fn item ->
        [item.menu_text | String.split(item.supplements || "", "\n", trim: true)]
      end)
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.uniq()

    Enum.each(names, fn name ->
      unless CozyCheckout.Repo.get_by(CozyCheckout.Recipes.Recipe, name: name),
        do: CozyCheckout.RecipeFixtures.recipe_fixture(ingredient, %{name: name})
    end)

    {:ok, variant} = MenuPlanning.create_variant(attrs)
    variant
  end

  def legacy_variant_fixture(overrides \\ %{}) do
    {:ok, variant} = MenuPlanning.create_variant(variant_attrs(overrides))
    variant
  end

  def menu_booking_fixture(overrides \\ %{}) do
    {:ok, guest} = Guests.create_guest(%{name: "Skupina #{System.unique_integer([:positive])}"})

    {:ok, booking} =
      Bookings.create_booking(
        Map.merge(
          %{
            guest_id: guest.id,
            check_in_date: ~D[2027-01-08],
            check_out_date: ~D[2027-01-10],
            meal_plan: "full_board",
            meal_adults: 10,
            meal_children: 5,
            first_meal: "dinner",
            last_meal: "breakfast"
          },
          overrides
        )
      )

    booking
  end

  def assign_variant(booking, variant) do
    {:ok, preview} = MenuPlanning.preview(booking.id, variant.id)
    {:ok, menu} = MenuPlanning.apply_variant(booking.id, variant.id, preview.token)
    menu
  end
end
