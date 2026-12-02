defmodule CozyCheckout.ProductImages do
  @moduledoc "Persisted product media and durable reservations for explicit paid image requests."
  import Ecto.Query
  alias Ecto.Changeset
  alias CozyCheckout.Repo
  alias CozyCheckout.Catalog.Product
  alias CozyCheckout.ProductImages.{Image, Generation, Media}
  @active ~w(queued generating)
  @style "jd-1"

  def config, do: Application.get_env(:cozy_checkout, :product_images, [])

  def enabled?,
    do: config()[:enabled] == true and is_binary(config()[:api_key]) and config()[:api_key] != ""

  def style_version, do: @style
  def image(id), do: Repo.get_by(Image, product_id: id)

  def status(id) do
    Repo.one(
      from g in Generation,
        where: g.product_id == ^id,
        order_by: [desc: g.inserted_at, desc: g.id],
        limit: 1
    )
  end

  def generation_states(ids) do
    Repo.all(
      from g in Generation,
        where: g.product_id in ^ids,
        distinct: g.product_id,
        order_by: [asc: g.product_id, desc: g.inserted_at, desc: g.id],
        select: {g.product_id, g.state}
    )
    |> Map.new()
  end

  def stale?(product, %Image{source: "generated"} = image),
    do:
      product.name != image.name_snapshot or
        product.image_description != image.description_snapshot or image.style_version != @style

  def stale?(_, _), do: false

  # Shared projection for all catalog paths. No payload columns are selected.
  def metadata_query, do: from(i in Image)

  def public_media(id, version, kind) when kind in ["thumbnail", "original"] do
    field = if kind == "thumbnail", do: :thumbnail, else: :original

    Repo.one(
      from i in Image,
        join: p in Product,
        on: p.id == i.product_id,
        left_join: c in assoc(p, :category),
        where:
          p.id == ^id and i.version == ^version and is_nil(p.deleted_at) and p.active and
            p.visible_in_pos,
        where: is_nil(p.category_id) or (is_nil(c.deleted_at) and c.visible_in_pos),
        select: %{bytes: field(i, ^field), mime: i.mime}
    )
  end

  def public_media(_, _, _), do: nil

  def admin_media(id, version, kind) when kind in ["thumbnail", "original"] do
    field = if kind == "thumbnail", do: :thumbnail, else: :original

    Repo.one(
      from i in Image,
        join: p in Product,
        on: p.id == i.product_id,
        where: p.id == ^id and i.version == ^version and is_nil(p.deleted_at),
        select: %{bytes: field(i, ^field), mime: i.mime}
    )
  end

  def admin_media(_, _, _), do: nil

  def upload(id, bytes) do
    with {:ok, media} <- Media.prepare(bytes) do
      Repo.transaction(fn ->
        p = locked_product!(id)
        invalidate_locked(p.id)
        p |> Changeset.change(image_request_id: Ecto.UUID.generate()) |> Repo.update!()
        save_image!(p, media, %{source: "uploaded"})
      end)
    end
  end

  def enqueue(id, opts \\ []) do
    if enabled?() do
      Repo.transaction(fn ->
        p = locked_product!(id)
        current = image(id)

        active =
          Repo.one(from g in Generation, where: g.product_id == ^id and g.state in ^@active)

        missing_only = Keyword.get(opts, :missing_only, true)

        cond do
          active ->
            Repo.rollback(:already_running)

          missing_only and current ->
            Repo.rollback(:already_present)

          true ->
            run =
              Repo.insert!(%Generation{
                product_id: id,
                name_snapshot: p.name,
                description_snapshot: p.image_description,
                style_version: @style,
                model: config()[:model] || "gpt-image-1.5",
                quality: config()[:quality] || "medium",
                missing_only: missing_only
              })

            p |> Changeset.change(image_request_id: run.id) |> Repo.update!()
            %{generation_id: run.id} |> CozyCheckout.ProductImages.Worker.new() |> Oban.insert!()
            run
        end
      end)
    else
      {:error, :disabled}
    end
  end

  # Only explicit IDs, bounded and deduplicated; never implicitly expands a filtered page.
  def enqueue_missing(ids) when is_list(ids) and length(ids) <= 40 do
    Enum.map(Enum.uniq(ids), &{&1, enqueue(&1)})
  end

  def missing_candidates(ids) do
    from(p in Product,
      left_join: i in Image,
      on: i.product_id == p.id,
      left_join: g in Generation,
      on: g.product_id == p.id and g.state in ^@active,
      where: p.id in ^ids and is_nil(p.deleted_at) and is_nil(i.id) and is_nil(g.id),
      select: p.id
    )
    |> Repo.all()
  end

  # Product writes and workers use the same lock order: product, then generation.
  def invalidate_locked(id) do
    from(g in Generation, where: g.product_id == ^id and g.state in ^@active)
    |> Repo.update_all(set: [state: "superseded", updated_at: now()])
  end

  def reserve(id) do
    Repo.transaction(fn ->
      run = Repo.get!(Generation, id)
      p = locked_product(run.product_id)
      run = Repo.get!(Generation, id)

      cond do
        run.state == "generating" ->
          # A duplicate job may overlap a healthy worker. Recovery handles stale reservations.
          :skip

        run.state != "queued" ->
          :skip

        not current?(p, run) or (run.missing_only and image(run.product_id)) ->
          set_run!(run, "superseded", nil)
          :skip

        not enabled?() ->
          set_run!(run, "failed", "Generování je vypnuté nebo chybí API klíč.")
          :skip

        true ->
          run
          |> Changeset.change(
            state: "generating",
            attempt_id: Ecto.UUID.generate(),
            submitted_at: now()
          )
          |> Repo.update!()
      end
    end)
  end

  def complete(run, bytes) do
    case Media.prepare(bytes) do
      {:ok, media} ->
        Repo.transaction(fn ->
          p = locked_product(run.product_id)
          fresh = Repo.get!(Generation, run.id)

          if current?(p, run) and fresh.state == "generating" and
               fresh.attempt_id == run.attempt_id do
            saved =
              save_image!(p, media, %{
                source: "generated",
                model: run.model,
                style_version: run.style_version
              })

            set_run!(fresh, "ready", nil)
            saved
          else
            if fresh.state == "generating", do: set_run!(fresh, "superseded", nil)
            :superseded
          end
        end)

      {:error, message} ->
        fail(run.id, "needs_attention", message <> " Požadavek mohl být zpoplatněn.")
    end
  end

  def fail(id, state, message) when state in ["failed", "needs_attention"] do
    from(g in Generation, where: g.id == ^id and g.state == "generating")
    |> Repo.update_all(set: [state: state, error: message, updated_at: now()])

    :ok
  end

  # Recovery never submits a second paid POST. Queued runs can safely get another job.
  def reconcile do
    cutoff = DateTime.add(now(), -600, :second)
    runs = Repo.all(from g in Generation, where: g.state in ^@active and g.updated_at < ^cutoff)

    Enum.each(runs, fn run ->
      if run.state == "generating" do
        fail(
          run.id,
          "needs_attention",
          "Běh se přerušil po rezervaci požadavku. Zkontrolujte výsledek před ručním opakováním."
        )
      else
        %{generation_id: run.id} |> CozyCheckout.ProductImages.Worker.new() |> Oban.insert()
      end
    end)

    :ok
  end

  def export_snapshots(ids) when is_list(ids) and length(ids) in 1..40 do
    ids = Enum.uniq(ids)
    # One statement per bounded batch keeps each name and image version consistent.
    snapshots =
      ids
      |> Enum.chunk_every(8)
      |> Enum.flat_map(fn batch ->
        Repo.all(
          from p in Product,
            left_join: i in Image,
            on: i.product_id == p.id,
            where: p.id in ^batch and is_nil(p.deleted_at),
            select: %{
              id: p.id,
              name: p.name,
              image_version: i.version,
              bytes: i.original,
              mime: i.mime
            }
        )
      end)
      |> Map.new(&{&1.id, &1})

    if map_size(snapshots) == length(ids),
      do: {:ok, Enum.map(ids, &Map.fetch!(snapshots, &1))},
      else: {:error, "Některé vybrané produkty již nejsou dostupné."}
  end

  def export_snapshots(_), do: {:error, "Vyberte 1 až 40 produktů pro jeden export."}

  def fingerprint(p, version) do
    :crypto.hash(
      :sha256,
      Jason.encode!([p.name, version, CozyCheckout.ProductImages.Cards.version()])
    )
    |> Base.encode16(case: :lower)
  end

  def record_export(snapshots) do
    Enum.each(snapshots, fn s ->
      from(p in Product, where: p.id == ^s.id)
      |> Repo.update_all(set: [card_export_fingerprint: fingerprint(s, s.image_version)])
    end)
  end

  def reprint?(p, image),
    do:
      p.card_export_fingerprint != nil and
        p.card_export_fingerprint != fingerprint(p, image && image.version)

  defp save_image!(p, media, metadata) do
    attrs =
      Map.merge(
        media,
        Map.merge(
          %{
            version: Ecto.UUID.generate(),
            name_snapshot: p.name,
            description_snapshot: p.image_description,
            model: nil,
            style_version: nil
          },
          metadata
        )
      )

    existing = image(p.id) || %Image{product_id: p.id}
    existing |> Changeset.change(attrs) |> Repo.insert_or_update!()
  end

  defp current?(nil, _), do: false

  defp current?(p, run),
    do:
      is_nil(p.deleted_at) and p.image_request_id == run.id and p.name == run.name_snapshot and
        p.image_description == run.description_snapshot

  defp locked_product(id), do: Repo.one(from p in Product, where: p.id == ^id, lock: "FOR UPDATE")

  defp locked_product!(id) do
    case locked_product(id) do
      %Product{deleted_at: nil} = p -> p
      _ -> Repo.rollback(:not_found)
    end
  end

  defp set_run!(run, state, error),
    do: run |> Changeset.change(state: state, error: error) |> Repo.update!()

  defp now, do: DateTime.utc_now(:microsecond)
end
