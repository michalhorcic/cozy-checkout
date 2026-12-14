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
      name: "Scroll browser #{i} #{System.unique_integer([:positive])}",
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

{:ok, _} =
  CozyCheckout.Guests.create_guest(%{
    name: "Recipient Browser Guest",
    email: "recipient-browser@example.cz"
  })

# Real recipes for disclosure-state regressions; no external AI or HTTP requests.
alias CozyCheckout.Recipes
alias CozyCheckout.Recipes.Procedure

ingredient = hd(Recipes.list_ingredients())

{:ok, recipe} =
  Recipes.create_recipe(%{
    name: "Disclosure browser recipe #{System.unique_integer([:positive])}",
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

Process.sleep(:infinity)
