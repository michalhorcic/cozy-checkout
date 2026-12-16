# An isolated test-only server for real LiveView browser regressions.
if Mix.env() != :test, do: raise("Browser fixture requires MIX_ENV=test")

Application.put_env(:cozy_checkout, :mailbox_smtp, enabled: false)
Application.put_env(:cozy_checkout, :mailbox_sync, enabled: false)
Application.put_env(:cozy_checkout, :mailbox_reply_ai, enabled: false)
Application.put_env(:cozy_checkout, :recipe_ai, enabled: false)

Application.ensure_all_started(:crypto)
Application.put_env(:cozy_checkout, :admin_pin_hash, CozyCheckoutWeb.AdminAuth.hash_pin("654321"))

Application.put_env(
  :cozy_checkout,
  CozyCheckoutWeb.Endpoint,
  Application.fetch_env!(:cozy_checkout, CozyCheckoutWeb.Endpoint)
  |> Keyword.put(:server, true)
  |> Keyword.put(:check_origin, false)
)

{:ok, _} = Application.ensure_all_started(:cozy_checkout)

category =
  Enum.find(CozyCheckout.Recipes.list_ingredient_categories(), &(&1.name == "Browser fixture")) ||
    case CozyCheckout.Recipes.create_ingredient_category(%{name: "Browser fixture"}) do
      {:ok, category} -> category
    end

for i <- 1..70 do
  {:ok, _} =
    CozyCheckout.Recipes.create_ingredient(%{
      name: "Scroll browser #{i} #{System.system_time(:microsecond)}",
      category_id: category.id,
      base_unit: "kg"
    })
end

# Keep the dashboard attention disclosure available for browser regressions.
{:ok, attention_guest} = CozyCheckout.Guests.create_guest(%{name: "Browser attention fixture"})

{:ok, _} =
  CozyCheckout.Bookings.create_booking(%{
    guest_id: attention_guest.id,
    check_in_date: Date.utc_today(),
    check_out_date: Date.add(Date.utc_today(), 2),
    meal_plan: nil
  })

unless CozyCheckout.Repo.get_by(CozyCheckout.Guests.Guest, email: "recipient-browser@example.cz") do
  {:ok, _} =
    CozyCheckout.Guests.create_guest(%{
      name: "Recipient Browser Guest",
      email: "recipient-browser@example.cz"
    })
end

# Real recipes for disclosure-state regressions; no external AI or HTTP requests.
alias CozyCheckout.Recipes
alias CozyCheckout.Recipes.Procedure

ingredient = hd(Recipes.list_ingredients())

{:ok, recipe} =
  Recipes.create_recipe(%{
    name: "Disclosure browser recipe #{System.system_time(:microsecond)}",
    base_servings: "10",
    notes: "Původní poznámky pro ověření rozbalení.",
    lines: [%{ingredient_id: ingredient.id, quantity: "2", unit: "kg", notes: "Nadrobno"}]
  })

steps =
  for title <- ["První krok", "Druhý krok"] do
    Map.merge(Procedure.step(), %{
      "title" => title,
      "instruction" => "Promíchat",
      "active" => 0,
      "wait" => 180,
      "timer" => 120,
      "uses" => [%{"line_id" => hd(recipe.lines).id, "share" => "0.5", "preparation" => ""}]
    })
  end

{:ok, _} =
  Recipes.save_method(recipe, nil, %{
    "name" => "Sporák",
    "document" => Map.put(Procedure.empty(), "steps", steps)
  })

# A complete serving with concurrent controls and a blocked oven step.
{:ok, workspace_recipe} =
  Recipes.create_recipe(%{
    name: "Cooking workspace browser fixture #{System.system_time(:microsecond)}",
    base_servings: "10",
    lines: [%{ingredient_id: ingredient.id, quantity: "2", unit: "kg"}]
  })

line_id = hd(workspace_recipe.lines).id

first =
  Map.merge(Procedure.step(), %{
    "title" => "Trouba",
    "instruction" => "Vložit do trouby",
    "phase" => "prepare",
    "active" => 0,
    "wait" => 180,
    "timer" => 3,
    "equipment" => ["Trouba"],
    "uses" => [%{"line_id" => line_id, "share" => "0.5", "preparation" => ""}]
  })

second =
  Map.merge(Procedure.step(), %{
    "title" => "Příloha",
    "instruction" => "Vařit přílohu",
    "active" => 0,
    "wait" => 180,
    "timer" => 5,
    "equipment" => ["Sporák"],
    "uses" => [%{"line_id" => line_id, "share" => "0.5", "preparation" => ""}]
  })

third =
  Map.merge(Procedure.step(), %{
    "title" => "Dokončení po troubě",
    "instruction" => "Zkontrolovat a vydat",
    "active" => 0,
    "wait" => 0,
    "equipment" => ["Trouba"],
    "after" => [%{"id" => first["id"], "event" => "done", "delay" => 0}]
  })

{:ok, _} =
  Recipes.save_method(workspace_recipe, nil, %{
    "name" => "Zkušební podání",
    "document" => Map.put(Procedure.empty(), "steps", [first, second, third])
  })

# A fully calculated shopping list for printing without any live dependencies.
{:ok, print_category} =
  Recipes.create_ingredient_category(%{
    name: "Safari print fixture #{System.system_time(:microsecond)}"
  })

print_ingredients =
  for name <- ["Safari print flour", "Safari print salt"] do
    {:ok, ingredient} =
      Recipes.create_ingredient(%{
        name: "#{name} #{System.system_time(:microsecond)}",
        category_id: print_category.id,
        base_unit: "kg",
        purchase_mode: "Sezona",
        package_size: "1"
      })

    ingredient
  end

{:ok, print_recipe} =
  Recipes.create_recipe(%{
    name: "Safari print recipe #{System.system_time(:microsecond)}",
    base_servings: "10",
    lines: Enum.map(print_ingredients, &%{ingredient_id: &1.id, quantity: "2", unit: "kg"})
  })

{print_booking, _} = CozyCheckout.ShoppingFixtures.shopping_booking(print_recipe)

{:ok, _} =
  CozyCheckout.Guests.update_guest(print_booking.guest, %{
    name: "Safari print booking #{System.system_time(:microsecond)}"
  })

# A long list verifies actual PDF pagination and both columns on every page.
long_lines =
  for i <- 1..100 do
    code = i |> Integer.to_string() |> String.pad_leading(3, "0")

    {:ok, ingredient} =
      Recipes.create_ingredient(%{
        name:
          "PDFitem#{code} Čerstvá zelenina do polévky a příloh #{System.system_time(:microsecond)}",
        category_id: print_category.id,
        base_unit: "kg",
        purchase_mode: "Sezona",
        package_size: "1"
      })

    %{ingredient_id: ingredient.id, quantity: "2", unit: "kg"}
  end

{:ok, long_recipe} =
  Recipes.create_recipe(%{
    name: "Safari long PDF recipe #{System.system_time(:microsecond)}",
    base_servings: "10",
    lines: long_lines
  })

{long_booking, _} = CozyCheckout.ShoppingFixtures.shopping_booking(long_recipe)

{:ok, _} =
  CozyCheckout.Guests.update_guest(long_booking.guest, %{
    name: "Safari long PDF booking #{System.system_time(:microsecond)}"
  })

Process.sleep(:infinity)
