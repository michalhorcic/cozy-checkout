defmodule CozyCheckoutWeb.MailAttachmentTest do
  use CozyCheckoutWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  alias CozyCheckout.Correspondence.{Attachments, Drafts}
  alias CozyCheckoutWeb.AdminAuth

  setup %{conn: conn} do
    keys = [:mailbox_sync, :attachment_imap_adapter, :attachment_test_server, :admin_pin_hash]
    previous = Map.new(keys, &{&1, Application.fetch_env(:cozy_checkout, &1)})
    owner = self()

    {:ok, server} =
      Agent.start_link(fn ->
        %{
          owner: owner,
          messages: %{},
          offline: false,
          uidplus: true,
          uncertain: false,
          hide_search: false,
          validity: 11
        }
      end)

    Application.put_env(:cozy_checkout, :attachment_test_server, server)

    Application.put_env(
      :cozy_checkout,
      :attachment_imap_adapter,
      CozyCheckout.AttachmentIMAPTestAdapter
    )

    Application.put_env(:cozy_checkout, :admin_pin_hash, AdminAuth.hash_pin("482731"))

    Application.put_env(:cozy_checkout, :mailbox_sync,
      enabled: false,
      host: "imap.example.org",
      port: 993,
      username: "house@example.org",
      password: "test-only",
      account: "primary",
      inbox: "INBOX",
      sent: "Sent",
      attachments_enabled: true,
      attachments_storage: "imap",
      attachments_folder: "CozyAttachments"
    )

    on_exit(fn ->
      Enum.each(previous, fn {key, value} ->
        case value do
          {:ok, value} -> Application.put_env(:cozy_checkout, key, value)
          :error -> Application.delete_env(:cozy_checkout, key)
        end
      end)
    end)

    conn =
      Plug.Test.init_test_session(conn, %{AdminAuth.session_key() => System.system_time(:second)})

    %{conn: conn, server: server}
  end

  test "download requires PIN, validates booking scope and always returns an inert attachment", %{
    conn: conn,
    server: server
  } do
    {:ok, draft} = Drafts.open("new", :all)
    bytes = "<svg onload='alert(1)'>PRIVATE</svg>"
    {:ok, draft} = Attachments.upload(draft, :all, "../\r\nexample.svg", bytes)
    [file] = Attachments.list_draft(draft.id)
    response = get(conn, ~p"/admin/correspondence/attachments/#{file.id}")
    assert response.status == 200
    assert response.resp_body == bytes
    assert get_resp_header(response, "cache-control") == ["no-store"]
    assert get_resp_header(response, "x-content-type-options") == ["nosniff"]
    assert get_resp_header(response, "content-type") == ["application/octet-stream"]
    assert [disposition] = get_resp_header(response, "content-disposition")
    assert String.starts_with?(disposition, "attachment;")
    refute disposition =~ "\r"
    refute disposition =~ "../"

    assert get(
             conn,
             ~p"/admin/correspondence/attachments/#{file.id}?#{[booking_id: Ecto.UUID.generate()]}"
           ).status == 404

    anonymous = get(build_conn(), ~p"/admin/correspondence/attachments/#{file.id}")
    assert redirected_to(anonymous) == "/admin/login"
    Agent.update(server, &%{&1 | offline: true})
    unavailable = get(conn, ~p"/admin/correspondence/attachments/#{file.id}")
    assert unavailable.status == 404
    assert unavailable.resp_body =~ "Příloha již není"
  end

  test "upload explains missing UIDPLUS instead of suggesting a size error", %{
    conn: conn,
    server: server
  } do
    Agent.update(server, &%{&1 | uidplus: false})
    {:ok, view, _} = live(conn, "/admin/correspondence?show_done=true&scope=all")
    view |> element("button[phx-click=compose]") |> render_click()

    upload =
      file_input(view, "#mail-conversations-compose-form", :mail_attachments, [
        %{
          name: "small.txt",
          content: "small file",
          type: "text/plain"
        }
      ])

    render_upload(upload, "small.txt")
    assert has_element?(view, "[role=alert]", "UIDPLUS")
    refute has_element?(view, "[role=alert]", "15 MB")
    {:ok, draft} = Drafts.open("new", :all)
    assert Attachments.list_draft(draft.id) == []
  end

  test "editor confirms IMAP upload, restores it after reopening and removes metadata", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/admin/correspondence?show_done=true&scope=all")
    view |> element("button[phx-click=compose]") |> render_click()

    upload =
      file_input(view, "#mail-conversations-compose-form", :mail_attachments, [
        %{
          name: "Žádost.txt",
          content: "PRIVATE UPLOAD",
          type: "text/plain"
        }
      ])

    render_upload(upload, "Žádost.txt")
    assert has_element?(view, "section[aria-label='Nový e-mail']", "Přílohy uloženy ke konceptu.")
    assert has_element?(view, "a", "Stáhnout")
    view |> element("button[phx-click=close-reply]") |> render_click()
    view |> element("button[phx-click=compose]") |> render_click()
    assert has_element?(view, "section[aria-label='Nový e-mail']", "Žádost.txt")
    view |> element("button[phx-click=remove-attachment]") |> render_click()
    refute has_element?(view, "button[phx-click=remove-attachment]")
  end
end
