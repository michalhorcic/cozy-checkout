defmodule CozyCheckoutWeb.ProductImagesTest do
  use CozyCheckoutWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  use Oban.Testing, repo: CozyCheckout.Repo
  alias CozyCheckout.{Catalog, ProductImages}
  alias CozyCheckoutWeb.AdminAuth

  setup %{conn: conn} do
    old_pin = Application.get_env(:cozy_checkout, :admin_pin_hash)
    old_cfg = Application.get_env(:cozy_checkout, :product_images)
    Application.put_env(:cozy_checkout, :admin_pin_hash, AdminAuth.hash_pin("482731"))
    Application.put_env(:cozy_checkout, :product_images, enabled: true, api_key: "test-key")

    on_exit(fn ->
      Application.put_env(:cozy_checkout, :admin_pin_hash, old_pin)
      Application.put_env(:cozy_checkout, :product_images, old_cfg)
    end)

    {:ok, product} = Catalog.create_product(%{name: "Česká limonáda"})

    # This unsent conn carries an injected test session, not a signed response cookie.
    # Reuse it directly for independent requests; recycle/1 would discard that session.
    admin =
      Plug.Test.init_test_session(conn, %{AdminAuth.session_key() => System.system_time(:second)})

    %{
      conn: conn,
      admin: admin,
      product: product,
      bytes: File.read!("test/fixtures/product_images/sample.png")
    }
  end

  test "admin endpoints and LiveView mutations require PIN session", ctx do
    assert redirected_to(get(ctx.conn, "/admin/products/#{ctx.product.id}/card/svg")) =~
             "/admin/login"

    assert redirected_to(get(recycle(ctx.conn), "/admin/product-cards?ids=#{ctx.product.id}")) =~
             "/admin/login"

    assert {:error, {:redirect, %{to: to}}} =
             live(recycle(ctx.conn), "/admin/products/#{ctx.product.id}/image")

    assert to =~ "/admin/login"
    assert ProductImages.status(ctx.product.id) == nil
    assert ProductImages.image(ctx.product.id) == nil
  end

  test "public media exposes only bytes and current visible version with ETag revalidation",
       ctx do
    {:ok, image} = ProductImages.upload(ctx.product.id, ctx.bytes)
    path = "/product-images/#{ctx.product.id}/#{image.version}/thumbnail"
    conn = get(ctx.conn, path)
    assert conn.status == 200
    assert hd(get_resp_header(conn, "content-type")) =~ "image/jpeg"
    refute conn.resp_body =~ "name_snapshot"
    [etag] = get_resp_header(conn, "etag")
    cached = recycle(ctx.conn) |> put_req_header("if-none-match", etag) |> get(path)
    assert cached.status == 304

    assert get(recycle(ctx.conn), "/product-images/#{ctx.product.id}/#{image.version}/metadata").status ==
             404

    assert get(
             recycle(ctx.conn),
             "/product-images/#{ctx.product.id}/#{Ecto.UUID.generate()}/thumbnail"
           ).status == 404

    {:ok, _} = Catalog.update_product(ctx.product, %{visible_in_pos: false})
    assert get(recycle(ctx.conn), path).status == 404
    assert get(ctx.admin, "/admin" <> path).status == 200
  end

  test "category visibility and soft delete prevent public media reads", ctx do
    {:ok, category} = Catalog.create_category(%{name: "Skryté", visible_in_pos: false})
    {:ok, product} = Catalog.update_product(ctx.product, %{category_id: category.id})
    {:ok, image} = ProductImages.upload(product.id, ctx.bytes)
    path = "/product-images/#{product.id}/#{image.version}/original"
    assert get(ctx.conn, path).status == 404
    {:ok, _} = Catalog.update_category(category, %{visible_in_pos: true})
    assert get(recycle(ctx.conn), path).status == 200
    {:ok, _} = Catalog.delete_category(category)
    assert get(recycle(ctx.conn), path).status == 404
    {:ok, _} = Catalog.delete_product(product)
    assert get(ctx.admin, "/admin" <> path).status == 404
  end

  test "admin upload form stores valid media; generating double click enqueues only one request",
       ctx do
    {:ok, view, _} = live(ctx.admin, "/admin/products/#{ctx.product.id}/image")
    assert has_element?(view, "#missing-image")
    view |> element("#generate-image") |> render_click()
    run = ProductImages.status(ctx.product.id)
    assert run.state == "queued"
    render_click(view, "generate")
    assert ProductImages.status(ctx.product.id).id == run.id
    assert_enqueued(worker: ProductImages.Worker, args: %{generation_id: run.id})

    upload =
      file_input(view, "#product-image-upload", :image, [
        %{name: "produkt.png", content: ctx.bytes, type: "image/png"}
      ])

    render_upload(upload, "produkt.png")
    view |> form("#product-image-upload") |> render_submit()
    assert ProductImages.image(ctx.product.id).source == "uploaded"
    assert ProductImages.status(ctx.product.id).state == "superseded"
    assert has_element?(view, "#product-image-preview")
  end

  test "disabled AI cannot be bypassed with forged generate event; printing uses placeholder and no jobs",
       ctx do
    Application.put_env(:cozy_checkout, :product_images, enabled: false)
    {:ok, view, _} = live(ctx.admin, "/admin/products/#{ctx.product.id}/image")
    assert has_element?(view, "#generation-disabled")
    render_click(view, "generate")
    assert ProductImages.status(ctx.product.id) == nil
    preview = get(ctx.admin, "/admin/products/#{ctx.product.id}/card/preview")
    assert html_response(preview, 200) =~ "zástupný motiv"
    refute Catalog.get_product!(ctx.product.id).card_export_fingerprint
    svg = get(ctx.admin, "/admin/products/#{ctx.product.id}/card/svg")
    assert response(svg, 200) =~ "width=\"100mm\""
    assert Catalog.get_product!(ctx.product.id).card_export_fingerprint != nil
    assert ProductImages.status(ctx.product.id) == nil
    refute_enqueued(worker: ProductImages.Worker)
  end

  test "exports use current name, escape active text and register snapshot for reprint", ctx do
    {:ok, image} = ProductImages.upload(ctx.product.id, ctx.bytes)
    old = get(ctx.admin, "/admin/products/#{ctx.product.id}/card/svg")
    assert response(old, 200) =~ "data:image/jpeg;base64,"
    {:ok, p} = Catalog.update_product(ctx.product, %{name: "<script>alert(1)</script> & Čaj"})
    {:ok, view, _} = live(ctx.admin, "/admin/products/#{p.id}/image")
    assert has_element?(view, "#reprint-needed")
    conn = get(ctx.admin, "/admin/products/#{p.id}/card/svg")
    assert response(conn, 200) =~ "&lt;script&gt;"
    refute response(conn, 200) =~ "<script>"
    assert ProductImages.image(p.id).version == image.version
    assert ProductImages.status(p.id) == nil
  end

  test "bulk selection is explicit and resets on page changes, missing-only confirmation excludes ready images",
       ctx do
    {:ok, ready} = Catalog.create_product(%{name: "Hotový"})
    {:ok, _} = ProductImages.upload(ready.id, ctx.bytes)

    {:ok, view, _} =
      live(
        ctx.admin,
        "/admin/products?filters[1][field]=active&filters[1][op]=%3D%3D&filters[1][value]=true"
      )

    render_click(view, "select-image-product", %{"id" => ctx.product.id})
    render_click(view, "select-image-product", %{"id" => ready.id})
    view |> element("#prepare-missing-images") |> render_click()
    assert has_element?(view, "#missing-image-confirmation", "požadavku: 1")
    assert has_element?(view, "a[href*='per_page=6']", "PDF · 6 na A4 na šířku")

    preview =
      get(ctx.admin, "/admin/product-cards?ids=#{ctx.product.id}&per_page=6&format=preview")

    assert response(preview, 200) =~ "@page{size:A4 landscape;margin:0}"
    assert response(preview, 200) =~ "width:70mm;height:98mm"
    render_click(view, "confirm-missing-images")
    assert ProductImages.status(ctx.product.id).state == "queued"
    assert ProductImages.status(ready.id) == nil
    render_click(view, "select-image-product", %{"id" => Ecto.UUID.generate()})
    assert render(view) =~ "Vybráno: 2"
    send(view.pid, :image_progress)
    assert has_element?(view, "#product-image-bulk", "Vybráno: 2")
    # Navigation always clears selection rather than silently exporting another page.
    view
    |> element("#products-filter")
    |> render_submit(%{
      "without_image" => "true",
      "filters" => %{"1" => %{"field" => "active", "op" => "==", "value" => "true"}}
    })

    assert has_element?(view, "#product-image-bulk", "Vybráno: 0")
  end

  test "public POS categories and both portion shortcuts share the image and preserve ordering amounts and prices",
       ctx do
    import CozyCheckout.SalesFixtures
    {:ok, category} = Catalog.create_category(%{name: "Nápoje"})
    name = "Nealkoholické pivo světlé se zřetelným dlouhým názvem"

    {:ok, p} =
      Catalog.update_product(ctx.product, %{
        name: name,
        category_id: category.id,
        unit: "ml",
        default_unit_amounts: "[300,500]"
      })

    {:ok, _} =
      Catalog.create_pricelist(%{
        product_id: p.id,
        vat_rate: "0",
        valid_from: Date.utc_today(),
        price_tiers: [
          %{"unit_amount" => 300, "price" => 45},
          %{"unit_amount" => 500, "price" => 70}
        ]
      })

    {:ok, small} =
      Catalog.create_pos_shortcut(%{product_id: p.id, unit_amount: "300", position: 0})

    {:ok, large} =
      Catalog.create_pos_shortcut(%{product_id: p.id, unit_amount: "500", position: 1})

    {:ok, image} = ProductImages.upload(p.id, ctx.bytes)
    order = order_fixture()
    {:ok, view, _} = live(ctx.conn, "/pos/orders/#{order.id}")
    path = "/product-images/#{p.id}/#{image.version}/thumbnail"

    for shortcut <- [small, large] do
      assert has_element?(view, "#shortcut-image-#{shortcut.id} img[src='#{path}']")
    end

    assert has_element?(view, ".pos-product-name", name)
    refute has_element?(view, ".pos-product-name.truncate")

    view
    |> element("button[phx-click='add_pos_shortcut'][phx-value-shortcut-id='#{large.id}']")
    |> render_click()

    [item] = CozyCheckout.Sales.get_order!(order.id).order_items
    assert Decimal.equal?(item.unit_amount, Decimal.new("500"))
    assert Decimal.equal?(item.unit_price, Decimal.new("70"))
    render_click(view, "select_category", %{"category-id" => category.id})
    assert has_element?(view, "#product-image-#{p.id} img[src='#{path}']")
    assert has_element?(view, ".pos-product-name", name)
    assert has_element?(view, "#product-image-#{p.id} [data-image-fallback]")
  end
end
