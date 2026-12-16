defmodule CozyCheckoutWeb.ConversationLiveTest do
  use CozyCheckoutWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  alias CozyCheckout.{Correspondence, Repo}
  alias CozyCheckout.Correspondence.Message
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

  test "completed threads are hidden by default and the toggle preserves the work filter", %{
    conn: conn
  } do
    root = message(0)
    id = root.conversation_id
    assert {:ok, _} = Correspondence.Workflow.change(id, :all, %{work_state: "done"})
    {:ok, view, _} = live(conn, "/admin/correspondence?scope=all")
    refute has_element?(view, "#thread-#{id}")
    assert has_element?(view, "#mail-show-done[aria-pressed=false]")
    view |> element("#mail-show-done") |> render_click()
    assert has_element?(view, "#thread-#{id}")
    assert has_element?(view, "#mail-show-done[aria-pressed=true]")

    view |> form("#mail-conversations-work-filter", %{work: "waiting_guest"}) |> render_change()
    refute has_element?(view, "#thread-#{id}")
    view |> element("#mail-show-done") |> render_click()

    assert has_element?(
             view,
             "#mail-conversations-work-filter option[value=waiting_guest][selected]"
           )

    assert has_element?(view, "#mail-show-done[aria-pressed=false]")

    view |> form("#mail-conversations-work-filter", %{work: "done"}) |> render_change()
    assert has_element?(view, "#thread-#{id}")
    assert has_element?(view, "#mail-show-done[aria-pressed=true]")

    view |> form("#work-state-#{id}", %{state: "needs_reply"}) |> render_change()
    refute has_element?(view, "#thread-#{id}")
    view |> form("#mail-conversations-work-filter", %{work: "all"}) |> render_change()
    view |> element("#mail-show-done") |> render_click()
    assert has_element?(view, "#thread-#{id}")
  end

  test "new incoming reply makes a completed thread reappear in the default list", %{conn: conn} do
    root = message(0)

    assert {:ok, _} =
             Correspondence.Workflow.change(root.conversation_id, :all, %{work_state: "done"})

    {:ok, view, _} = live(conn, "/admin/correspondence?scope=all")
    refute has_element?(view, "#thread-#{root.conversation_id}")

    assert {:ok, reply} =
             Correspondence.create_message(%{
               direction: "incoming",
               sent_at: DateTime.utc_now(),
               normalized_message_id: Ecto.UUID.generate() <> "@school",
               in_reply_to: [root.normalized_message_id],
               thread_headers_loaded: true,
               sender: root.sender,
               recipients: root.recipients,
               subject: "Re: " <> root.subject,
               text_body: "Nový dotaz"
             })

    assert reply.conversation_id == root.conversation_id
    send(view.pid, :refresh_mail)
    assert has_element?(view, "#thread-#{root.conversation_id}", "Čeká na naši odpověď")
    assert has_element?(view, "#mail-show-done[aria-pressed=false]")
  end

  test "thread row, chronological pages and first unread do not read hidden messages", %{
    conn: conn
  } do
    root = message(0)
    replies = for n <- 1..25, do: message(n)
    unread = Enum.at(replies, 23)
    Correspondence.set_unread(unread.id, :all, true)
    {:ok, view, _} = live(conn, "/admin/correspondence?show_done=true&scope=all&unread=true")
    assert has_element?(view, "#thread-#{root.conversation_id}", "Zpráv: 26")
    assert has_element?(view, "#thread-#{root.conversation_id}", "Nepřečtených: 1")
    refute has_element?(view, "#thread-#{root.conversation_id} .mail-booking-link")
    refute has_element?(view, "pre")
    view |> element("#thread-#{root.conversation_id} [data-open-thread]") |> render_click()
    assert has_element?(view, "#message-#{root.id}")
    refute has_element?(view, "#message-#{unread.id}")
    assert Repo.get!(Message, unread.id).unread
    view |> element("button", "Přejít na první nepřečtenou") |> render_click()
    assert has_element?(view, "[data-focus-message=message-#{unread.id}]")
    assert has_element?(view, "#message-#{unread.id}")
    refute has_element?(view, "pre")
    assert Repo.get!(Message, unread.id).unread
    view |> element("#message-#{unread.id} header button[phx-click=toggle]") |> render_click()
    assert has_element?(view, "#body-#{unread.id}", "Quoted original")
    refute Repo.get!(Message, unread.id).unread
    refute has_element?(view, "#mail-conversations-open img")
    # Explicit thread read includes messages outside the currently open page.
    hidden = Enum.at(replies, 1)
    Correspondence.set_unread(root.id, :all, true)
    Correspondence.set_unread(hidden.id, :all, true)
    view |> element("button", "Označit zobrazení konverzace přečtené") |> render_click()
    refute Repo.get!(Message, root.id).unread
    refute Repo.get!(Message, hidden.id).unread
    view |> element("button", "Dřívější zprávy") |> render_click()
    assert has_element?(view, "#message-#{root.id}")
  end

  test "manual merge and split are explicit and preserve message read state", %{conn: conn} do
    root = message(0)
    other = message(2, "other@school", "Separate request")
    Correspondence.set_unread(other.id, :all, true)
    {:ok, view, _} = live(conn, "/admin/correspondence?show_done=true&scope=all")
    view |> element("#thread-#{root.conversation_id} [data-open-thread]") |> render_click()

    view
    |> form("#mail-conversations-merge-search", search: "Separate request")
    |> render_change()

    view |> element("button", "Sloučit s: Separate request") |> render_click()
    assert Repo.get!(Message, root.id).conversation_id == other.conversation_id
    assert Repo.get!(Message, other.id).unread
    view |> element("#message-#{other.id} button", "Oddělit do nového vlákna") |> render_click()
    refute Repo.get!(Message, other.id).conversation_id == other.conversation_id
    assert Repo.get!(Message, other.id).unread
    assert has_element?(view, "#thread-#{Repo.get!(Message, other.id).conversation_id}")
  end

  test "mail without reply headers appears as one subject conversation", %{conn: conn} do
    messages =
      for subject <- ["Pobyt školy", "Re: Fwd: POBYT ŠKOLY"] do
        {:ok, message} =
          Correspondence.create_message(%{
            direction: "incoming",
            sent_at: ~U[2026-12-02 12:00:00.000000Z],
            sender: %{"address" => "school@example.com"},
            recipients: [%{"address" => "house@example.com"}],
            subject: subject,
            text_body: "School request"
          })

        message
      end

    [root, reply] = messages
    {:ok, view, _} = live(conn, "/admin/correspondence?show_done=true&scope=all")
    assert has_element?(view, "#thread-#{root.conversation_id}", "Zpráv: 2")
    view |> element("#thread-#{root.conversation_id} [data-open-thread]") |> render_click()
    assert has_element?(view, "#message-#{root.id}")
    assert has_element?(view, "#message-#{reply.id}")
  end

  test "PIN protects conversation view and no body mutation is available anonymously", %{
    conn: conn
  } do
    anonymous = conn |> Plug.Conn.delete_session(AdminAuth.session_key())

    assert {:error, {:redirect, %{to: to}}} =
             live(anonymous, "/admin/correspondence?show_done=true&scope=all")

    assert to =~ "/admin/login"
  end

  test "incoming and sent proposals and direct assignment actions are visible inside threads in both mailbox scopes",
       %{conn: conn} do
    booking = assignment_booking("Navržený pobyt", "teacher@school-private.cz")
    root = assignment_mail(%{normalized_message_id: "assignment-root@school"})

    sent =
      assignment_mail(%{
        direction: "outgoing",
        sender: %{"address" => "house@example.com"},
        recipients: [%{"address" => "teacher@school-private.cz"}],
        in_reply_to: ["assignment-root@school"]
      })

    for path <- [
          "/admin/correspondence?show_done=true",
          "/admin/correspondence?show_done=true&scope=all"
        ] do
      {:ok, view, _} = live(conn, path)
      view |> element("#thread-#{root.conversation_id} [data-open-thread]") |> render_click()

      for message <- [root, sent] do
        assert has_element?(
                 view,
                 "#message-#{message.id} .mail-message-actions button[phx-click=edit]",
                 "Přiřadit mail"
               )

        assert has_element?(
                 view,
                 "#message-#{message.id} #suggestions-#{message.id}",
                 "Navržený pobyt"
               )

        assert has_element?(
                 view,
                 "#suggestions-#{message.id} button[phx-value-booking='#{booking.id}']"
               )
      end
    end
  end

  test "thread assignment confirms a proposal and preserves messages already assigned elsewhere",
       %{conn: conn} do
    target = assignment_booking("Cílový pobyt", "teacher@school-private.cz")
    other = assignment_booking("Jiný pobyt", "other@different-school.cz")
    root = assignment_mail()
    reply = assignment_mail()
    already_assigned = assignment_mail()
    Correspondence.assign_message(already_assigned.id, other.id)
    {:ok, view, _} = live(conn, "/admin/correspondence?show_done=true")

    view
    |> element("#thread-#{root.conversation_id} button[phx-click=thread-assignment]")
    |> render_click()

    assert has_element?(view, "#mail-conversations-assignment", "Přiřadit nepřiřazené zprávy (2)")

    view
    |> element("#mail-conversations-assignment button[phx-value-booking='#{target.id}']")
    |> render_click()

    for message <- [root, reply] do
      assert Repo.get_by!(CozyCheckout.Correspondence.Assignment, message_id: message.id).booking_id ==
               target.id
    end

    assert Repo.get_by!(CozyCheckout.Correspondence.Assignment, message_id: already_assigned.id).booking_id ==
             other.id

    refute has_element?(view, "#mail-conversations-open")
  end

  test "direct assignment searches by email and explicitly reopens dismissed suggestions", %{
    conn: conn
  } do
    target = assignment_booking("Pobyt podle emailu", "teacher@school-private.cz")
    root = assignment_mail()
    {:ok, view, _} = live(conn, "/admin/correspondence?show_done=true&scope=all")
    view |> element("#thread-#{root.conversation_id} [data-open-thread]") |> render_click()

    view
    |> element("#suggestions-#{root.id} button[phx-click=dismiss-suggestions]")
    |> render_click()

    refute has_element?(view, "#suggestions-#{root.id}")

    view
    |> element("#message-#{root.id} .mail-message-actions button[phx-click=edit]")
    |> render_click()

    assert has_element?(view, "#suggestions-#{root.id}", "Pobyt podle emailu")
    view |> form("#booking-message-search", query: "teacher@school-private.cz") |> render_change()
    assert has_element?(view, "button[phx-click=assign][phx-value-booking='#{target.id}']")

    view
    |> element("#suggestions-#{root.id} button[phx-click=confirm-suggestion]")
    |> render_click()

    assert Repo.get_by!(CozyCheckout.Correspondence.Assignment, message_id: root.id).booking_id ==
             target.id
  end

  defp assignment_booking(name, email) do
    guest =
      Repo.insert!(
        CozyCheckout.Guests.Guest.changeset(%CozyCheckout.Guests.Guest{}, %{
          name: name,
          email: email
        })
      )

    Repo.insert!(
      CozyCheckout.Bookings.Booking.changeset(%CozyCheckout.Bookings.Booking{}, %{
        guest_id: guest.id,
        check_in_date: ~D[2026-12-20],
        check_out_date: ~D[2026-12-22],
        status: "upcoming"
      })
    )
  end

  defp assignment_mail(attrs \\ %{}) do
    {:ok, message} =
      Correspondence.create_message(
        Map.merge(
          %{
            direction: "incoming",
            sent_at: ~U[2026-12-01 12:00:00Z],
            sender: %{"address" => "teacher@school-private.cz"},
            recipients: [%{"address" => "house@example.com"}],
            subject: "Assignment UI",
            text_body: "Please confirm",
            thread_headers_loaded: true
          },
          attrs
        )
      )

    message
  end

  defp message(n, id \\ nil, subject \\ "School conversation") do
    {:ok, message} =
      Correspondence.create_message(%{
        direction: if(rem(n, 2) == 0, do: "incoming", else: "outgoing"),
        sent_at: DateTime.add(~U[2026-12-02 12:00:00.000000Z], n * 60),
        sender: %{
          "address" => if(rem(n, 2) == 0, do: "school@example.com", else: "house@example.com")
        },
        recipients: [%{"address" => "school@example.com"}],
        subject: subject,
        text_body: "Message #{n}\n> Quoted original\n<img src=\"https://example.com/tracker\">",
        normalized_message_id: id || "message#{n}@school",
        in_reply_to: if(n == 0 or id, do: [], else: ["message0@school"]),
        thread_headers_loaded: true
      })

    message
  end
end
