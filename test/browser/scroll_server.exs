# An isolated test-only server for real LiveView browser regressions.
if Mix.env() != :test, do: raise("Browser fixture requires MIX_ENV=test")

Application.put_env(:cozy_checkout, :mailbox_smtp, enabled: false)
Application.put_env(:cozy_checkout, :mailbox_sync, enabled: false)
Application.put_env(:cozy_checkout, :mailbox_reply_ai, enabled: false)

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

# A long conversation reproduces replying to the newest message below the fold.
for i <- 1..4 do
  {:ok, _} =
    CozyCheckout.Correspondence.create_message(%{
      direction: "incoming",
      normalized_message_id: "browser-reply-#{i}@example.org",
      in_reply_to: if(i > 1, do: ["browser-reply-1@example.org"], else: []),
      sender: %{"name" => "Browser guest", "address" => "browser-guest@example.org"},
      recipients: [%{"address" => "house@example.org"}],
      sent_at: DateTime.add(~U[2026-12-09 12:00:00.000000Z], i * 60),
      subject: "Browser reply workspace",
      text_body:
        "Source question #{i}\n" <> String.duplicate("Details of the guest's question.\n", 60)
    })
end

Process.sleep(:infinity)
