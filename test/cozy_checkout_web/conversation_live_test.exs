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

  test "thread row, chronological pages and first unread do not read hidden messages", %{
    conn: conn
  } do
    root = message(0)
    replies = for n <- 1..25, do: message(n)
    unread = Enum.at(replies, 23)
    Correspondence.set_unread(unread.id, :all, true)
    {:ok, view, _} = live(conn, "/admin/correspondence?scope=all&unread=true")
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
    view |> element("#message-#{unread.id} button", "Číst zprávu") |> render_click()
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
    {:ok, view, _} = live(conn, "/admin/correspondence?scope=all")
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
    {:ok, view, _} = live(conn, "/admin/correspondence?scope=all")
    assert has_element?(view, "#thread-#{root.conversation_id}", "Zpráv: 2")
    view |> element("#thread-#{root.conversation_id} [data-open-thread]") |> render_click()
    assert has_element?(view, "#message-#{root.id}")
    assert has_element?(view, "#message-#{reply.id}")
  end

  test "PIN protects conversation view and no body mutation is available anonymously", %{
    conn: conn
  } do
    anonymous = conn |> Plug.Conn.delete_session(AdminAuth.session_key())
    assert {:error, {:redirect, %{to: to}}} = live(anonymous, "/admin/correspondence?scope=all")
    assert to =~ "/admin/login"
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
