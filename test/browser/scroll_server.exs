# An isolated test-only server for real LiveView browser regressions.
if Mix.env() != :test, do: raise("Browser fixture requires MIX_ENV=test")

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

for i <- 1..70 do
  {:ok, _} =
    CozyCheckout.Recipes.create_ingredient(%{
      name: "Scroll browser #{i} #{System.unique_integer([:positive])}",
      category: "Browser fixture",
      base_unit: "kg"
    })
end

Process.sleep(:infinity)
