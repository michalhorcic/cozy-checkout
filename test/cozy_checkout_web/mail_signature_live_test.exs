defmodule CozyCheckoutWeb.MailSignatureLiveTest do
  use CozyCheckoutWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  alias CozyCheckout.Correspondence.Settings
  alias CozyCheckoutWeb.AdminAuth

  setup %{conn: conn} do
    previous = Application.get_env(:cozy_checkout, :admin_pin_hash)
    Application.put_env(:cozy_checkout, :admin_pin_hash, AdminAuth.hash_pin("482731"))

    on_exit(fn ->
      if previous,
        do: Application.put_env(:cozy_checkout, :admin_pin_hash, previous),
        else: Application.delete_env(:cozy_checkout, :admin_pin_hash)
    end)

    %{
      conn:
        Plug.Test.init_test_session(conn, %{
          AdminAuth.session_key() => System.system_time(:second)
        })
    }
  end

  test "signature route requires admin PIN", %{conn: conn} do
    anonymous = Plug.Conn.clear_session(conn)
    assert {:error, {:redirect, %{to: to}}} = live(anonymous, "/admin/correspondence/signature")
    assert to =~ "/admin/login"
  end

  test "only explicit save persists, preview is sanitized and stale windows preserve local content",
       %{conn: conn} do
    {:ok, first, _} = live(conn, "/admin/correspondence/signature")
    {:ok, stale, _} = live(conn, "/admin/correspondence/signature")

    first
    |> form("#shared-signature-form",
      settings: %{signature_html: "<p><b>House</b><img src=x></p>"}
    )
    |> render_change()

    assert Settings.get!().signature_html == ""
    refute has_element?(first, "details img")

    first
    |> form("#shared-signature-form", settings: %{signature_html: "<p><b>House</b></p>"})
    |> render_submit()

    assert Settings.get!().signature_html == "<p><strong>House</strong></p>"

    stale
    |> form("#shared-signature-form", settings: %{signature_html: "<p><em>Local</em></p>"})
    |> render_submit()

    assert has_element?(stale, "[role=alert]", "Podpis se změnil")
    assert has_element?(stale, "textarea[name='settings[signature_html]']", "Local")
    assert has_element?(stale, "button[disabled]", "Uložit podpis")
    assert Settings.get!().signature_text == "House"
  end

  test "recovering after a concurrent save cannot overwrite the shared signature", %{conn: conn} do
    version = Settings.get!().lock_version
    {:ok, _} = Settings.save(Settings.get!(), %{signature_html: "<p>New</p>"})
    {:ok, view, _} = live(conn, "/admin/correspondence/signature")

    render_hook(view, "recover", %{
      "settings" => %{"signature_html" => "<p>Local</p>", "lock_version" => to_string(version)}
    })

    assert has_element?(view, "[role=alert]", "Podpis se změnil")
    assert Settings.get!().signature_text == "New"
  end
end
