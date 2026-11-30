defmodule CozyCheckoutWeb.BillingComponentsTest do
  use ExUnit.Case, async: false
  import Phoenix.LiveViewTest
  alias CozyCheckoutWeb.BillingComponents

  setup do
    previous = Application.fetch_env(:cozy_checkout, :abra_accommodation)
    Application.put_env(:cozy_checkout, :abra_accommodation, enabled: true)

    on_exit(fn ->
      case previous do
        {:ok, config} -> Application.put_env(:cozy_checkout, :abra_accommodation, config)
        :error -> Application.delete_env(:cozy_checkout, :abra_accommodation)
      end
    end)

    :ok
  end

  test "disabled ABRA keeps the warning visible even with a recent check" do
    Application.put_env(:cozy_checkout, :abra_accommodation, enabled: false)

    html =
      render_component(&BillingComponents.abra_balance_freshness/1,
        checked_at: DateTime.utc_now()
      )

    assert html =~ "Údaje mohou být neaktuální"
  end

  test "a failed recent check keeps the warning visible" do
    html =
      render_component(&BillingComponents.abra_balance_freshness/1,
        checked_at: DateTime.utc_now(),
        error: "timeout"
      )

    assert html =~ "Údaje mohou být neaktuální"
  end

  test "fresh payment provenance is available through an initially closed info icon" do
    html =
      render_component(&BillingComponents.abra_balance_freshness/1,
        id: "fresh-info",
        checked_at: DateTime.utc_now()
      )

    doc = LazyHTML.from_fragment(html)

    assert Enum.count(LazyHTML.query(doc, "details#fresh-info:not([open]) summary[aria-label]")) ==
             1

    assert LazyHTML.query(doc, "#fresh-info .billing-info-content") |> LazyHTML.text() =~
             "Zdroj úhrad: ABRA"

    refute html =~ "Údaje mohou být neaktuální"
  end

  test "stale balances keep a visible warning outside the info popup" do
    html =
      render_component(&BillingComponents.abra_balance_freshness/1,
        id: "stale-info",
        checked_at: DateTime.add(DateTime.utc_now(), -86400)
      )

    doc = LazyHTML.from_fragment(html)
    assert html =~ "Údaje mohou být neaktuální"

    refute LazyHTML.query(doc, ".billing-info-content") |> LazyHTML.text() =~
             "Údaje mohou být neaktuální"
  end

  test "successful transfers collapse into an icon while failed transfers keep their remedy visible" do
    document = %{id: "sample-doc", kind: "advance"}

    html =
      render_component(&BillingComponents.abra_status/1,
        document: document,
        statuses: [%{category: "document", state: "synced", error: nil}]
      )

    doc = LazyHTML.from_fragment(html)
    assert LazyHTML.query(doc, ".billing-info-content") |> LazyHTML.text() =~ "Přeneseno"
    refute html =~ "Řešit přenos"

    html =
      render_component(&BillingComponents.abra_status/1,
        document: document,
        statuses: [%{category: "document", state: "failed", error: "Chyba spojení"}]
      )

    doc = LazyHTML.from_fragment(html)
    assert Enum.empty?(LazyHTML.query(doc, "details"))
    assert LazyHTML.query(doc, "a") |> LazyHTML.text() =~ "Řešit přenos"
    assert html =~ "Chyba spojení"
  end
end
