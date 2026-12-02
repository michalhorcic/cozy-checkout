defmodule CozyCheckout.ProductImagesTest do
  use CozyCheckout.DataCase, async: false
  use Oban.Testing, repo: CozyCheckout.Repo
  import Ecto.Query
  alias CozyCheckout.{Catalog, ProductImages, Repo}
  alias CozyCheckout.ProductImages.{Client, Generation, Image, Worker}

  setup do
    old = Application.get_env(:cozy_checkout, :product_images)

    Application.put_env(:cozy_checkout, :product_images,
      enabled: true,
      api_key: "test-key",
      model: "gpt-image-1.5",
      quality: "medium",
      req_options: [plug: {Req.Test, Client}]
    )

    on_exit(fn -> Application.put_env(:cozy_checkout, :product_images, old) end)

    {:ok, product} =
      Catalog.create_product(%{
        name: "Nealkoholické pivo",
        image_description: "Hnědá láhev bez etikety"
      })

    %{product: product, bytes: File.read!("test/fixtures/product_images/sample.png")}
  end

  test "explicit job persists canonical media; subsequent reads, exports and edits never call AI",
       %{product: p, bytes: bytes} do
    Req.Test.expect(Client, fn conn ->
      assert conn.method == "POST"
      assert conn.request_path == "/v1/images/generations"
      data = conn.body_params
      assert data["model"] == "gpt-image-1.5"
      assert data["n"] == 1
      assert data["prompt"] =~ p.name
      refute data["prompt"] =~ "vat_rate"
      Req.Test.json(conn, %{data: [%{b64_json: Base.encode64(bytes)}]})
    end)

    {:ok, run} = ProductImages.enqueue(p.id)
    assert_enqueued(worker: Worker, args: %{generation_id: run.id})
    assert :ok = perform_job(Worker, %{generation_id: run.id})
    assert ProductImages.status(p.id).state == "ready"
    image = ProductImages.image(p.id)
    assert image.source == "generated"
    assert image.mime == "image/jpeg"
    assert image.width == 64
    assert image.original == nil
    assert image.thumbnail == nil

    assert %{bytes: <<255, 216, _::binary>>} =
             ProductImages.public_media(p.id, image.version, "original")

    assert %{bytes: thumb} = ProductImages.public_media(p.id, image.version, "thumbnail")
    assert byte_size(thumb) < 256_000
    {:ok, snapshots} = ProductImages.export_snapshots([p.id])
    assert hd(snapshots).bytes != nil
    assert ProductImages.Cards.svg(hd(snapshots)) =~ "data:image/jpeg;base64,"

    {:ok, renamed} =
      Catalog.update_product(p, %{name: "Jiný přesný název", image_description: "Nový motiv"})

    assert ProductImages.image(p.id).version == image.version
    assert ProductImages.stale?(renamed, ProductImages.image(p.id))
    assert {:error, :already_present} = ProductImages.enqueue(p.id)
    assert {:ok, :skip} = ProductImages.reserve(run.id)
  end

  test "missing-only batch skips present and running; double click creates one job and DB enforces it",
       %{product: p, bytes: bytes} do
    {:ok, other} = Catalog.create_product(%{name: "Sušenka"})
    {:ok, _image} = ProductImages.upload(other.id, bytes)
    {:ok, run} = ProductImages.enqueue(p.id)
    assert {:error, :already_running} = ProductImages.enqueue(p.id)
    assert ProductImages.missing_candidates([p.id, other.id]) == []

    assert [{_, {:error, :already_running}}, {_, {:error, :already_present}}] =
             ProductImages.enqueue_missing([p.id, other.id])

    assert Repo.aggregate(from(g in Generation, where: g.product_id == ^p.id), :count) == 1

    changeset =
      %Generation{}
      |> Ecto.Changeset.change(%{
        product_id: p.id,
        name_snapshot: p.name,
        model: "test",
        quality: "medium",
        style_version: "jd-1"
      })
      |> Ecto.Changeset.unique_constraint(:product_id, name: :product_image_one_active_generation)

    assert {:error, duplicate} = Repo.insert(changeset)
    assert errors_on(duplicate).product_id != []
    assert {:ok, reserved} = ProductImages.reserve(run.id)
    assert reserved.attempt_id != nil
    assert {:ok, :skip} = ProductImages.reserve(run.id)
    assert ProductImages.status(p.id).state == "generating"
  end

  test "concurrent explicit enqueues serialize on the product row" do
    # Separate committed connections exercise real row-lock contention (a shared
    # sandbox connection would interleave inside a single transaction instead).
    p =
      Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
        {:ok, p} = Catalog.create_product(%{name: "Souběžný produkt"})
        p
      end)

    on_exit(fn ->
      Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
        ids = Repo.all(from g in Generation, where: g.product_id == ^p.id, select: g.id)

        for id <- ids do
          Repo.delete_all(
            from j in Oban.Job, where: fragment("?->>'generation_id' = ?", j.args, ^id)
          )
        end

        Repo.delete_all(from p2 in Catalog.Product, where: p2.id == ^p.id)
      end)
    end)

    results =
      for _ <- 1..2 do
        Task.async(fn ->
          Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn -> ProductImages.enqueue(p.id) end)
        end)
      end
      |> Task.await_many()

    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    assert Enum.count(results, &match?({:error, :already_running}, &1)) == 1
  end

  test "timeout is not automatically repeated and keeps original illustration", %{
    product: p,
    bytes: bytes
  } do
    {:ok, old_image} = ProductImages.upload(p.id, bytes)
    Req.Test.expect(Client, fn conn -> Req.Test.transport_error(conn, :timeout) end)
    {:ok, run} = ProductImages.enqueue(p.id, missing_only: false)
    assert :ok = perform_job(Worker, %{generation_id: run.id})
    assert ProductImages.status(p.id).state == "needs_attention"
    assert ProductImages.image(p.id).version == old_image.version
    assert :ok = perform_job(Worker, %{generation_id: run.id})
    assert {:ok, _new_run} = ProductImages.enqueue(p.id, missing_only: false)
  end

  test "definite rejection is failed; server error is uncertain; neither is retried", %{
    product: p
  } do
    for {status, state} <- [{400, "failed"}, {429, "failed"}, {500, "needs_attention"}] do
      Req.Test.expect(Client, fn conn -> Plug.Conn.send_resp(conn, status, "rejected") end)
      {:ok, run} = ProductImages.enqueue(p.id)
      assert :ok = perform_job(Worker, %{generation_id: run.id})
      assert ProductImages.status(p.id).state == state
      assert :ok = perform_job(Worker, %{generation_id: run.id})
    end
  end

  test "invalid returned bytes retain old image and never resubmit", %{product: p, bytes: bytes} do
    {:ok, old_image} = ProductImages.upload(p.id, bytes)

    Req.Test.expect(Client, fn conn ->
      Req.Test.json(conn, %{data: [%{b64_json: Base.encode64("<svg>active</svg>")}]})
    end)

    {:ok, run} = ProductImages.enqueue(p.id, missing_only: false)
    assert :ok = perform_job(Worker, %{generation_id: run.id})
    assert ProductImages.status(p.id).state == "needs_attention"
    assert ProductImages.image(p.id).version == old_image.version
    assert :ok = perform_job(Worker, %{generation_id: run.id})
  end

  test "upload and edits invalidate a running result; old bytes remain until replacement succeeds",
       %{product: p, bytes: bytes} do
    {:ok, run} = ProductImages.enqueue(p.id)
    {:ok, reserved} = ProductImages.reserve(run.id)
    {:ok, uploaded} = ProductImages.upload(p.id, bytes)
    assert ProductImages.status(p.id).state == "superseded"
    assert {:ok, :superseded} = ProductImages.complete(reserved, bytes)
    assert ProductImages.image(p.id).version == uploaded.version
    assert ProductImages.image(p.id).model == nil
    {:ok, new_run} = ProductImages.enqueue(p.id, missing_only: false)
    {:ok, reserved} = ProductImages.reserve(new_run.id)
    {:ok, _} = Catalog.update_product(p, %{image_description: "Změněný motiv"})
    assert {:ok, :superseded} = ProductImages.complete(reserved, bytes)
    assert ProductImages.image(p.id).version == uploaded.version
  end

  test "hide, deactivate and soft delete supersede old requests without deleting media", %{
    product: p,
    bytes: bytes
  } do
    {:ok, uploaded} = ProductImages.upload(p.id, bytes)

    for attrs <- [%{visible_in_pos: false}, %{active: false}, %{name: "Přejmenováno"}] do
      {:ok, run} = ProductImages.enqueue(p.id, missing_only: false)
      {:ok, reserved} = ProductImages.reserve(run.id)
      {:ok, _} = Catalog.update_product(Catalog.get_product!(p.id), attrs)
      assert {:ok, :superseded} = ProductImages.complete(reserved, bytes)
    end

    {:ok, run} = ProductImages.enqueue(p.id, missing_only: false)
    {:ok, reserved} = ProductImages.reserve(run.id)
    {:ok, _} = Catalog.delete_product(p)
    assert {:ok, :superseded} = ProductImages.complete(reserved, bytes)
    assert ProductImages.image(p.id).version == uploaded.version
    assert ProductImages.public_media(p.id, uploaded.version, "thumbnail") == nil
  end

  test "crash recovery of a reserved request cannot create another POST", %{product: p} do
    {:ok, run} = ProductImages.enqueue(p.id)
    {:ok, _} = ProductImages.reserve(run.id)

    Repo.update_all(from(g in Generation, where: g.id == ^run.id),
      set: [updated_at: DateTime.add(DateTime.utc_now(), -700, :second)]
    )

    assert :ok = ProductImages.reconcile()
    assert ProductImages.status(p.id).state == "needs_attention"
    assert :ok = perform_job(Worker, %{generation_id: run.id})
  end

  test "storage error after paid response leaves previous image and requires attention", %{
    product: p,
    bytes: bytes
  } do
    {:ok, old} = ProductImages.upload(p.id, bytes)
    # Restrict only this product's new versions, so the real DB persistence fails.
    constraint = "product_image_test_storage_failure"

    Ecto.Adapters.SQL.query!(
      Repo,
      "ALTER TABLE product_images ADD CONSTRAINT #{constraint} CHECK (product_id != '#{p.id}' OR version = '#{old.version}')"
    )

    Req.Test.expect(Client, fn conn ->
      Req.Test.json(conn, %{data: [%{b64_json: Base.encode64(bytes)}]})
    end)

    {:ok, run} = ProductImages.enqueue(p.id, missing_only: false)
    assert :ok = perform_job(Worker, %{generation_id: run.id})
    assert ProductImages.status(p.id).state == "needs_attention"
    assert ProductImages.image(p.id).version == old.version
    assert :ok = perform_job(Worker, %{generation_id: run.id})
    Ecto.Adapters.SQL.query!(Repo, "ALTER TABLE product_images DROP CONSTRAINT #{constraint}")
  end

  test "missing-only rechecks media when taking the job and disabled AI leaves uploads/exports usable",
       %{product: p, bytes: bytes} do
    {:ok, run} = ProductImages.enqueue(p.id)
    {:ok, uploaded} = ProductImages.upload(p.id, bytes)
    assert {:ok, :skip} = ProductImages.reserve(run.id)
    Application.put_env(:cozy_checkout, :product_images, enabled: false)
    assert {:error, :disabled} = ProductImages.enqueue(p.id, missing_only: false)
    assert {:ok, _} = ProductImages.upload(p.id, bytes)
    assert {:ok, [_]} = ProductImages.export_snapshots([p.id])
    assert ProductImages.image(p.id).version != uploaded.version
  end

  test "metadata SELECT count stays constant for catalogs and shortcuts and payloads are absent",
       %{product: p, bytes: bytes} do
    {:ok, _} = ProductImages.upload(p.id, bytes)
    {:ok, _} = Catalog.create_pos_shortcut(%{product_id: p.id})

    small =
      metadata_selects(fn ->
        Catalog.list_pos_products()
        Catalog.list_pos_shortcuts()
      end)

    for n <- 1..8 do
      {:ok, product} = Catalog.create_product(%{name: "Produkt #{n}"})
      {:ok, _} = ProductImages.upload(product.id, bytes)
      {:ok, _} = Catalog.create_pos_shortcut(%{product_id: product.id})
    end

    large =
      metadata_selects(fn ->
        Catalog.list_pos_products()
        Catalog.list_pos_shortcuts()
      end)

    assert small == large
    assert small > 0

    for product <- Catalog.list_pos_products() do
      assert %Image{original: nil, thumbnail: nil} = product.image
    end

    shortcut = hd(Catalog.list_pos_shortcuts())
    product = Enum.find(Catalog.list_pos_products(), &(&1.id == shortcut.product.id))
    assert product.image.version == shortcut.product.image.version
    {:ok, {products, _}} = Catalog.list_products_with_flop(%{})
    assert Enum.all?(products, &is_nil(&1.image.original))
    {:ok, {[], _}} = Catalog.list_products_with_flop(%{"without_image" => "true"})
  end

  test "export selection and fingerprint use rendered snapshot even if product changes concurrently",
       %{product: p, bytes: bytes} do
    {:ok, _} = ProductImages.upload(p.id, bytes)
    {:ok, other} = Catalog.create_product(%{name: "Jiný"})
    assert {:ok, [s]} = ProductImages.export_snapshots([p.id, p.id])
    assert s.id == p.id
    {:ok, _} = Catalog.update_product(p, %{name: "Nový název"})
    ProductImages.record_export([s])
    fresh = Catalog.get_product!(p.id)
    assert ProductImages.reprint?(fresh, fresh.image)
    {:ok, current} = ProductImages.export_snapshots([p.id])
    ProductImages.record_export(current)
    fresh = Catalog.get_product!(p.id)
    refute ProductImages.reprint?(fresh, fresh.image)
    assert {:error, _} = ProductImages.export_snapshots([])
    assert {:error, _} = ProductImages.export_snapshots(List.duplicate(other.id, 41))
    assert {:ok, [_, _]} = ProductImages.export_snapshots([other.id, p.id])
    {:ok, _} = Catalog.delete_product(other)
    assert {:error, _} = ProductImages.export_snapshots([other.id, p.id])
  end

  defp metadata_selects(fun) do
    parent = self()
    handler = "product-images-#{Ecto.UUID.generate()}"

    :telemetry.attach(
      handler,
      [:cozy_checkout, :repo, :query],
      fn _, _, meta, _ ->
        if meta.query =~ "product_images" and String.starts_with?(meta.query, "SELECT"),
          do: send(parent, {:metadata_select, meta.query})
      end,
      nil
    )

    try do
      fun.()
      count_queries(0)
    after
      :telemetry.detach(handler)
    end
  end

  defp count_queries(n) do
    receive do
      {:metadata_select, sql} ->
        refute sql =~ "\"original\""
        refute sql =~ "\"thumbnail\""
        count_queries(n + 1)
    after
      0 -> n
    end
  end
end
