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

  test "document info renders before any ABRA transfer or payment check exists" do
    for kind <- ["advance", "final", "tax_receipt", "correction"] do
      html =
        render_component(&BillingComponents.document_info/1,
          document: %{id: "new-#{kind}", kind: kind}
        )

      doc = LazyHTML.from_fragment(html)
      assert Enum.count(LazyHTML.query(doc, "summary[aria-label]")) == 1

      assert LazyHTML.query(doc, ".billing-info-content") |> LazyHTML.text() =~
               "Přenos do ABRA není evidován."
    end
  end

  test "a document combines payment provenance and both transfers into one icon" do
    document = %{id: "combined-doc", kind: "advance"}
    statuses = Enum.map(["document", "payment"], &%{category: &1, state: "synced", error: nil})

    payment = %{
      document_id: document.id,
      payment_checked_at: DateTime.utc_now(),
      payment_error: nil,
      payment_total: Decimal.new(1000),
      payment_remaining: Decimal.new(0)
    }

    info =
      render_component(&BillingComponents.document_info/1,
        document: document,
        statuses: statuses,
        payment_status: payment
      )

    payment_html =
      render_component(&BillingComponents.abra_payment_status/1,
        status: payment,
        show_info: false
      )

    transfer_html =
      render_component(&BillingComponents.abra_status/1,
        document: document,
        statuses: statuses,
        show_info: false
      )

    doc = LazyHTML.from_fragment(info <> payment_html <> transfer_html)
    assert Enum.count(LazyHTML.query(doc, "summary[aria-label]")) == 1
    assert LazyHTML.query(doc, ".billing-info-content") |> LazyHTML.text() =~ "Zdroj úhrad: ABRA"
    assert LazyHTML.query(doc, ".billing-info-content") |> LazyHTML.text() =~ "platba a vazby"
    assert LazyHTML.query(doc, "#abra-payment-combined-doc") |> LazyHTML.text() =~ "Uhrazeno"
    assert Enum.empty?(LazyHTML.query(doc, "#abra-status-combined-doc"))
  end

  test "suppressing extra icons preserves payment and transfer warnings" do
    payment = %{
      document_id: "warn-doc",
      payment_checked_at: DateTime.utc_now(),
      payment_error: "timeout",
      payment_total: Decimal.new(1000),
      payment_remaining: Decimal.new(1000)
    }

    html =
      render_component(&BillingComponents.abra_payment_status/1,
        status: payment,
        show_info: false
      )

    assert html =~ "Údaje mohou být neaktuální"
    refute html =~ "<summary"

    html =
      render_component(&BillingComponents.abra_status/1,
        document: %{id: "warn-doc", kind: "advance"},
        statuses: [%{category: "document", state: "failed", error: "timeout"}],
        show_info: false
      )

    assert html =~ "Řešit přenos"
    assert html =~ "timeout"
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
