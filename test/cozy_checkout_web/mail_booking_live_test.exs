defmodule CozyCheckoutWeb.MailBookingLiveTest do
  use CozyCheckoutWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  import Ecto.Query
  alias CozyCheckout.{Correspondence, Repo}
  alias CozyCheckout.Bookings.Booking
  alias CozyCheckout.Guests.Guest
  alias CozyCheckout.Correspondence.{Assignment, BookingCreation, BookingCreations, Message}
  alias CozyCheckoutWeb.AdminAuth

  setup %{conn: conn} do
    previous = Application.get_env(:cozy_checkout, :admin_pin_hash)
    Application.put_env(:cozy_checkout, :admin_pin_hash, AdminAuth.hash_pin("482731"))

    on_exit(fn ->
      if previous,
        do: Application.put_env(:cozy_checkout, :admin_pin_hash, previous),
        else: Application.delete_env(:cozy_checkout, :admin_pin_hash)
    end)

    {:ok,
     conn:
       Plug.Test.init_test_session(conn, %{AdminAuth.session_key() => System.system_time(:second)})}
  end

  defp mail(attrs \\ %{}) do
    {:ok, message} =
      Correspondence.create_message(
        Map.merge(
          %{
            direction: "incoming",
            sent_at: ~U[2026-12-03 12:00:00.000000Z],
            sender: %{"name" => "Nová škola", "address" => "school@example.org"},
            recipients: [],
            subject: Ecto.UUID.generate(),
            text_body: "Dotaz <script>alert('unsafe')</script>"
          },
          attrs
        )
      )

    message
  end

  defp creation_path(kind, id),
    do: "/admin/correspondence/bookings/" <> BookingCreations.token(kind, id, :all)

  test "standalone source detail starts with quotes collapsed", %{conn: conn} do
    body = "Aktuální odpověď.\n\n-----Original Message-----\nFrom: earlier@example.org\nOld body"
    message = mail(%{text_body: body})
    {:ok, view, _} = live(conn, "/admin/correspondence/messages/#{message.id}")
    assert has_element?(view, ".mail-current-text", "Aktuální odpověď.")
    refute has_element?(view, ".mail-current-text", "Old body")
    assert has_element?(view, "details.mail-quoted-history:not([open])", "Old body")
  end

  test "message and open thread offer creation; routes retain PIN authentication", %{conn: conn} do
    message = mail()
    {:ok, view, _} = live(conn, "/admin/correspondence?show_done=true&scope=all")
    view |> element("#thread-#{message.conversation_id} [data-open-thread]") |> render_click()
    assert has_element?(view, "a[href^='/admin/correspondence/bookings/']", "Vytvořit rezervaci")
    {:ok, list, _} = live(conn, "/admin/correspondence?show_done=true&scope=all&view=messages")

    assert has_element?(
             list,
             "#message-#{message.id} a[href^='/admin/correspondence/bookings/']",
             "Vytvořit rezervaci"
           )

    unauthenticated = Plug.Test.init_test_session(build_conn(), %{})

    assert {:error, {:redirect, %{to: "/admin/login"}}} =
             live(unauthenticated, creation_path("message", message.id))

    assert {:error, {:redirect, %{to: "/admin/login"}}} =
             live(unauthenticated, "/admin/correspondence/messages/#{message.id}")
  end

  test "prepared guest is deferred until explicit booking save and retry opens the original", %{
    conn: conn
  } do
    message = mail()
    before = Repo.get!(Message, message.id)
    route = creation_path("message", message.id)
    {:ok, view, _} = live(conn, route)
    assert has_element?(view, "input#guest-search[value='Nová škola']")
    refute has_element?(view, "[phx-click=toggle-ai]")
    view |> element("#guest-search") |> render_focus()
    view |> element("[phx-click=show_create_guest_modal]") |> render_click()

    assert has_element?(
             view,
             "#guest-form input[name='guest[email]'][value='school@example.org']"
           )

    view
    |> form("#guest-form", guest: %{name: "Ověřený host", email: "verified@example.org"})
    |> render_submit()

    assert Repo.aggregate(Guest, :count) == 0
    assert Repo.aggregate(Booking, :count) == 0

    view
    |> element("#booking-source-#{message.id} input[type=checkbox]")
    |> render_change(%{"mail_message_ids" => [message.id]})

    view
    |> form("#booking-form",
      booking: %{check_in_date: "2027-01-11", check_out_date: "2027-01-15", adults: "2"}
    )
    |> render_submit()

    booking = Repo.one!(Booking)
    assert_redirect(view, "/admin/bookings/#{booking.id}?communication=true")
    assert Repo.get!(Guest, booking.guest_id).email == "verified@example.org"
    assert Repo.get_by!(Assignment, message_id: message.id).booking_id == booking.id
    assert Repo.get!(Message, message.id) == before
    assert Repo.aggregate(BookingCreation, :count) == 1
    assert {:error, {:live_redirect, %{to: destination}}} = live(conn, route)
    assert destination == "/admin/bookings/#{booking.id}?communication=true"
    assert Repo.aggregate(Guest, :count) == 1
    assert Repo.aggregate(Booking, :count) == 1
  end

  test "cancelling prepared guest and source selection writes nothing", %{conn: conn} do
    message = mail()
    {:ok, view, _} = live(conn, creation_path("message", message.id))
    view |> element("#guest-search") |> render_focus()
    view |> element("[phx-click=show_create_guest_modal]") |> render_click()
    view |> form("#guest-form", guest: %{name: "Never saved"}) |> render_submit()

    view
    |> element("#booking-source-#{message.id} input[type=checkbox]")
    |> render_change(%{"mail_message_ids" => [message.id]})

    view |> element("a", "Zpět do pošty") |> render_click()
    assert Repo.aggregate(Guest, :count) == 0
    assert Repo.aggregate(Booking, :count) == 0
    assert Repo.aggregate(Assignment, :count) == 0
    assert Repo.aggregate(BookingCreation, :count) == 0
  end

  test "selection survives pagination and only selected messages are assigned", %{conn: conn} do
    first = mail()
    rest = for i <- 1..21, do: mail(%{sent_at: DateTime.add(first.sent_at, i, :second)})
    ids = Enum.map(rest, & &1.id)

    Repo.update_all(from(m in Message, where: m.id in ^ids),
      set: [conversation_id: first.conversation_id]
    )

    guest = Repo.insert!(%Guest{name: "Known school", email: "school@example.org"})
    {:ok, view, _} = live(conn, creation_path("conversation", first.conversation_id))

    latest = List.last(rest)

    view
    |> element("#booking-source-#{latest.id} input[type=checkbox]")
    |> render_change(%{"mail_message_ids" => [latest.id]})

    view |> element("button[phx-click=source-page][phx-value-step=next]") |> render_click()

    assert has_element?(
             view,
             "input[type=hidden][name='mail_message_ids[]'][value='#{latest.id}']"
           )

    last = first

    view
    |> element("#booking-source-#{last.id} input[type=checkbox]")
    |> render_change(%{"mail_message_ids" => [latest.id, last.id]})

    view |> element("#guest-search") |> render_focus()

    view
    |> element("[phx-click=select_guest][phx-value-guest-id='#{guest.id}']")
    |> render_click()

    view
    |> form("#booking-form",
      booking: %{check_in_date: "2027-01-11", check_out_date: "2027-01-15"}
    )
    |> render_submit()

    assert Repo.all(from a in Assignment, select: a.message_id) |> Enum.sort() ==
             Enum.sort([latest.id, last.id])
  end

  test "known guest requires explicit selection and existing bookings are visible", %{conn: conn} do
    message = mail()
    guest = Repo.insert!(%Guest{name: "Known school", email: "school@example.org"})

    booking =
      Repo.insert!(%Booking{
        guest_id: guest.id,
        check_in_date: ~D[2027-01-11],
        check_out_date: ~D[2027-01-15]
      })

    {:ok, view, _} = live(conn, creation_path("message", message.id))
    assert has_element?(view, "input[type=hidden][name='booking[guest_id]']")
    refute has_element?(view, "input[name='booking[guest_id]'][value='#{guest.id}']")

    view |> element("#guest-search") |> render_focus()

    view
    |> element("[phx-click=select_guest][phx-value-guest-id='#{guest.id}']")
    |> render_click()

    assert has_element?(view, "#mail-possible-bookings summary", "Další rezervace hosta")

    assert has_element?(
             view,
             "a[href='/admin/bookings/#{booking.id}?communication=true']",
             "11.01. 2027"
           )

    view
    |> element("#booking-source-#{message.id} input[type=checkbox]")
    |> render_change(%{"mail_message_ids" => []})

    view |> form("#booking-form", booking: %{check_in_date: "2027-01-11"}) |> render_submit()
    assert has_element?(view, "[role=alert]", "Výslovně vyberte")
    assert Repo.aggregate(Booking, :count) == 1
  end

  test "source body is escaped and reading preserves unread and work state", %{conn: conn} do
    message = mail()
    before = Repo.get!(Message, message.id)
    {:ok, view, _} = live(conn, "/admin/correspondence/messages/#{message.id}")

    assert has_element?(
             view,
             "#source-#{message.id}-content .mail-current-text",
             "<script>alert('unsafe')</script>"
           )

    assert render(view) =~ "&lt;script&gt;"
    refute has_element?(view, "article script")
    assert Repo.get!(Message, message.id) == before
    assert has_element?(view, "time", "03.12. 2026 13:00")
  end

  describe "AI booking prefill" do
    setup do
      previous = Application.get_env(:cozy_checkout, :mailbox_reply_ai)
      defaults = Req.default_options()

      Application.put_env(:cozy_checkout, :mailbox_reply_ai,
        enabled: true,
        api_key: "test",
        model: "shared-mail-model"
      )

      Req.default_options(plug: {Req.Test, __MODULE__})
      Req.Test.set_req_test_to_shared()
      Req.Test.verify_on_exit!()

      on_exit(fn ->
        Req.default_options(defaults)

        if previous,
          do: Application.put_env(:cozy_checkout, :mailbox_reply_ai, previous),
          else: Application.delete_env(:cozy_checkout, :mailbox_reply_ai)
      end)

      :ok
    end

    defp ai_response(conn, message) do
      fields =
        for {field, value, quote} <- [
              {"name", "Nová škola", "Nová škola"},
              {"email", "school@example.org", "school@example.org"},
              {"check_in_date", "2027-01-11", "11.01. 2027"},
              {"adults", "2", "2 dospělí"},
              {"notes", "<script>unsafe</script>", "<script>unsafe</script>"}
            ],
            do: %{
              field: field,
              value: value,
              source_id: message.id,
              quote: quote,
              uncertain: false
            }

      Req.Test.json(conn, %{
        "status" => "completed",
        "output" => [
          %{
            "type" => "message",
            "content" => [
              %{
                "type" => "output_text",
                "text" => Jason.encode!(%{fields: fields, warnings: ["Odjezd není uveden."]})
              }
            ]
          }
        ]
      })
    end

    defp ai_form(conn) do
      message = mail(%{text_body: "Příjezd 11.01. 2027, 2 dospělí. <script>unsafe</script>"})
      route = creation_path("message", message.id)
      {:ok, view, _} = live(conn, route)
      {view, message, route}
    end

    defp generate(view, message) do
      Req.Test.expect(__MODULE__, &ai_response(&1, message))
      view |> form("#booking-form") |> render_submit(%{"mail_action" => "suggest"})
      render_async(view)
    end

    test "one action fills the form, highlights AI values and creates the guest before saving", %{
      conn: conn
    } do
      {view, message, route} = ai_form(conn)
      assert has_element?(view, "#booking-source-#{message.id} input[checked]")
      refute has_element?(view, "details[id^=mail-booking-sources-][open]")
      refute has_element?(view, "#guest-suggestions")
      generate(view, message)
      refute has_element?(view, "#booking-ai-adopt")
      refute has_element?(view, "input[name='ai_fields[]']")
      assert has_element?(view, "input[name='booking[adults]'][value='2']")
      assert has_element?(view, "[data-ai-filled=adults] label", "AI")
      assert has_element?(view, "input[name='booking[check_in_date]'][value='2027-01-11']")
      assert has_element?(view, "[data-ai-filled=notes] textarea", "<script>unsafe</script>")
      assert has_element?(view, "#booking-ai-sources", "<script>unsafe</script>")
      refute has_element?(view, "#booking-form script")
      assert has_element?(view, "#booking-ai-guest", "Nový host")
      assert has_element?(view, "#booking-ai-guest", "school@example.org")
      guest = Repo.one!(Guest)
      assert Repo.aggregate(Booking, :count) == 0
      assert Repo.aggregate(Assignment, :count) == 0

      view |> form("#booking-form", booking: %{adults: "3"}) |> render_change()
      refute has_element?(view, "[data-ai-filled=adults]")
      assert has_element?(view, "[data-ai-filled=check_in_date]")
      view |> form("#booking-form") |> render_submit()
      booking = Repo.one!(Booking)
      assert booking.adults == 3
      assert booking.notes == "<script>unsafe</script>"
      assert booking.guest_id == guest.id
      assert_redirect(view, "/admin/bookings/#{booking.id}?communication=true")
      assert Repo.get_by!(Assignment, message_id: message.id).booking_id == booking.id
      assert {:error, {:live_redirect, _}} = live(conn, route)
      assert Repo.aggregate(Guest, :count) == 1
    end

    test "matches an existing contact automatically and never overwrites that guest", %{
      conn: conn
    } do
      guest =
        Repo.insert!(%Guest{name: "Known school", email: "PRIMARY@school.org", phone: "123"})

      Correspondence.Contacts.link("school@example.org", guest.id)
      {view, message, _} = ai_form(conn)
      generate(view, message)
      assert has_element?(view, "input[name='booking[guest_id]'][value='#{guest.id}']")
      assert has_element?(view, "#booking-ai-guest", "PRIMARY@school.org")
      refute has_element?(view, "#booking-ai-guest", "Nový host")
      assert Repo.get!(Guest, guest.id) == guest
      assert Repo.aggregate(Guest, :count) == 1
      generate(view, message)
      assert Repo.aggregate(Guest, :count) == 1
    end

    test "manual edits or source changes during generation preserve the form and create no guest",
         %{conn: conn} do
      for change <- [:edit, :deselect, :delete] do
        {view, message, _} = ai_form(conn)
        owner = self()

        Req.Test.expect(__MODULE__, fn conn ->
          send(owner, {:booking_ai_started, self()})

          receive do
            :release_ai -> ai_response(conn, message)
          after
            5000 -> raise "test did not release AI"
          end
        end)

        view |> form("#booking-form") |> render_submit(%{"mail_action" => "suggest"})
        assert_receive {:booking_ai_started, task}
        assert has_element?(view, "#booking-ai-generate[disabled]")

        case change do
          :edit ->
            view |> form("#booking-form", booking: %{notes: "Ruční úprava"}) |> render_change()

          :deselect ->
            view
            |> element("#booking-source-#{message.id} input[type=checkbox]")
            |> render_change(%{"mail_message_ids" => []})

          :delete ->
            Repo.delete!(message)
        end

        send(task, :release_ai)
        render_async(view)
        assert has_element?(view, "[role=alert]", "se změnily")
        refute has_element?(view, "[data-ai-filled=adults]")
        assert Repo.aggregate(Guest, :count) == 0
      end
    end

    test "uncertain values stay for manual completion", %{conn: conn} do
      {view, message, _} = ai_form(conn)

      Req.Test.expect(__MODULE__, fn conn ->
        Req.Test.json(conn, %{
          "status" => "completed",
          "output" => [
            %{
              "type" => "message",
              "content" => [
                %{
                  "type" => "output_text",
                  "text" =>
                    Jason.encode!(%{
                      fields: [
                        %{
                          field: "check_in_date",
                          value: "2027-01-11",
                          source_id: message.id,
                          quote: "11.01. 2027",
                          uncertain: true
                        }
                      ],
                      warnings: ["Termín je nutné upřesnit."]
                    })
                }
              ]
            }
          ]
        })
      end)

      view |> form("#booking-form") |> render_submit(%{"mail_action" => "suggest"})
      render_async(view)
      refute has_element?(view, "input[name='booking[check_in_date]'][value='2027-01-11']")
      assert has_element?(view, "#booking-dates", "Doplňte podle e-mailu")
      refute has_element?(view, "#booking-ai-adopt")
    end

    test "provider timeout leaves the manual form usable and creates no guest", %{conn: conn} do
      {view, _message, _} = ai_form(conn)
      Req.Test.expect(__MODULE__, &Req.Test.transport_error(&1, :timeout))

      view
      |> form("#booking-form", booking: %{notes: "Zachovat"})
      |> render_submit(%{"mail_action" => "suggest"})

      render_async(view)
      assert has_element?(view, "[role=alert]", "AI se nepodařilo načíst")
      assert has_element?(view, "textarea[name='booking[notes]']", "Zachovat")
      refute has_element?(view, "#booking-ai-generate[disabled]")
      assert Repo.aggregate(Guest, :count) == 0
    end

    test "cancelling after AI keeps its guest but creates no booking", %{conn: conn} do
      {view, message, _} = ai_form(conn)
      generate(view, message)
      view |> element("a", "Zpět do pošty") |> render_click()
      assert Repo.aggregate(Guest, :count) == 1
      assert Repo.aggregate(Booking, :count) == 0
      assert Repo.aggregate(Assignment, :count) == 0
    end
  end
end
