defmodule CozyCheckout.BillingEmailTest do
  use ExUnit.Case, async: true
  @moduletag :financial

  alias CozyCheckout.Billing
  alias CozyCheckout.Billing.Email

  test "each document kind uses its snapshotted stay instead of the document number" do
    for {label, kind} <- Billing.kinds() do
      document = %Billing.Document{
        kind: kind,
        number: "DOC-12345",
        snapshot: %{
          "customer" => %{"email" => "guest@example.com"},
          "check_in" => "2026-12-28",
          "check_out" => "2027-01-03"
        }
      }

      defaults = Email.defaults(document)
      assert defaults["subject"] == "#{label} – 28.12. 2026 – 03.01. 2027"
      refute defaults["subject"] =~ document.number
      assert defaults["recipient"] == "guest@example.com"

      assert defaults["body"] ==
               "Dobrý den,\n\nv příloze zasíláme doklad k Vašemu pobytu.\n\n" <>
                 "Michal a Lucka\nJindřichův dům | Rodinná horský penzion\n" <>
                 "Pec pod Sněžkou\nTel.: +420 739 655 826\nWeb: www.jindrichuvdum.cz"

      html = Email.html_body(defaults["body"])
      assert html =~ "<strong>Michal a Lucka</strong>"
      assert html =~ "<strong>Jindřichův dům | Rodinná horský penzion</strong>"
      assert html =~ ~s(<a href="https://www.jindrichuvdum.cz">www.jindrichuvdum.cz</a>)
    end
  end

  test "HTML preserves edited text and escapes markup" do
    html = Email.html_body("Dobrý den,\r\n\r\n<script>alert('x')</script> & host\nVlastní podpis")
    assert html =~ "Dobrý den,<br>\n<br>\n"
    assert html =~ "&lt;script&gt;"
    assert html =~ "&amp; host<br>\nVlastní podpis"
    refute html =~ "<script>"
    refute html =~ "Michal"
  end
end
