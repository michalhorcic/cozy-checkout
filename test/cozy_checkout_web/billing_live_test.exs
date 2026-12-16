defmodule CozyCheckoutWeb.BillingLiveTest do
  use CozyCheckoutWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  import CozyCheckout.BillingFixtures
  import Swoosh.TestAssertions

  setup :set_swoosh_global
  alias CozyCheckout.{Billing, Bookings, Repo}
  alias CozyCheckoutWeb.AdminAuth

  setup %{conn: conn} do
    old = Application.get_env(:cozy_checkout, :admin_pin_hash)
    Application.put_env(:cozy_checkout, :admin_pin_hash, AdminAuth.hash_pin("482731"))

    on_exit(fn ->
      if old,
        do: Application.put_env(:cozy_checkout, :admin_pin_hash, old),
        else: Application.delete_env(:cozy_checkout, :admin_pin_hash)
    end)

    Map.put(
      billing_fixture(),
      :conn,
      Plug.Test.init_test_session(conn, %{AdminAuth.session_key() => System.system_time(:second)})
    )
  end

  test "switching the advance input mode supplies usable defaults", %{
    conn: conn,
    booking: booking
  } do
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    view |> element("#new-document-advance") |> render_click()
    view |> form("#billing-issue", issue: %{advance_mode: "amount"}) |> render_change()
    assert has_element?(view, "#billing-issue input[name='issue[amount]'][value='2850.00']")
    view |> form("#billing-issue", issue: %{advance_mode: "percent"}) |> render_change()
    assert has_element?(view, "#billing-issue input[name='issue[percent]'][value='50']")
    view |> form("#billing-issue") |> render_submit()
    [document] = Billing.list_documents(%{"booking_id" => booking.id})
    assert Decimal.equal?(document.total, "2850")
  end

  test "a submitted option not yet previewed requires confirmation of the updated proposal", %{
    conn: conn,
    booking: booking
  } do
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    view |> element("#new-document-advance") |> render_click()
    view |> form("#billing-issue", issue: %{percent: "25"}) |> render_submit()
    assert has_element?(view, "#billing-issue-error", "Údaje se změnily")
    assert has_element?(view, "#document-preview", "1 425,00 CZK")
    assert Billing.list_documents(%{"booking_id" => booking.id}) == []
    view |> form("#billing-issue") |> render_submit()
    [document] = Billing.list_documents(%{"booking_id" => booking.id})
    assert Decimal.equal?(document.total, "1425")
  end

  test "a saved recipient allows an advance to be issued directly from its default proposal", %{
    conn: conn,
    booking: booking
  } do
    {:ok, _} = Billing.save_profile(Map.put(supplier_attrs(), "due_days", "7"))
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    view |> element("#new-document-advance") |> render_click()
    assert has_element?(view, "#billing-documents #document-preview", "2 850,00 CZK")
    assert has_element?(view, "#document-preview", "Základní škola")

    assert has_element?(
             view,
             "#document-preview",
             CozyCheckout.Billing.Presentation.date(Date.add(Billing.today(), 7))
           )

    refute has_element?(view, "#document-options[open]")
    assert Billing.list_documents(%{"booking_id" => booking.id}) == []
    view |> form("#billing-issue") |> render_submit()
    [document] = Billing.list_documents(%{"booking_id" => booking.id})
    assert document.kind == "advance"
    assert Decimal.equal?(document.total, "2850")
    assert document.due_on == Date.add(Billing.today(), 7)
    assert has_element?(view, "#billing-document-#{document.id}")
    assert has_element?(view, "#billing-issue-editor[hidden]")
    render_click(view, "issue")
    assert length(Billing.list_documents(%{"booking_id" => booking.id})) == 1
  end

  test "an unconfirmed recipient is edited in the draft before a preview can be issued", %{
    conn: conn,
    booking: booking
  } do
    Billing.customer(booking.id) |> Ecto.Changeset.change(data: %{}) |> Repo.update!()
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    view |> element("#new-document-advance") |> render_click()
    assert has_element?(view, "#billing-documents #billing-buyer-editor[open]")
    assert has_element?(view, "#billing-buyer-required")
    refute has_element?(view, "#document-preview")
    assert has_element?(view, "#billing-issue-confirm[disabled]")
    render_submit(view, "customer", %{"buyer" => %{"name" => "  ", "city" => "Liberec"}})
    assert has_element?(view, "#billing-buyer-error")
    assert has_element?(view, "#billing-customer input[name='buyer[city]'][value='Liberec']")

    view
    |> form("#billing-customer", buyer: %{name: "Nový odběratel", city: "Liberec"})
    |> render_submit()

    assert has_element?(view, "#document-preview", "Nový odběratel")
    refute has_element?(view, "#billing-buyer-required")
    view |> form("#billing-issue") |> render_submit()
    [document] = Billing.list_documents(%{"booking_id" => booking.id})
    assert document.snapshot["customer"]["name"] == "Nový odběratel"
    assert document.snapshot["customer"]["city"] == "Liberec"
  end

  test "the final proposal shows the actual advance deduction and remaining balance", %{
    conn: conn,
    booking: booking
  } do
    receipt!(booking, "1000")
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    view |> element("#new-document-final") |> render_click()
    assert has_element?(view, "#document-preview", "Odpočet záloh:")
    assert has_element?(view, "#document-preview", "4 700,00 CZK")
    view |> form("#billing-issue") |> render_submit()
    documents = Billing.list_documents(%{"booking_id" => booking.id})
    assert Enum.count(documents, &(&1.kind == "final")) == 1
    assert Enum.count(documents, &(&1.kind == "tax_receipt")) == 1
    assert length(Billing.list_payments(booking.id)) == 1
  end

  test "a changed calculation is shown again before issuing and cancellation creates no document",
       %{conn: conn, booking: booking} do
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    view |> element("#new-document-advance") |> render_click()
    item = Enum.find(Billing.calculation(booking.id).items, &(&1.name == "Dospělí"))
    {:ok, _} = Billing.save_item(booking.id, %{"price_per_night" => "1000"}, item.id)
    view |> form("#billing-issue") |> render_submit()
    assert has_element?(view, "#billing-issue-error", "Údaje se změnily")
    assert has_element?(view, "#document-preview", "3 000,00 CZK")
    assert Billing.list_documents(%{"booking_id" => booking.id}) == []
    view |> element("#cancel-document-draft") |> render_click()
    refute has_element?(view, "#document-preview")
    assert has_element?(view, "#billing-issue-editor[hidden]")
    assert Billing.list_documents(%{"booking_id" => booking.id}) == []
  end

  test "changing recipient fields invalidates the proposal until the new recipient is saved", %{
    conn: conn,
    booking: booking
  } do
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    view |> element("#new-document-advance") |> render_click()
    view |> form("#billing-customer", buyer: %{name: "Opravený odběratel"}) |> render_change()
    refute has_element?(view, "#document-preview")
    assert has_element?(view, "#billing-issue-confirm[disabled]")
    render_submit(view, "confirm-draft", %{"issue" => %{"kind" => "advance"}})
    assert Billing.list_documents(%{"booking_id" => booking.id}) == []
    view |> form("#billing-customer", buyer: %{name: "Opravený odběratel"}) |> render_submit()
    assert has_element?(view, "#document-preview", "Opravený odběratel")
  end

  test "a future final tax date keeps an editable draft with its error", %{
    conn: conn,
    booking: booking
  } do
    {:ok, _} = Bookings.update_booking(booking, %{check_out_date: Date.add(Billing.today(), 3)})
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    view |> element("#new-document-final") |> render_click()
    assert has_element?(view, "#billing-issue-error", "budoucnu")
    assert has_element?(view, "#document-options[open]")
    assert has_element?(view, "#billing-issue-confirm[disabled]")

    view
    |> form("#billing-issue", issue: %{tax_date: to_string(Billing.today())})
    |> render_change()

    refute has_element?(view, "#billing-issue-error")
    view |> form("#billing-issue") |> render_submit()
    [document] = Billing.list_documents(%{"booking_id" => booking.id})
    assert document.tax_date == Billing.today()
  end

  test "document creation stays in the list and preserves draft values across payment navigation",
       %{conn: conn, booking: booking} do
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    assert has_element?(view, "#billing-action-documents[aria-selected=true]")

    refute has_element?(
             view,
             "#billing-action-advance, #billing-action-final, #billing-action-buyer"
           )

    assert has_element?(view, "#billing-summary-footer.fixed.bottom-0 #payer-financial-summary")
    refute has_element?(view, "#billing-workspace #billing-summary-footer")
    assert has_element?(view, "#calculation-options #billing-pricing-info")
    view |> element("#new-document-advance") |> render_click()
    assert has_element?(view, "#billing-documents #document-preview")
    refute has_element?(view, "#billing-issue-editor[hidden]")
    refute has_element?(view, "#document-options[open]")
    view |> form("#billing-issue", issue: %{percent: "35"}) |> render_change()
    view |> element("#billing-action-payment") |> render_click()
    assert has_element?(view, "#billing-payment-panel:not([hidden])")
    view |> element("button[phx-click=refresh]") |> render_click()
    view |> element("#billing-action-documents") |> render_click()
    assert has_element?(view, "#billing-issue input[name='issue[percent]'][value='35']")
    assert Billing.list_documents(%{"booking_id" => booking.id}) == []
  end

  test "deleting a calculation line is available without opening its details", %{
    conn: conn,
    booking: booking
  } do
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    item = Enum.find(Billing.calculation(booking.id).items, &(&1.name == "Dospělí"))
    row = "#billing-item-#{item.id}"

    assert has_element?(
             view,
             "#{row} .billing-line-grid > button.billing-line-delete[phx-click=remove-item][aria-label]"
           )

    refute has_element?(view, "#{row} .billing-line-name button[phx-click=remove-item]")
    refute has_element?(view, "#{row} details button[phx-click=remove-item]")
    view |> element("#{row} button[phx-click=remove-item]") |> render_click()
    assert has_element?(view, row, "Bude odstraněno po uložení")
    assert Enum.any?(Billing.calculation(booking.id).items, &(&1.id == item.id))
    view |> element("#{row} button[phx-click=restore-item]") |> render_click()
    assert has_element?(view, "#{row} button[phx-click=remove-item]")
  end

  test "billing opens only fields relevant to the selected document and amount mode", %{
    conn: conn,
    booking: booking
  } do
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    refute has_element?(view, "nav[aria-label='Plátci rezervace']")
    assert has_element?(view, "#billing-issue-editor[hidden]")
    view |> element("#new-document-advance") |> render_click()
    assert has_element?(view, "input[name='issue[percent]']")
    refute has_element?(view, "input[name='issue[amount]']")
    refute has_element?(view, "input[name='issue[tax_date]']")

    view
    |> form("#billing-issue", issue: %{kind: "advance", advance_mode: "amount"})
    |> render_change()

    assert has_element?(view, "input[name='issue[amount]']")
    refute has_element?(view, "input[name='issue[percent]']")
    view |> element("#new-document-final") |> render_click()
    assert has_element?(view, "input[name='issue[tax_date]']")
    refute has_element?(view, "input[name='issue[amount]']")
    refute has_element?(view, "input[name='issue[percent]']")
    assert Billing.list_documents(%{"booking_id" => booking.id}) == []
  end

  test "missing final invoices only highlight stays after departure", %{
    conn: conn,
    booking: booking
  } do
    today = Billing.today()

    for {status, arrival, departure, attention?} <- [
          {"upcoming", 2, 5, false},
          {"active", -1, 1, false},
          {"active", -1, 0, false},
          {"upcoming", -10, -7, true},
          {"completed", -1, 0, true},
          {"cancelled", -10, -7, false},
          {"upcoming", 2, nil, false}
        ] do
      Bookings.get_booking!(booking.id)
      |> Ecto.Changeset.change(
        status: status,
        check_in_date: Date.add(today, arrival),
        check_out_date: if(departure, do: Date.add(today, departure))
      )
      |> Repo.update!()

      {:ok, view, _} = live(conn, "/admin/bookings?show_all=true")
      assert has_element?(view, "#booking-row-#{booking.id}")

      assert has_element?(view, ~s([id="booking-row-#{booking.id}"][class~="bg-warning/5"])) ==
               attention?
    end
  end

  test "a routine advance before arrival does not highlight the booking", %{
    conn: conn,
    booking: booking
  } do
    issue!(booking, "advance", %{"amount" => "1000"})
    receipt!(booking, "1000")

    booking
    |> Ecto.Changeset.change(
      check_in_date: Date.add(Billing.today(), 2),
      check_out_date: Date.add(Billing.today(), 5)
    )
    |> Repo.update!()

    {:ok, view, _} = live(conn, "/admin/bookings?show_all=true")
    assert has_element?(view, "#booking-billing-trigger-#{booking.id}", "Záloha přijata")
    refute has_element?(view, ~s([id="booking-row-#{booking.id}"][class~="bg-warning/5"]))
  end

  test "overdue advance highlights the booking and clears after full payment", %{
    conn: conn,
    booking: booking
  } do
    advance =
      issue!(booking, "advance", %{
        "amount" => "1000",
        "due_on" => to_string(Date.add(Billing.today(), -1))
      })

    {:ok, view, _} = live(conn, "/admin/bookings?show_all=true&invoice_state=overdue")
    assert has_element?(view, ~s([id="booking-row-#{booking.id}"][class~="bg-error/5"]))
    assert has_element?(view, "#booking-billing-trigger-#{booking.id}", "Po splatnosti")
    assert has_element?(view, "#booking-overdue-#{booking.id}", "Po splatnosti")

    receipt!(booking, "1000", %{"document_id" => advance.id})
    {:ok, paid, _} = live(conn, "/admin/bookings?show_all=true")
    refute has_element?(paid, ~s([id="booking-row-#{booking.id}"][class~="bg-error/5"]))
    refute has_element?(paid, "#booking-overdue-#{booking.id}")
  end

  test "invoice attention clears after payment while the paid badge stays visible", %{
    conn: conn,
    booking: booking
  } do
    final = issue!(booking, "final")
    {:ok, _} = Billing.complete_allocation(booking.id)
    {:ok, unpaid, _} = live(conn, "/admin/bookings?show_all=true")
    assert has_element?(unpaid, ~s([id="booking-row-#{booking.id}"][class~="bg-warning/5"]))

    final |> Ecto.Changeset.change(due_on: Date.add(Billing.today(), -1)) |> Repo.update!()
    {:ok, overdue, _} = live(conn, "/admin/bookings?show_all=true")
    assert has_element?(overdue, ~s([id="booking-row-#{booking.id}"][class~="bg-error/5"]))
    refute has_element?(overdue, ~s([id="booking-row-#{booking.id}"][class~="bg-warning/5"]))

    receipt!(booking, Decimal.to_string(final.total), %{
      "document_id" => final.id,
      "paid_on" => to_string(final.tax_date)
    })

    {:ok, paid, _} = live(conn, "/admin/bookings?show_all=true")
    assert has_element?(paid, "#booking-payment-#{booking.id}.bg-success-light", "Uhrazeno")
    refute has_element?(paid, ~s([id="booking-row-#{booking.id}"][class~="bg-success/5"]))
    refute has_element?(paid, ~s([id="booking-row-#{booking.id}"][class~="bg-warning/5"]))
    refute has_element?(paid, ~s([id="booking-row-#{booking.id}"][class~="bg-error/5"]))
  end

  test "records, corrects and cancels external invoice sending from booking and document screens",
       %{conn: conn, booking: booking} do
    document = issue!(booking, "final")
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    view |> element("#billing-document-manual-#{document.id}") |> render_click()
    form_id = "#booking-manual-#{document.id}-form"
    assert has_element?(view, "#{form_id} input[type=date][value='#{Billing.today()}']")

    view
    |> form(form_id, manual_delivery: %{sent_on: "", note: "Ekonomce školy"})
    |> render_submit()

    assert has_element?(view, "#billing-manual-modal [role=alert]")

    view
    |> form(form_id,
      manual_delivery: %{sent_on: to_string(Billing.today()), note: "Ekonomce školy"}
    )
    |> render_submit()

    assert has_element?(view, "#manual-delivery-status-#{document.id}", "Odesláno ručně")
    assert has_element?(view, "#billing-manual-modal", "Ekonomce školy")
    [original] = Billing.list_manual_deliveries(document.id)

    {:ok, detail, _} = live(conn, "/admin/billing/documents/#{document.id}")
    detail |> element("#delivery-history-#{original.id} button", "Opravit") |> render_click()

    detail
    |> form("#document-manual-#{document.id}-form",
      manual_delivery: %{sent_on: to_string(Date.add(Billing.today(), -1)), note: "Opraveno"}
    )
    |> render_submit()

    assert has_element?(detail, "#delivery-history-#{original.id}", "opravený záznam")
    assert has_element?(detail, "#delivery-history-#{original.id}", "Ekonomce školy")
    corrected = Billing.list_manual_deliveries(document.id) |> Enum.find(&is_nil(&1.voided_at))
    assert has_element?(detail, "#delivery-history-#{corrected.id}", "Opraveno")

    detail
    |> element("#delivery-history-#{corrected.id} button", "Zrušit záznam")
    |> render_click()

    assert has_element?(detail, "#delivery-history-#{corrected.id}", "zrušený záznam")
    refute has_element?(detail, "#delivery-history-#{corrected.id} button")
    assert has_element?(detail, "#billing-email")

    {:ok, reloaded, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    refute has_element?(reloaded, "#manual-delivery-status-#{document.id}")
    {:ok, list, _} = live(conn, "/admin/bookings?show_all=true")
    assert has_element?(list, "#booking-invoice-email-#{booking.id}", "Odesláno 0/1")
  end

  test "manual invoice sending counts each document once and preserves application sending history",
       %{conn: conn, booking: booking} do
    document = issue!(booking, "advance")
    attrs = %{"sent_on" => to_string(Billing.today())}
    {:ok, _} = Billing.record_manual_delivery(document.id, attrs, Ecto.UUID.generate())
    {:ok, _} = Billing.record_manual_delivery(document.id, attrs, Ecto.UUID.generate())

    {:ok, email} =
      Billing.enqueue_email(
        document.id,
        %{
          "recipient" => "test@example.com",
          "subject" => "Faktura",
          "body" => "Příloha",
          "consent" => "true"
        },
        Ecto.UUID.generate()
      )

    {:ok, detail, _} = live(conn, "/admin/billing/documents/#{document.id}")
    assert has_element?(detail, "#delivery-history-#{email.id}", "Ve frontě")
    assert has_element?(detail, "#delivery-history-#{email.id}", "test@example.com")
    {:ok, list, _} = live(conn, "/admin/bookings?show_all=true")
    assert has_element?(list, "#booking-invoice-email-#{booking.id}", "Odesláno 1/1")
    refute has_element?(list, "#booking-invoice-email-#{booking.id}", "čeká")
  end

  test "updates an advance from the current calculation with a preview and preserves its number",
       %{conn: conn, booking: booking} do
    doc = issue_without_abra!(booking, "advance", %{"percent" => "50"})

    {:ok, _} =
      Billing.save_item(booking.id, %{
        "name" => "Rekreační poplatek",
        "quantity" => "2",
        "nights" => "3",
        "price_per_night" => "50",
        "vat_rate" => "0",
        "tax_mode" => "outside",
        "item_type" => "extra"
      })

    {:ok, view, _} = live(conn, "/admin/billing/documents/#{doc.id}")
    view |> form("#advance-update-form", advance: %{percent: "50", amount: ""}) |> render_submit()
    assert has_element?(view, "#advance-update-preview", "Rekreační poplatek")
    assert Billing.get_document!(doc.id).total == doc.total
    view |> element("#advance-update-confirm") |> render_click()
    updated = Billing.get_document!(doc.id)
    assert updated.number == doc.number
    assert updated.variable_symbol == doc.variable_symbol
    assert Decimal.equal?(updated.total, "3000")
    refute has_element?(view, "#advance-update-preview")
    assert has_element?(view, "#advance-document-breakdown", "Rekreační poplatek")
    assert Repo.aggregate(Billing.Document, :count) == 1
  end

  test "advance update controls are absent from final invoices", %{conn: conn, booking: booking} do
    doc = issue_without_abra!(booking, "final")
    {:ok, view, _} = live(conn, "/admin/billing/documents/#{doc.id}")
    refute has_element?(view, "#advance-update-form")
    render_click(view, "advance-preview", %{"advance" => %{}})
    refute has_element?(view, "#advance-update-preview")
    assert Billing.get_document!(doc.id) == doc
  end

  test "booking list displays filtered coverage and separate invoice and welcome states", %{
    conn: conn,
    booking: booking
  } do
    document = issue!(booking, "advance")

    {:ok, _} =
      Bookings.create_booking(%{guest_id: booking.guest_id, check_in_date: Billing.today()})

    {:ok, view, _} = live(conn, "/admin/bookings?show_all=true&page_size=1")
    assert has_element?(view, "#booking-advance-coverage", ~r/50(?:,0+)? %/)
    assert has_element?(view, "#booking-advance-coverage", "1/2 rezervací")

    assert has_element?(
             view,
             ~s(#booking-invoice-email-#{booking.id}[href="/admin/bookings/#{booking.id}/billing"]),
             "Odesláno 0/1"
           )

    assert has_element?(
             view,
             ~s(#booking-welcome-email-#{booking.id}[aria-label="Uvítací e-mail: neodesláno"])
           )

    assert has_element?(view, "#booking-welcome-email-#{booking.id} .hero-envelope")
    refute has_element?(view, "#booking-welcome-email-#{booking.id} .hero-check")

    Repo.insert!(%CozyCheckout.Billing.Delivery{
      document_id: document.id,
      request_id: Ecto.UUID.generate(),
      recipient: "guest@example.com",
      subject: "Faktura",
      body: "V příloze",
      consented_at: DateTime.utc_now() |> DateTime.truncate(:second),
      state: "accepted"
    })

    Repo.insert!(%CozyCheckout.GuestEmails.Delivery{
      booking_id: booking.id,
      batch_id: Ecto.UUID.generate(),
      recipient_email: "guest@example.com",
      booking_name: "Host",
      subject: "Uvítání",
      content_mode: "template",
      template_id: "cs_summer",
      state: "queued"
    })

    {:ok, refreshed, _} = live(conn, "/admin/bookings?show_all=true&page_size=1")
    assert has_element?(refreshed, "#booking-invoice-email-#{booking.id}", "Odesláno 1/1")

    assert has_element?(
             refreshed,
             ~s(#booking-welcome-email-#{booking.id}[aria-label="Uvítací e-mail: čeká na odeslání"])
           )

    assert has_element?(refreshed, "#booking-welcome-email-#{booking.id} .hero-clock")

    {:ok, filtered, _} = live(conn, "/admin/bookings?show_all=true&invoice_state=advance_issued")
    assert has_element?(filtered, "#booking-advance-coverage", ~r/100(?:,0+)? %/)
    {:ok, empty, _} = live(conn, "/admin/bookings?guest_search=no-such-guest")
    assert has_element?(empty, "#booking-advance-coverage", "0/0 rezervací")
    assert has_element?(empty, "#booking-advance-coverage", "—")
  end

  test "billing screens share desktop and mobile navigation", %{conn: conn, booking: booking} do
    document = issue!(booking, "advance", %{"percent" => "50"})

    for {path, section, label} <- [
          {"/admin/billing", :documents, "Seznam dokladů"},
          {"/admin/billing/documents/#{document.id}", :documents, "Detail dokladu"},
          {"/admin/bookings/#{booking.id}/billing", :documents, "Fakturace pobytu"},
          {"/admin/billing/transfers", :transfers, "Přenosy do ABRA"},
          {"/admin/billing/bank", :bank, "Bankovní pohyby"},
          {"/admin/billing/settings", :settings, "Nastavení fakturace"},
          {"/admin/accommodation-prices", :prices, "Ceník ubytování"}
        ] do
      {:ok, view, _} = live(conn, path)
      assert has_element?(view, "#billing-breadcrumbs [aria-current='page']", label)
      refute has_element?(view, "#admin-desktop")

      for device <- ["desktop", "mobile"] do
        nav = "#billing-#{device}"
        assert has_element?(view, "#{nav}-#{section}[aria-current='page']")
        assert view |> element("#{nav} a[aria-current='page']") |> render()

        for entry <- [:documents, :transfers, :bank, :settings, :prices] do
          assert has_element?(view, "#{nav}-#{entry}")
        end
      end
    end
  end

  test "main menu opens incoming document uploads", %{conn: conn} do
    {:ok, dashboard, _} = live(conn, "/admin")

    result =
      dashboard
      |> element("#admin-desktop a[href='/admin/incoming-documents']", "Doklady")
      |> render_click()

    {:ok, _documents, _} = follow_redirect(result, conn, "/admin/incoming-documents")
  end

  test "billing sidebar links navigate across the module", %{conn: conn} do
    {:ok, documents, _} = live(conn, "/admin/billing")
    result = documents |> element("#billing-desktop-transfers") |> render_click()
    {:ok, transfers, _} = follow_redirect(result, conn, "/admin/billing/transfers")
    assert has_element?(transfers, "#billing-desktop-transfers[aria-current='page']")
    result = transfers |> element("#billing-mobile-bank") |> render_click()
    {:ok, bank, _} = follow_redirect(result, conn, "/admin/billing/bank")
    assert has_element?(bank, "#billing-desktop-bank[aria-current='page']")
  end

  test "customer form requires only a name and keeps optional fields in collapsed details", %{
    conn: conn,
    booking: booking
  } do
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    assert has_element?(view, "#billing-customer input[name='buyer[name]'][required]")
    assert has_element?(view, "#billing-customer-details summary", "Další údaje")
    refute has_element?(view, "#billing-customer-details[open]")
    refute has_element?(view, "#billing-customer-details [required]")

    attrs =
      Map.new(~w(street city postcode country company_id vat_id email), &{&1, ""})
      |> Map.put("name", "Jana Nováková")

    view |> form("#billing-customer", buyer: attrs) |> render_submit()
    assert Billing.customer(booking.id).data["street"] == ""
    view |> element("#new-document-final") |> render_click()
    view |> form("#billing-issue", issue: %{kind: "final"}) |> render_change()
    assert has_element?(view, "#document-preview", "Jana Nováková")
    view |> form("#billing-issue") |> render_submit()
    [document] = Billing.list_documents(%{"booking_id" => booking.id})
    assert document.snapshot["customer"]["name"] == "Jana Nováková"
    assert document.snapshot["customer"]["country"] == ""
  end

  test "new customers default to the Czech country name and retain its accounting code", %{
    conn: conn,
    booking: booking
  } do
    Repo.delete!(Billing.customer(booking.id))
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")

    selector = "#billing-customer input[name='buyer[country]'][value='Česká Republika']"
    assert has_element?(view, selector)

    view
    |> form("#billing-customer", buyer: %{name: "Jana Nováková", country: "Česká Republika"})
    |> render_submit()

    assert Billing.customer(booking.id).data["country"] == "CZ"
    document = issue!(booking, "final")
    assert CozyCheckout.Billing.Pdf.html(document) =~ "Česká Republika"

    {:ok, reloaded, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    assert has_element?(reloaded, selector)
  end

  test "customer name validation keeps the entered optional details on error", %{
    conn: conn,
    booking: booking
  } do
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    render_submit(view, "customer", %{"buyer" => %{"name" => "  ", "city" => "Liberec"}})
    assert has_element?(view, "#flash-error", "název/jméno")
    assert has_element?(view, "#billing-customer input[name='buyer[city]'][value='Liberec']")
    assert Billing.customer(booking.id).data["name"] == "Základní škola"
  end

  test "booking flow previews and issues a real document without changing occupancy", %{
    conn: conn,
    booking: booking
  } do
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    assert has_element?(view, "#active-payer h2", "Kalkulace a doklady:")

    view
    |> form("#billing-issue", issue: %{kind: "advance", percent: "50"})
    |> render_change()

    assert has_element?(view, "#advance-preview-breakdown", "Rozpis pobytu a objednaných služeb")

    assert has_element?(
             view,
             "#advance-preview-breakdown",
             "50,00 % z 5 700,00 CZK = 2 850,00 CZK"
           )

    assert has_element?(view, "#document-preview", "2 850,00 CZK")
    refute has_element?(view, "#document-preview", "Přijatá záloha")
    refute has_element?(view, "#document-preview", "1 × 1")
    view |> form("#billing-issue") |> render_submit()
    assert length(Billing.list_documents(%{"booking_id" => booking.id})) == 1
    assert CozyCheckout.Bookings.get_occupancy_for_date(booking.check_in_date) == 2
    [document] = Billing.list_documents(%{"booking_id" => booking.id})

    assert has_element?(
             view,
             "#billing-document-pdf-#{document.id}[href='/admin/billing/documents/#{document.id}/pdf']"
           )

    assert has_element?(view, "#billing-document-email-#{document.id}")
    refute has_element?(view, "#billing-items .badge", "Osoby")
  end

  test "inline edits preview totals, block issuance, survive refresh and save together", %{
    conn: conn,
    booking: booking
  } do
    invoice = Billing.calculation(booking.id)
    adult = Enum.find(invoice.items, &(&1.name == "Dospělí"))
    child = Enum.find(invoice.items, &(&1.name == "Děti do 12 let"))
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    refute has_element?(view, "#billing-item")

    view |> form("#billing-issue", issue: %{kind: "advance", percent: "50"}) |> render_change()
    assert has_element?(view, "#document-preview")

    attrs = %{
      adult.id => %{quantity: "3", nights: "2", price_per_night: "1000"},
      child.id => %{quantity: "1"}
    }

    view |> form("#billing-items-form", items: attrs) |> render_change()
    assert has_element?(view, "#billing-items-status", "Máte neuložené změny")
    assert has_element?(view, "#billing-item-#{adult.id}", "6 000,00")
    refute has_element?(view, "#document-preview")
    assert Billing.calculation(booking.id).total_price == invoice.total_price
    render_submit(view, "preview", %{"issue" => %{"kind" => "final"}})
    render_click(view, "issue")
    assert Billing.list_documents(%{"booking_id" => booking.id}) == []
    render_click(view, "refresh")
    assert has_element?(view, "#item-#{adult.id}_quantity[value='3']")
    view |> form("#billing-items-form", items: attrs) |> render_submit()
    saved = Billing.calculation(booking.id)
    assert Enum.find(saved.items, &(&1.id == adult.id)).quantity == 3
    assert Enum.find(saved.items, &(&1.id == child.id)).quantity == 1
    assert Decimal.equal?(saved.total_price, "8640")
    assert has_element?(view, "#billing-items-status", "Všechny změny jsou uloženy")
    assert has_element?(view, "#billing-save-items[disabled]")
    assert CozyCheckout.Bookings.get_occupancy_for_date(booking.check_in_date) == 2
  end

  test "invalid rows remain editable and discard restores persisted values", %{
    conn: conn,
    booking: booking
  } do
    invoice = Billing.calculation(booking.id)
    adult = Enum.find(invoice.items, &(&1.name == "Dospělí"))
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    render_submit(view, "save-items", %{"items" => %{adult.id => %{"quantity" => "-1"}}})
    assert has_element?(view, "#billing-item-#{adult.id} .text-error")
    assert Billing.calculation(booking.id).total_price == invoice.total_price
    assert has_element?(view, "#item-#{adult.id}_quantity[value='-1']")
    view |> element("#billing-discard-items") |> render_click()
    assert has_element?(view, "#item-#{adult.id}_quantity[value='2']")
    assert has_element?(view, "#billing-save-items[disabled]")
  end

  test "invalid numeric input blocks issuance even when casting produces no changes", %{
    conn: conn,
    booking: booking
  } do
    adult = Enum.find(Billing.calculation(booking.id).items, &(&1.name == "Dospělí"))
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    render_change(view, "change-items", %{"items" => %{adult.id => %{"quantity" => "1.5"}}})
    assert has_element?(view, "#billing-items-status", "Máte neuložené změny")
    render_submit(view, "preview", %{"issue" => %{"kind" => "final"}})
    refute has_element?(view, "#document-preview")
    assert has_element?(view, "#flash-error", "Nejprve uložte")
  end

  test "explicit repricing refreshes inline prices and missing prices remain blank", %{
    conn: conn,
    booking: booking
  } do
    adult = Enum.find(Billing.calculation(booking.id).items, &(&1.name == "Dospělí"))
    {:ok, _} = Billing.save_item(booking.id, %{"price_per_night" => ""}, adult.id)
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    assert has_element?(view, "#item-#{adult.id}_price_per_night[placeholder='Chybí cena']")
    assert has_element?(view, "#billing-items-form", "Doplňte ceny")
    render_click(view, "pricing")
    render_click(view, "apply-pricing")
    assert has_element?(view, "#item-#{adult.id}_price_per_night[value='950.00']")
    assert has_element?(view, "#billing-save-items[disabled]")
  end

  test "recreation fee starts blank and supports entering and clearing a manual person count", %{
    conn: conn,
    booking: booking
  } do
    invoice = Billing.calculation(booking.id)
    fee = Enum.find(invoice.items, &(&1.name == "Rekreační poplatek"))
    adult = Enum.find(invoice.items, &(&1.name == "Dospělí"))
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")

    assert has_element?(
             view,
             "#item-#{fee.id}_quantity[value=''][placeholder='Doplňte počet osob']"
           )

    refute has_element?(view, "#item-#{fee.id}_quantity[required]")
    assert has_element?(view, "#billing-save-items[disabled]")

    view
    |> form("#billing-items-form", items: %{adult.id => %{quantity: "3"}})
    |> render_submit()

    assert Decimal.equal?(Billing.calculation(booking.id).total_price, "8550")
    assert has_element?(view, "#item-#{fee.id}_quantity[value='']")

    view
    |> form("#billing-items-form", items: %{fee.id => %{quantity: "2"}})
    |> render_submit()

    assert Decimal.equal?(Billing.calculation(booking.id).total_price, "8760")
    assert has_element?(view, "#item-#{fee.id}_quantity[value='2']")

    render_change(view, "change-items", %{"items" => %{fee.id => %{"quantity" => "-1"}}})
    assert has_element?(view, "#item-#{fee.id}_quantity[value='-1']")
    assert has_element?(view, "#billing-item-#{fee.id} .text-error")

    view
    |> form("#billing-items-form", items: %{fee.id => %{quantity: ""}})
    |> render_submit()

    assert Decimal.equal?(Billing.calculation(booking.id).total_price, "8550")
    assert has_element?(view, "#item-#{fee.id}_quantity[value='']")
    assert has_element?(view, "#billing-save-items[disabled]")
  end

  test "new items and removals are drafts until the common save", %{conn: conn, booking: booking} do
    invoice = Billing.calculation(booking.id)
    adult = Enum.find(invoice.items, &(&1.name == "Dospělí"))
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    render_click(view, "remove-item", %{"id" => adult.id})
    assert has_element?(view, "#billing-item-#{adult.id}", "Bude odstraněno")
    assert length(Billing.calculation(booking.id).items) == 4
    render_click(view, "restore-item", %{"id" => adult.id})
    assert has_element?(view, "#billing-save-items[disabled]")
    view |> element("#billing-add-item") |> render_click()
    html = render(view)
    [_, key] = Regex.run(~r/id="item-([a-f0-9-]+)_name"[^>]*value=""/, html)

    attrs = %{
      key => %{
        name: "Poplatek z pobytu",
        quantity: "2",
        nights: "3",
        price_per_night: "50",
        tax_mode: "outside"
      }
    }

    view |> form("#billing-items-form", items: attrs) |> render_change()
    assert length(Billing.calculation(booking.id).items) == 4
    view |> form("#billing-items-form", items: attrs) |> render_submit()
    fee = Enum.find(Billing.calculation(booking.id).items, &(&1.name == "Poplatek z pobytu"))
    assert fee.item_type == "extra"
    assert fee.tax_mode == "outside"
    assert Decimal.equal?(fee.total, "300")
    assert CozyCheckout.Bookings.get_occupancy_for_date(booking.check_in_date) == 2
    render_click(view, "remove-item", %{"id" => fee.id})
    view |> form("#billing-items-form") |> render_submit()
    assert length(Billing.calculation(booking.id).items) == 4
  end

  test "concurrent edits are rejected without losing draft input", %{conn: conn, booking: booking} do
    adult = Enum.find(Billing.calculation(booking.id).items, &(&1.name == "Dospělí"))
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    attrs = %{adult.id => %{quantity: "4"}}
    view |> form("#billing-items-form", items: attrs) |> render_change()
    {:ok, _} = Billing.save_item(booking.id, %{"quantity" => "3"}, adult.id)
    view |> form("#billing-items-form", items: attrs) |> render_submit()
    assert has_element?(view, "#flash-error", "mezitím změnila")
    assert has_element?(view, "#item-#{adult.id}_quantity[value='4']")
    assert Enum.find(Billing.calculation(booking.id).items, &(&1.id == adult.id)).quantity == 3
  end

  test "calculation notices clear from the whole notice and stay cleared after refresh", %{
    conn: conn,
    booking: booking
  } do
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")

    for _attempt <- 1..2 do
      view
      |> form("#billing-customer", buyer: %{name: "Test Customer", country: "CZ"})
      |> render_submit()

      assert has_element?(view, "#flash-info", "Uloženo")
      view |> element("#flash-info") |> render_click()
      refute has_element?(view, "#flash-info")

      render_click(view, "refresh")
      refute has_element?(view, "#flash-info")
    end
  end

  test "document email can be checked and sent from the calculation without navigating away", %{
    conn: conn,
    booking: booking
  } do
    document = issue!(booking, "advance")
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    view |> element("#billing-document-email-#{document.id}") |> render_click()
    assert has_element?(view, "#billing-email-modal")
    assert has_element?(view, "#billing-email-modal-description", document.number)

    defaults = Billing.Email.defaults(document)

    assert has_element?(
             view,
             "#billing-booking-email input[name='email[subject]'][value='#{defaults["subject"]}']"
           )

    assert has_element?(
             view,
             "#billing-booking-email textarea[name='email[body]']",
             "Michal a Lucka"
           )

    assert has_element?(
             view,
             "#billing-booking-email input[name='email[recipient]'][value='school@example.com']"
           )

    attrs = %{
      recipient: "test@example.com",
      subject: "Záloha na pobyt",
      body: "Dobrý den, zasíláme výzvu."
    }

    view |> form("#billing-booking-email", email: attrs) |> render_submit()
    assert has_element?(view, "#billing-booking-email-error", "souhlas")
    assert Billing.list_deliveries(document.id) == []

    assert has_element?(
             view,
             "#billing-booking-email input[name='email[recipient]'][value='test@example.com']"
           )

    view
    |> form("#billing-booking-email", email: Map.put(attrs, :consent, true))
    |> render_submit()

    refute has_element?(view, "#billing-email-modal")
    assert has_element?(view, "#billing-documents")
    assert has_element?(view, "#flash-info", "E-mail zařazen k odeslání")
    [delivery] = Billing.list_deliveries(document.id)
    assert delivery.recipient == "test@example.com"
    assert delivery.subject == attrs.subject
    assert delivery.body == attrs.body
    assert delivery.consented_at
    assert delivery.state == "queued"

    assert Repo.get_by!(Oban.Job, worker: "CozyCheckout.Workers.BillingEmailWorker").args == %{
             "delivery_id" => delivery.id
           }

    # A repeated click from the now-closed composer cannot enqueue another delivery.
    render_submit(view, "email", %{"email" => %{"consent" => "true"}})
    assert length(Billing.list_deliveries(document.id)) == 1
    job = %Oban.Job{args: %{"delivery_id" => delivery.id}, attempt: 1, max_attempts: 5}
    assert :ok = CozyCheckout.Workers.BillingEmailWorker.perform(job)
    stored = Billing.get_document!(document.id)

    assert_email_sent(fn email ->
      email.to == [{"", "test@example.com"}] and hd(email.attachments).data == stored.pdf
    end)
  end

  test "email composer validates recipients, cancels cleanly and only opens this booking's documents",
       %{conn: conn, booking: booking} do
    document = issue!(booking, "advance")
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    render_click(view, "compose-email", %{"id" => Ecto.UUID.generate()})
    refute has_element?(view, "#billing-email-modal")
    view |> element("#billing-document-email-#{document.id}") |> render_click()

    view
    |> form("#billing-booking-email", email: %{recipient: "invalid", consent: true})
    |> render_submit()

    assert has_element?(view, "#billing-booking-email-error")
    assert Billing.list_deliveries(document.id) == []
    render_click(view, "close-email")
    refute has_element?(view, "#billing-email-modal")
    assert has_element?(view, "#billing-items")
    assert CozyCheckout.Bookings.get_occupancy_for_date(booking.check_in_date) == 2
  end

  test "seasons calendar exposes missing dates and supports explicit reprice", %{
    conn: conn,
    booking: booking,
    season: season
  } do
    {:ok, view, _} = live(conn, "/admin/accommodation-prices")
    assert has_element?(view, "#season-calendar")
    Billing.delete_season(season.id)
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    assert render(view) =~ "chybí sezonní ceník"
    assert render_click(element(view, "button[phx-click=pricing]")) =~ "Náhled přecenění"
  end

  test "settings, document detail and filters render", %{conn: conn, booking: booking} do
    final = issue!(booking, "final")
    {:ok, view, _} = live(conn, "/admin/billing/settings")
    assert has_element?(view, "#billing-profile")
    assert has_element?(view, "#billing-series input[name='series[prefix]'][value='COZY-ZF']")
    {:ok, view, _} = live(conn, "/admin/billing/documents/#{final.id}")
    assert has_element?(view, "#billing-email")
    assert has_element?(view, "#billing-correction")
    {:ok, view, _} = live(conn, "/admin/billing")
    assert render(view) =~ final.number
    view |> form("#billing-filter", filter: %{number: "NO-MATCH"}) |> render_submit()
    refute render(view) =~ final.number
    assert Repo.get!(CozyCheckout.Billing.Document, final.id).pdf == nil
  end

  test "manual accommodation export is available on an authenticated advance detail", %{
    conn: conn,
    booking: booking
  } do
    alias CozyCheckout.Abra.Accommodation
    previous = Application.get_env(:cozy_checkout, :abra_accommodation)

    Application.put_env(:cozy_checkout, :abra_accommodation,
      enabled: true,
      enabled_from: ~U[2020-01-01 00:00:00Z],
      base_url: "https://accounting.test",
      company_id: "test",
      username: "test",
      password: "test",
      advance_type_code: "ZÁLOHA",
      bank_account_code: "BANKOVNÍ ÚČET"
    )

    on_exit(fn -> Application.put_env(:cozy_checkout, :abra_accommodation, previous) end)
    doc = issue_without_abra!(booking, "advance")
    {:ok, view, _} = live(conn, "/admin/billing/documents/#{doc.id}")
    assert has_element?(view, "#accommodation-abra-export", "Exportovat do ABRA")
    view |> element("#accommodation-abra-export") |> render_click()
    assert has_element?(view, "#accommodation-abra", "Čeká na export")
    refute has_element?(view, "#accommodation-abra-export")
    assert Accommodation.get_export(doc.id).state == "queued"

    assert {:error, {:redirect, %{to: "/admin/login"}}} =
             live(build_conn(), "/admin/billing/documents/#{doc.id}")
  end

  test "automatic export states appear in lists and booking, and the PIN-protected overview retries",
       %{conn: conn, booking: booking} do
    alias CozyCheckout.Abra.{Accommodation, AccommodationExport}
    old = Application.get_env(:cozy_checkout, :abra_accommodation)

    Application.put_env(:cozy_checkout, :abra_accommodation,
      enabled: true,
      enabled_from: ~U[2020-01-01 00:00:00Z],
      base_url: "https://accounting.test",
      company_id: "test",
      username: "test",
      password: "test",
      advance_type_code: "ZÁLOHA",
      bank_account_code: "TEST"
    )

    on_exit(fn -> Application.put_env(:cozy_checkout, :abra_accommodation, old) end)
    doc = issue!(booking, "advance")
    export = Accommodation.get_export(doc.id)

    export
    |> Ecto.Changeset.change(state: "failed", error: "Testovací chyba přenosu")
    |> Repo.update!()

    {:ok, view, _} = live(conn, "/admin/billing")
    assert has_element?(view, "#abra-status-#{doc.id}", "Testovací chyba přenosu")
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    assert has_element?(view, "#abra-status-#{doc.id}", "Chyba přenosu")
    {:ok, view, _} = live(conn, "/admin/billing/transfers")
    selector = "#abra-transfer-document-#{export.id}"
    assert has_element?(view, selector, doc.number)
    view |> element(selector <> " button[phx-click=retry]") |> render_click()
    refute has_element?(view, selector)
    assert Repo.get!(AccommodationExport, export.id).state == "queued"
    assert Repo.aggregate(AccommodationExport, :count) == 1

    assert {:error, {:redirect, %{to: "/admin/login"}}} =
             live(build_conn(), "/admin/billing/transfers")
  end

  test "PDF and billing administration require authentication", %{booking: booking} do
    final = issue!(booking, "final")
    conn = build_conn() |> get("/admin/billing/documents/#{final.id}/pdf")
    assert redirected_to(conn) == "/admin/login"
    assert {:error, {:redirect, %{to: "/admin/login"}}} = live(build_conn(), "/admin/billing")
  end

  test "authenticated PDF download generates a real advance PDF", %{conn: conn, booking: booking} do
    doc = issue!(booking, "advance")
    conn = get(conn, "/admin/billing/documents/#{doc.id}/pdf")
    assert response(conn, 200) =~ "%PDF-"
    assert get_resp_header(conn, "content-type") == ["application/pdf; charset=utf-8"]
    assert Billing.get_document!(doc.id).pdf == conn.resp_body
  end

  test "reservation list links to actual billing and filters on the recorded payment", %{
    conn: conn,
    booking: booking
  } do
    {:ok, _} = CozyCheckout.Bookings.update_invoice_state(Billing.calculation(booking.id), "paid")
    {:ok, view, _} = live(conn, "/admin/bookings?show_all=true")
    assert has_element?(view, "#booking-billing-#{booking.id}", "Bez dokladu")
    refute has_element?(view, "button[phx-value-state]")
    refute has_element?(view, "#booking-payment-#{booking.id}")

    final = issue!(booking, "final", %{"due_on" => to_string(Date.add(Billing.today(), -1))})
    {:ok, view, _} = live(conn, "/admin/bookings?invoice_state=unpaid&show_all=true")
    assert has_element?(view, "#booking-billing-#{booking.id}", final.number)

    assert has_element?(
             view,
             "#booking-billing-details-#{booking.id}[popover='auto']",
             final.number
           )

    assert has_element?(
             view,
             "#booking-billing-trigger-#{booking.id}[aria-haspopup='dialog']",
             "Neuhrazeno"
           )

    refute has_element?(view, "#booking-billing-trigger-#{booking.id}", final.number)
    refute has_element?(view, "#booking-billing-trigger-#{booking.id}", "5 700")
    assert has_element?(view, "#booking-payment-#{booking.id}", "Neuhrazeno")
    assert has_element?(view, "#booking-overdue-#{booking.id}", "Po splatnosti")
    assert has_element?(view, "#booking-balance-#{booking.id}", "5 700")
    assert has_element?(view, "#bookings-filter option[value='unpaid'][selected]")

    view |> form("#bookings-filter", invoice_state: "paid") |> render_change()
    refute has_element?(view, "#booking-row-#{booking.id}")
    receipt!(booking, "5700", %{"paid_on" => to_string(Billing.today())})
    {:ok, view, _} = live(conn, "/admin/bookings?invoice_state=paid&show_all=true")
    assert has_element?(view, "#booking-payment-#{booking.id}", "Uhrazeno")
    refute has_element?(view, "#booking-overdue-#{booking.id}")
    assert has_element?(view, "#booking-balance-#{booking.id}", "K úhradě")

    assert has_element?(
             view,
             "#booking-balance-#{booking.id}",
             CozyCheckoutWeb.CurrencyHelper.format_currency(Decimal.new(0))
           )

    assert has_element?(
             view,
             "#booking-billing-link-#{booking.id}[href='/admin/bookings/#{booking.id}/billing']"
           )
  end

  test "private stays show no financial balance or payment forms and can return to normal billing",
       %{conn: conn, booking: booking} do
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    view |> element("button[phx-click=personal]") |> render_click()
    assert has_element?(view, "#billing-personal", "Soukromý pobyt")
    refute has_element?(view, "#billing-payment")
    refute has_element?(view, "#billing-issue")
    assert Billing.list_payments(booking.id) == []
    assert Billing.list_documents(%{"booking_id" => booking.id}) == []

    {:ok, list, _} = live(conn, "/admin/bookings?invoice_state=personal&show_all=true")
    assert has_element?(list, "#booking-billing-#{booking.id}", "Soukromý pobyt")
    refute has_element?(list, "#booking-payment-#{booking.id}")
    refute has_element?(list, "#booking-balance-#{booking.id}")
    {:ok, detail, _} = live(conn, "/admin/bookings/#{booking.id}")
    assert has_element?(detail, "#booking-personal", "bez finanční evidence")

    view |> element("button[phx-click=personal]") |> render_click()
    refute has_element?(view, "#billing-personal")
    assert has_element?(view, "#billing-payment")
    assert has_element?(view, "#billing-issue")
  end

  test "advance preview and issued detail show child categories and the chosen amount", %{
    conn: conn,
    booking: booking
  } do
    for item <- Billing.calculation(booking.id).items, item.name != "Dospělí" do
      assert {:ok, _} = Billing.save_item(booking.id, %{"quantity" => "1"}, item.id)
    end

    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")

    view
    |> form("#billing-issue", issue: %{kind: "advance", advance_mode: "amount"})
    |> render_change()

    view
    |> form("#billing-issue", issue: %{kind: "advance", amount: "2000"})
    |> render_change()

    assert has_element?(view, "#advance-preview-breakdown td", "Děti do 2 let")
    assert has_element?(view, "#advance-preview-breakdown td", "Děti do 12 let")
    assert has_element?(view, "#advance-preview-breakdown th", "Jedn. cena s DPH")
    assert has_element?(view, "#advance-preview-breakdown td", "950,00 CZK")
    assert has_element?(view, "#advance-preview-breakdown", "Záloha zadaná částkou: 2 000,00 CZK")
    refute has_element?(view, "#advance-preview-breakdown", ~r/50(?:,0+)? %/)
    view |> form("#billing-issue") |> render_submit()
    [document] = Billing.list_documents(%{"booking_id" => booking.id})
    {:ok, detail, _} = live(conn, "/admin/billing/documents/#{document.id}")
    assert has_element?(detail, "#advance-document-breakdown td", "Děti do 2 let")
    assert has_element?(detail, "#advance-document-breakdown td", "Děti do 12 let")

    assert has_element?(
             detail,
             "#advance-document-breakdown",
             "Záloha zadaná částkou: 2 000,00 CZK"
           )
  end

  test "rapid payer entry resets identity, keeps common quantities and scopes the editor", %{
    conn: conn,
    booking: booking
  } do
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    view |> element("button[phx-click='new_account']") |> render_click()

    view
    |> form("#payer-form",
      account: %{
        name: "Novákovi",
        adults: "1",
        infants: "0",
        children: "1",
        email: "family@example.com"
      }
    )
    |> render_submit(%{"next" => "true"})

    assert has_element?(view, "#payer-form input[name='account[name]']")
    refute has_element?(view, "#payer-form input[name='account[name]'][value='Novákovi']")
    assert has_element?(view, "#allocation-summary", "Rozděleno 4/2 osob")
    [_, payer] = Billing.list_accounts(booking.id)
    assert Billing.customer(payer).data["email"] == "family@example.com"
    assert Bookings.get_booking!(booking.id).adults == 2
    assert Billing.list_documents(%{"booking_id" => booking.id}) == []
    view |> element("button[phx-click='cancel_account']") |> render_click()
    assert has_element?(view, "h2", "Kalkulace a doklady: Novákovi")
    view |> element("button[phx-click='complete_allocation']") |> render_click()
    assert Bookings.get_booking!(booking.id).allocation_completed_at

    assert has_element?(
             view,
             "button[phx-click='complete_allocation']",
             "Znovu otevřít rozdělení"
           )

    view
    |> element(
      "button[phx-click='select_account'][phx-value-id='#{Billing.account(booking.id).id}']"
    )
    |> render_click()

    assert has_element?(view, "#billing-customer input[value='Základní škola']")
  end

  test "payer guest lookup fills identity while preserving manual billing fields", %{
    conn: conn,
    booking: booking
  } do
    {:ok, guest} =
      CozyCheckout.Guests.create_guest(%{
        name: "Rodina Jelínkova",
        email: "jelinkovi@example.com"
      })

    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    view |> element("button[phx-click='new_account']") |> render_click()

    view
    |> form("#payer-form",
      account: %{name: "Rozpracováno", adults: "2", infants: "1", children: "3", city: "Brno"}
    )
    |> render_change()

    view |> element("#payer-guest-search") |> render_keyup(%{"value" => "je"})
    refute has_element?(view, "#payer-guest-suggestions")
    view |> element("#payer-guest-search") |> render_keyup(%{"value" => "jelinkovi@"})
    assert has_element?(view, "#payer-guest-suggestions", guest.name)
    assert has_element?(view, "#payer-guest-suggestions", guest.email)

    view
    |> element("#payer-guest-suggestions button[phx-value-id='#{guest.id}']")
    |> render_click()

    refute has_element?(view, "#payer-guest-suggestions")
    assert has_element?(view, "#payer-form input[name='account[name]'][value='#{guest.name}']")
    assert has_element?(view, "#payer-form input[name='account[email]'][value='#{guest.email}']")
    assert has_element?(view, "#payer-form input[name='account[city]'][value='Brno']")
    assert has_element?(view, "#payer-form input[name='account[adults]'][value='2']")
    assert has_element?(view, "#payer-form input[name='account[infants]'][value='1']")
    assert has_element?(view, "#payer-form input[name='account[children]'][value='3']")

    view |> form("#payer-form", account: %{name: "Jelínkovi upraveno"}) |> render_submit()
    payer = Enum.find(Billing.list_accounts(booking.id), &(&1.name == "Jelínkovi upraveno"))
    assert payer.adults == 2
    assert Billing.customer(payer).data["email"] == guest.email
    assert Billing.customer(payer).data["city"] == "Brno"
    assert CozyCheckout.Guests.get_guest!(guest.id).name == guest.name
  end

  test "editing a payer supports guests without email and an empty lookup result", %{
    conn: conn,
    booking: booking
  } do
    {:ok, guest} = CozyCheckout.Guests.create_guest(%{name: "Host bez emailu"})
    payer = Billing.account(booking.id)
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")

    view
    |> element("button[phx-click='edit_account'][phx-value-id='#{payer.id}']")
    |> render_click()

    view |> element("#payer-guest-search") |> render_keyup(%{"value" => "nenalezeny-host"})
    assert render(view) =~ "Žádný host nenalezen"
    view |> element("#payer-guest-search") |> render_keyup(%{"value" => "Host bez"})

    view
    |> element("#payer-guest-suggestions button[phx-value-id='#{guest.id}']")
    |> render_click()

    assert has_element?(view, "#payer-form input[name='account[email]'][value='']")
    view |> form("#payer-form") |> render_submit()
    assert Billing.account(booking.id).id == payer.id
    assert Billing.account(booking.id).name == guest.name
    assert Billing.customer(payer).data["email"] in [nil, ""]
  end

  test "payer tabs show category counts and document states and switch the active editor", %{
    conn: conn,
    booking: booking
  } do
    {:ok, payer} =
      Billing.save_account(booking.id, %{
        "name" => "Rodina se třemi dětmi",
        "adults" => "2",
        "infants" => "1",
        "children" => "2"
      })

    default = Billing.account(booking.id)
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    tab = "#payer-tab-#{payer.id}"
    assert has_element?(view, "nav[aria-label='Plátci rezervace'] #{tab}")
    assert has_element?(view, "#payer-tab-#{default.id}[aria-pressed='true']")
    assert has_element?(view, "#{tab}[aria-pressed='false']", payer.name)

    for label <- [
          "Celkem osob: 5",
          "Dospělí: 2",
          "Děti do 12 let: 2",
          "Děti do 2 let: 1",
          "Bez dokladu",
          "Bez konečné faktury"
        ] do
      assert has_element?(view, "#{tab} [aria-label='#{label}'][title='#{label}']")
    end

    refute has_element?(view, "button[phx-click='edit_account'][phx-value-id='#{payer.id}']")
    view |> element(tab) |> render_click()
    assert has_element?(view, "#{tab}[aria-pressed='true']")
    assert has_element?(view, "#active-payer-counts", "5 osob")
    assert has_element?(view, "#active-payer-counts", "Dospělí: 2")
    assert has_element?(view, "#active-payer-counts", "Děti do 12 let: 2")
    assert has_element?(view, "#active-payer-counts", "Děti do 2 let: 1")
    assert has_element?(view, "#payer-tab-#{default.id}[aria-pressed='false']")
    assert has_element?(view, "button[phx-click='edit_account'][phx-value-id='#{payer.id}']")
    assert has_element?(view, "h2", "Kalkulace a doklady: #{payer.name}")

    assert has_element?(
             view,
             "#billing-items-form input[aria-label='Počet – Dospělí'][value='2']"
           )

    adult_item = Enum.find(Billing.calculation(payer).items, &(&1.name == "Dospělí"))

    view
    |> form("#billing-items-form", %{"items" => %{adult_item.id => %{"quantity" => "3"}}})
    |> render_submit()

    assert has_element?(view, "#active-payer-counts", "6 osob")
    assert has_element?(view, "#active-payer-counts", "Dospělí: 3")
    assert Billing.account(booking.id).adults == default.adults
    assert has_element?(view, "button[phx-click='complete_allocation']", "Potvrdit rozdělení")

    view |> element("button[phx-click='complete_allocation']") |> render_click()
    assert Bookings.get_booking!(booking.id).allocation_completed_at
    assert Billing.list_documents(%{"booking_id" => booking.id}) == []

    assert has_element?(
             view,
             "button[phx-click='complete_allocation']",
             "Znovu otevřít rozdělení"
           )
  end

  test "payer tab colours follow issued documents and final settlement", %{
    conn: conn,
    booking: booking
  } do
    # Tabs are shown only when there is more than one payer.
    {:ok, _other_payer} =
      Billing.save_account(booking.id, %{
        "name" => "Druhá rodina",
        "adults" => "1",
        "infants" => "0",
        "children" => "0"
      })

    payer = Billing.account(booking.id)
    tab = "#payer-tab-#{payer.id}"
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")

    assert has_element?(
             view,
             "#{tab}[data-billing-state='no_document'].bg-slate-100",
             "Bez dokladu"
           )

    issue!(booking, "advance", %{"percent" => "30"})
    issue!(booking, "advance", %{"percent" => "20"})
    view |> element("button[phx-click='refresh']") |> render_click()

    assert has_element?(
             view,
             "#{tab}[data-billing-state='advance'].bg-amber-50",
             "Záloha 50,00 %"
           )

    receipt!(booking, "5700")
    view |> element("button[phx-click='refresh']") |> render_click()

    assert has_element?(
             view,
             "#{tab}[data-billing-state='advance'].bg-amber-50",
             "Záloha 50,00 %"
           )

    final = issue!(booking, "final")
    view |> element("button[phx-click='refresh']") |> render_click()
    assert has_element?(view, "#{tab}[data-billing-state='paid'].bg-emerald-50", "Zaplaceno")

    receipt!(booking, "100", %{"document_id" => final.id, "paid_on" => to_string(final.tax_date)})
    view |> element("button[phx-click='refresh']") |> render_click()

    assert has_element?(
             view,
             "#{tab}[data-billing-state='paid'].bg-emerald-50",
             "Zaplaceno · přeplatek"
           )
  end

  test "final invoice tab stays blue until the full final balance is paid", %{
    conn: conn,
    booking: booking
  } do
    # Tabs are shown only when there is more than one payer.
    {:ok, _other_payer} =
      Billing.save_account(booking.id, %{
        "name" => "Druhá rodina",
        "adults" => "1",
        "infants" => "0",
        "children" => "0"
      })

    payer = Billing.account(booking.id)
    final = issue!(booking, "final")
    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing")
    tab = "#payer-tab-#{payer.id}"
    assert has_element?(view, "#{tab}[data-billing-state='final'].bg-blue-50", "Konečná faktura")

    receipt!(booking, "100", %{"document_id" => final.id, "paid_on" => to_string(final.tax_date)})
    view |> element("button[phx-click='refresh']") |> render_click()
    assert has_element?(view, "#{tab}[data-billing-state='final'].bg-blue-50", "Konečná faktura")

    receipt!(booking, "5600", %{"document_id" => final.id, "paid_on" => to_string(final.tax_date)})

    view |> element("button[phx-click='refresh']") |> render_click()
    assert has_element?(view, "#{tab}[data-billing-state='paid'].bg-emerald-50", "Zaplaceno")
  end

  test "payer query links open the intended family's documents", %{conn: conn, booking: booking} do
    {:ok, payer} =
      Billing.save_account(booking.id, %{
        "name" => "Novákovi",
        "adults" => "1",
        "infants" => "0",
        "children" => "0"
      })

    {:ok, view, _} = live(conn, "/admin/bookings/#{booking.id}/billing?payer=#{payer.id}")
    assert has_element?(view, "h2", "Kalkulace a doklady: Novákovi")
    assert has_element?(view, "#billing-customer input[name='buyer[name]'][value='Novákovi']")
  end
end
