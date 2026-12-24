defmodule CozyCheckout.KitchenCosts.PriceImports do
  @moduledoc "Private receipt drafts and atomic, explicitly reviewed ingredient observations."
  import Ecto.Query
  import Ecto.Changeset
  alias CozyCheckout.{Repo, Recipes, KitchenCosts}

  alias CozyCheckout.KitchenCosts.{
    PriceImport,
    PriceObservation,
    Purchase,
    PurchaseLine,
    Mapping,
    PriceExtractor,
    UnitConversion,
    UnitConversionRules
  }

  alias CozyCheckout.Recipes.Ingredient

  @editable ~w(draft review failed)
  @header ~w(merchant purchased_on document_number currency)
  @line ~w(source_name ingredient_id quantity unit package_count package_quantity package_unit line_total selected remember uncertainty position id remember_conversion archive_conversion)
  @decimal ~w(quantity package_count package_quantity line_total)

  def config, do: Application.get_env(:cozy_checkout, :kitchen_price_imports, [])

  def configured?,
    do:
      config()[:enabled] == true and config()[:openai_api_key] not in [nil, ""] and
        config()[:openai_model] not in [nil, ""]

  def list do
    Repo.all(
      from p in PriceImport,
        where: is_nil(p.archived_at),
        order_by: [desc: p.inserted_at],
        limit: 100
    )
  end

  def review_queue do
    Repo.all(
      from p in PriceImport,
        where: is_nil(p.archived_at) and p.state != "confirmed",
        order_by: [asc: p.inserted_at, asc: p.id]
    )
  end

  # Each file is committed independently, so a bad file cannot discard the others.
  # Reusing a queued, reviewed or confirmed document must never restart AI reading.
  def upload_for_review(bytes, filename) do
    Repo.transaction(fn ->
      doc = upload(bytes, filename) |> unwrap!()

      if configured?() and doc.state == "draft" and doc.revision == 1,
        do: enqueue(doc.id, doc.revision) |> unwrap!(),
        else: doc
    end)
  end

  def get!(id),
    do:
      Repo.one!(
        from p in PriceImport,
          where: p.id == ^id,
          select: %{p | draft: p.draft, proposal: p.proposal, metadata: p.metadata}
      )

  def prepare_review(id) do
    Repo.transaction(fn ->
      doc = locked!(id)
      lines = doc.draft["lines"] || []

      if doc.state in @editable and is_nil(doc.archived_at) and
           Enum.any?(lines, &(&1["id"] in [nil, ""])) do
        draft =
          Map.put(
            doc.draft,
            "lines",
            Enum.map(lines, fn line ->
              if line["id"] in [nil, ""],
                do: Map.put(line, "id", Ecto.UUID.generate()),
                else: line
            end)
          )

        update_private!(
          change(doc, draft: UnitConversionRules.prepare(draft), revision: doc.revision + 1)
        )
      else
        doc
      end
    end)
  end

  defp locked!(id),
    do:
      Repo.one!(
        from p in PriceImport,
          where: p.id == ^id,
          lock: "FOR UPDATE",
          select: %{p | draft: p.draft, metadata: p.metadata}
      )

  def upload(bytes, filename) do
    with {:ok, mime} <- content_type(bytes) do
      hash = :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)

      Repo.transaction(fn ->
        advisory("upload:" <> hash)

        existing =
          Repo.one(
            from p in PriceImport,
              where:
                p.sha256 == ^hash and is_nil(p.replaces_id) and is_nil(p.replaces_purchase_id)
          )

        if existing do
          existing =
            if existing.archived_at,
              do: update_private!(change(existing, archived_at: nil)),
              else: existing

          latest =
            Repo.one(
              from p in PriceImport,
                left_join: replacement in PriceImport,
                on: replacement.replaces_id == p.id and not is_nil(replacement.confirmed_at),
                where:
                  (p.id == ^existing.id or p.source_import_id == ^existing.id) and
                    not is_nil(p.confirmed_at) and is_nil(replacement.id)
            )

          latest || existing
        else
          insert_private!(
            change(%PriceImport{},
              original: bytes,
              filename: Path.basename(filename) |> String.slice(0, 255),
              content_type: mime,
              sha256: hash,
              draft: %{"currency" => "CZK", "lines" => []}
            )
          )
        end
      end)
    end
  end

  def content_type(bytes)
      when is_binary(bytes) and byte_size(bytes) > 0 and byte_size(bytes) <= 10_000_000 do
    case bytes do
      <<"%PDF-", _::binary>> -> {:ok, "application/pdf"}
      <<255, 216, 255, _::binary>> -> {:ok, "image/jpeg"}
      <<137, 80, 78, 71, 13, 10, 26, 10, _::binary>> -> {:ok, "image/png"}
      _ -> {:error, "Podporujeme PDF, JPEG a PNG. HEIC převeďte na JPEG nebo PDF."}
    end
  end

  def content_type(_), do: {:error, "Soubor je prázdný nebo větší než 10 MB."}

  def source_info!(id) do
    Repo.one!(
      from p in PriceImport,
        left_join: source in PriceImport,
        on: source.id == p.source_import_id,
        where: p.id == ^id,
        select: %{
          p
          | content_type: fragment("coalesce(?, ?)", source.content_type, p.content_type),
            filename: fragment("coalesce(?, ?)", source.filename, p.filename)
        }
    )
  end

  def original!(id) do
    Repo.one!(
      from p in PriceImport,
        left_join: source in PriceImport,
        on: source.id == p.source_import_id,
        where: p.id == ^id,
        select: %{
          p
          | original: fragment("coalesce(?, ?)", source.original, p.original),
            content_type: fragment("coalesce(?, ?)", source.content_type, p.content_type),
            filename: fragment("coalesce(?, ?)", source.filename, p.filename)
        }
    )
  end

  def save(id, revision, attrs) do
    Repo.transaction(fn ->
      doc = locked!(id)
      editable!(doc, revision)
      draft = clean_draft(attrs, doc.draft) |> UnitConversionRules.prepare()

      update_private!(
        change(doc, draft: draft, revision: doc.revision + 1, state: "review", error: nil)
      )
    end)
  end

  def approve_conversion(id, revision, line_id) do
    Repo.transaction(fn ->
      doc = locked!(id)
      editable!(doc, revision)
      draft = UnitConversionRules.prepare(doc.draft)

      ids =
        Enum.map(draft["lines"], & &1["ingredient_id"])
        |> Enum.filter(&match?({:ok, _}, Ecto.UUID.cast(&1)))

      ingredients =
        Repo.all(from i in Ingredient, where: i.id in ^ids and is_nil(i.archived_at))
        |> Map.new(&{&1.id, &1})

      unless Enum.any?(draft["lines"], &(&1["id"] == line_id)),
        do: Repo.rollback(:invalid_conversion)

      lines =
        Enum.map(draft["lines"], fn line ->
          if line["id"] == line_id do
            ingredient = ingredients[line["ingredient_id"]]

            with true <- not is_nil(ingredient),
                 true <- not is_nil(UnitConversion.kind(line["unit"], ingredient.base_unit)),
                 {:ok, _} <- UnitConversion.calculate(line, ingredient.base_unit) do
              Map.put(line, "approval", %{
                "fingerprint" =>
                  UnitConversion.fingerprint(line, draft["merchant"], ingredient.base_unit),
                "approved_at" => DateTime.to_iso8601(now()),
                "base_unit" => ingredient.base_unit
              })
            else
              {:error, reason} -> Repo.rollback(reason)
              _ -> Repo.rollback(:invalid_conversion)
            end
          else
            line
          end
        end)

      update_private!(change(doc, draft: Map.put(draft, "lines", lines), revision: revision + 1))
    end)
  end

  def archive(id, revision) do
    Repo.transaction(fn ->
      doc = locked!(id)
      editable!(doc, revision)
      update_private!(change(doc, archived_at: now(), revision: doc.revision + 1))
    end)
  end

  def enqueue(id, revision) do
    if configured?() do
      Repo.transaction(fn ->
        doc = locked!(id)
        editable!(doc, revision)

        if is_nil(original!(id).original),
          do: Repo.rollback("Historický nákup nemá soubor; doplňte ceny ručně.")

        run = Ecto.UUID.generate()

        job =
          %{"id" => id, "run_id" => run, "revision" => revision + 1}
          |> CozyCheckout.KitchenCosts.PriceImportWorker.new()
          |> Oban.insert()
          |> unwrap!()

        update_private!(
          change(doc,
            run_id: run,
            job_id: job.id,
            state: "queued",
            revision: revision + 1,
            error: nil,
            metadata: %{
              "model" => config()[:openai_model],
              "prompt_version" => PriceExtractor.prompt_version(),
              "schema_version" => 2,
              "attempts" => 0
            }
          )
        )
      end)
    else
      {:error, "AI není zapnutá nebo chybí OPENAI_API_KEY / KITCHEN_PRICES_OPENAI_MODEL."}
    end
  end

  def claim(id, run, revision, attempt) do
    Repo.transaction(fn ->
      doc = locked!(id)
      active!(doc, run, revision)
      metadata = Map.put(doc.metadata, "attempts", attempt)
      update_private!(change(doc, state: "processing", metadata: metadata))
    end)
  end

  def finish(id, run, revision, result) do
    Repo.transaction(fn ->
      doc = locked!(id)
      active!(doc, run, revision)

      case result do
        {:ok, proposal, metadata} ->
          # Load the catalogue and alias dictionary once. IDs and units are checked again at confirmation.
          ingredients = Recipes.list_ingredients() |> Map.new(&{&1.id, &1})
          mappings = KitchenCosts.list_mappings()
          aliases = Map.new(mappings, &{{&1.merchant_key, &1.source_key}, &1})

          lines =
            Enum.with_index(proposal["lines"], 1)
            |> Enum.map(fn {line, number} ->
              mapping =
                aliases[
                  {KitchenCosts.normalize_purchase_name(proposal["merchant"]),
                   KitchenCosts.normalize_purchase_name(line["source_name"])}
                ]

              id = line["ingredient_id"]
              conflict = mapping && mapping.ingredient_id != id
              ingredient = ingredients[id]

              valid =
                ingredient && is_nil(ingredient.archived_at) &&
                  Recipes.compatible?(line["unit"], ingredient.base_unit)

              line_changeset =
                PurchaseLine.changeset(
                  %PurchaseLine{},
                  Map.merge(line, %{"line_number" => number, "classification" => "ingredient"})
                )

              line
              |> Map.put("line_number", number)
              |> Map.put("id", Ecto.UUID.generate())
              |> Map.put("conversion", PriceExtractor.conversion(line["conversion"]))
              |> Map.put(
                "selected",
                valid == true and line_changeset.valid? and valid_header?(proposal) and
                  conflict != true and
                  line["uncertainty"] in [nil, ""] and
                  proposal["discount_warning"] in [nil, ""] and decimal?(line["quantity"]) and
                  decimal?(line["line_total"])
              )
              |> Map.put(
                "uncertainty",
                if(conflict,
                  do:
                    "Konflikt: AI navrhuje #{if ingredient, do: ingredient.name, else: id || "bez přiřazení"}; slovník #{mapping.ingredient.name}. Zkontrolujte surovinu. #{line["uncertainty"]}",
                  else: line["uncertainty"]
                )
              )
            end)

          versions =
            Map.new(mappings, fn m ->
              {mapping_key(m.merchant_key, m.source_key), m.lock_version}
            end)

          draft =
            proposal
            |> Map.put("lines", lines)
            |> Map.put("mapping_versions", versions)
            |> UnitConversionRules.prepare()

          update_private!(
            change(doc,
              proposal: proposal,
              draft: draft,
              state: "review",
              revision: revision + 1,
              metadata: Map.merge(doc.metadata, metadata),
              error: nil
            )
          )

        {:error, message, metadata} ->
          update_private!(
            change(doc,
              state: "failed",
              error: message,
              metadata: Map.merge(doc.metadata, metadata)
            )
          )
      end
    end)
  end

  def reconcile(id) do
    Repo.transaction(fn ->
      doc = Repo.one!(from p in PriceImport, where: p.id == ^id, lock: "FOR UPDATE")

      if doc.state in ~w(queued processing) do
        job = doc.job_id && Repo.get(Oban.Job, doc.job_id)

        orphaned =
          job && job.state == "executing" && job.attempted_at &&
            DateTime.diff(now(), job.attempted_at) > 600

        if orphaned, do: Oban.cancel_job(job.id)

        if is_nil(job) or job.state in ~w(discarded cancelled completed) or orphaned == true do
          update_private!(
            change(doc,
              state: "failed",
              error: "Čtení bylo přerušeno. Návrh lze upravit nebo spustit znovu.",
              revision: doc.revision + 1
            )
          )
        else
          doc
        end
      else
        doc
      end
    end)
  end

  def confirm(id, revision, attrs, opts \\ []) do
    Repo.transaction(fn ->
      doc = locked!(id)

      if doc.state == "confirmed" do
        doc
      else
        editable!(doc, revision)
        draft = clean_draft(attrs, doc.draft)

        header =
          {%{},
           %{merchant: :string, purchased_on: :date, currency: :string, document_number: :string}}
          |> cast(draft, [:merchant, :purchased_on, :currency, :document_number])
          |> validate_required([:merchant, :purchased_on, :currency])
          |> validate_inclusion(:currency, ["CZK"])
          |> validate_length(:merchant, max: 255)
          |> validate_length(:document_number, max: 255)

        unless header.valid?, do: Repo.rollback(header)
        selected = Enum.filter(draft["lines"], &selected?/1)

        if selected == [] and
             not (doc.withdrawal and
                    (not is_nil(doc.replaces_id) or not is_nil(doc.replaces_purchase_id))),
           do: Repo.rollback("Vyberte alespoň jednu cenu.")

        lock_replacement!(doc)
        duplicate!(doc, header, opts)

        ids =
          selected
          |> Enum.map(& &1["ingredient_id"])
          |> Enum.filter(&match?({:ok, _}, Ecto.UUID.cast(&1)))
          |> Enum.uniq()
          |> Enum.sort()

        ingredients =
          Repo.all(from i in Ingredient, where: i.id in ^ids, order_by: i.id, lock: "FOR SHARE")
          |> Map.new(&{&1.id, &1})

        rows = Enum.map(selected, &observation!(&1, ingredients, draft["merchant"]))
        UnitConversionRules.persist!(draft, selected, ingredients)
        remember!(draft, selected, ingredients)

        saved =
          update_private!(
            change(
              doc,
              Map.merge(apply_changes(header), %{
                draft: draft,
                state: "confirmed",
                confirmed_at: now(),
                revision: doc.revision + 1,
                error: nil
              })
            )
          )

        Enum.each(rows, fn row ->
          insert_private!(change(%PriceObservation{}, Map.put(row, :price_import_id, doc.id)))
        end)

        saved
      end
    end)
  end

  def replace(id, type \\ :price_import, withdrawal \\ false) do
    Repo.transaction(fn ->
      {original, lines, attrs} =
        case type do
          :price_import ->
            p = locked!(id)
            unless p.state == "confirmed", do: Repo.rollback(:not_confirmed)

            {p,
             Repo.all(
               from l in PriceObservation,
                 where: l.price_import_id == ^id,
                 order_by: l.line_number
             ), [replaces_id: id, source_import_id: p.source_import_id || p.id]}

          :legacy_purchase ->
            p = Repo.one!(from p in Purchase, where: p.id == ^id, lock: "FOR UPDATE")

            {p,
             Repo.all(
               from l in PurchaseLine,
                 where: l.purchase_id == ^id and l.classification == "ingredient",
                 order_by: l.line_number
             ), [replaces_purchase_id: id]}
        end

      draft =
        Map.new(@header, fn key ->
          {key, encode(Map.get(original, String.to_existing_atom(key)))}
        end)

      draft =
        Map.put(
          draft,
          "lines",
          Enum.map(lines, fn line ->
            Map.new(
              @line --
                ~w(selected remember uncertainty position id remember_conversion archive_conversion),
              fn key ->
                {key, encode(Map.get(line, String.to_existing_atom(key)))}
              end
            )
            |> Map.put(
              "conversion",
              if(Map.get(line, :conversion),
                do:
                  Map.drop(
                    line.conversion,
                    ~w(approved_at fingerprint base_quantity base_unit rule_id rule_version source_quantity source_unit line_id factor_unit)
                  )
              )
            )
            |> Map.put("selected", not withdrawal and is_nil(Map.get(line, :conversion)))
          end)
        )

      doc = struct(PriceImport, attrs)
      lock_replacement!(doc)
      insert_private!(change(doc, draft: replacement_draft(draft), withdrawal: withdrawal))
    end)
  end

  defp replacement_draft(draft) do
    clean = clean_draft(draft, %{})

    lines =
      Enum.zip_with(clean["lines"], draft["lines"], fn line, original ->
        Map.put(line, "conversion", original["conversion"])
      end)

    clean |> Map.put("lines", lines) |> UnitConversionRules.prepare()
  end

  defp observation!(line, ingredients, merchant) do
    invalid_numbers =
      Enum.filter(@decimal, fn key -> line[key] not in [nil, ""] and not decimal?(line[key]) end)

    if invalid_numbers != [] do
      cs =
        Enum.reduce(invalid_numbers, change(%PriceObservation{}), fn key, cs ->
          add_error(
            cs,
            String.to_existing_atom(key),
            "Zadejte desetinné číslo bez exponentu (nejvýše 10 + 8 číslic)"
          )
        end)

      Repo.rollback({:line, line["line_number"], cs})
    end

    attrs = Map.merge(line, %{"classification" => "ingredient"})
    ingredient = ingredients[line["ingredient_id"]]
    cross = ingredient && not Recipes.compatible?(line["unit"], ingredient.base_unit)

    validation_attrs =
      if cross, do: Map.drop(attrs, ~w(package_count package_quantity package_unit)), else: attrs

    cs = PurchaseLine.changeset(%PurchaseLine{}, validation_attrs)
    ingredient = ingredients[get_field(cs, :ingredient_id)]

    cs =
      cond do
        is_nil(ingredient) or not is_nil(ingredient.archived_at) ->
          add_error(cs, :ingredient_id, "Vyberte aktivní surovinu")

        cross and not approved?(line, merchant, ingredient.base_unit) ->
          add_error(cs, :unit, "Převod jednotek vyžaduje samostatné potvrzení")

        true ->
          cs
      end

    unless cs.valid?, do: Repo.rollback({:line, line["line_number"], cs})

    quantity =
      case UnitConversion.calculate(line, ingredient.base_unit) do
        {:ok, value} ->
          value

        {:error, _} ->
          Repo.rollback(
            {:line, line["line_number"],
             add_error(cs, :quantity, "Neplatný převod nebo nesouhlas balení")}
          )
      end

    conversion =
      if cross do
        Map.merge(
          line["conversion"],
          Map.merge(line["approval"], %{
            "base_quantity" => Decimal.to_string(quantity, :normal),
            "base_unit" => ingredient.base_unit,
            "source_quantity" => line["quantity"],
            "source_unit" => line["unit"],
            "line_id" => line["id"],
            "factor_unit" =>
              case line["conversion"]["kind"] do
                "piece_weight" -> "kg/ks"
                "density" -> "kg/l"
                _ -> nil
              end
          })
        )
      end

    cs
    |> apply_changes()
    |> Map.from_struct()
    |> Map.take([
      :line_number,
      :source_name,
      :ingredient_id,
      :quantity,
      :unit,
      :package_count,
      :package_quantity,
      :package_unit,
      :line_total
    ])
    |> Map.merge(%{
      conversion: conversion,
      package_count: parse_optional(line["package_count"]),
      package_quantity: parse_optional(line["package_quantity"]),
      package_unit: if(line["package_unit"] in [nil, ""], do: nil, else: line["package_unit"]),
      base_quantity: quantity,
      base_unit: ingredient.base_unit,
      ingredient_name: ingredient.name
    })
  end

  defp remember!(draft, selected, _ingredients) do
    merchant = KitchenCosts.normalize_purchase_name(draft["merchant"])

    updates =
      selected
      |> Enum.filter(&(&1["remember"] in [true, "true"]))
      |> Enum.group_by(&KitchenCosts.normalize_purchase_name(&1["source_name"]))
      |> Enum.sort_by(&elem(&1, 0))

    Enum.each(updates, fn {source, _} ->
      Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
        "kitchen-mapping:" <> Jason.encode!([merchant, source])
      ])
    end)

    sources = Enum.map(updates, &elem(&1, 0))

    current =
      if sources == [],
        do: %{},
        else:
          Repo.all(
            from m in Mapping,
              where:
                m.merchant_key == ^merchant and m.source_key in ^sources and is_nil(m.archived_at),
              lock: "FOR UPDATE"
          )
          |> Map.new(&{&1.source_key, &1})

    Enum.each(updates, fn {source, entries} ->
      if entries |> Enum.map(& &1["ingredient_id"]) |> Enum.uniq() |> length() != 1,
        do: Repo.rollback(:mapping_changed)

      m = current[source]
      expected = (draft["mapping_versions"] || %{})[mapping_key(merchant, source)]
      if (m && m.lock_version) != expected, do: Repo.rollback(:mapping_changed)
      line = hd(entries)

      cs =
        Mapping.changeset(m || %Mapping{}, %{
          merchant_key: merchant,
          source_key: source,
          source_name: line["source_name"],
          ingredient_id: line["ingredient_id"]
        })

      cs = if m, do: optimistic_lock(cs, :lock_version), else: cs
      cs |> insert_or_update_private() |> unwrap!()
    end)
  end

  defp duplicate!(doc, header, opts) do
    merchant = get_field(header, :merchant) |> KitchenCosts.normalize_purchase_name()
    date = get_field(header, :purchased_on)
    number = get_field(header, :document_number)

    if not is_nil(number) and is_nil(doc.replaces_id) and is_nil(doc.replaces_purchase_id) do
      advisory("receipt:" <> Jason.encode!([merchant, Date.to_iso8601(date), number]))

      query =
        from p in PriceImport,
          where:
            not is_nil(p.confirmed_at) and p.purchased_on == ^date and
              p.document_number == ^number,
          where: fragment("lower(btrim(?))", p.merchant) == ^merchant

      legacy =
        from p in Purchase,
          where: p.purchased_on == ^date and p.document_number == ^number,
          where: fragment("lower(btrim(?))", p.merchant) == ^merchant

      if Keyword.get(opts, :allow_duplicate, false) != true and
           (Repo.exists?(query) or Repo.exists?(legacy)),
         do: Repo.rollback(:possible_duplicate)
    end
  end

  defp lock_replacement!(doc) do
    cond do
      doc.replaces_id ->
        Repo.one!(from p in PriceImport, where: p.id == ^doc.replaces_id, lock: "FOR UPDATE")

        if Repo.exists?(
             from p in PriceImport,
               where: p.replaces_id == ^doc.replaces_id and not is_nil(p.confirmed_at)
           ),
           do: Repo.rollback(:already_replaced)

      doc.replaces_purchase_id ->
        Repo.one!(
          from p in Purchase, where: p.id == ^doc.replaces_purchase_id, lock: "FOR UPDATE"
        )

        if Repo.exists?(from p in Purchase, where: p.replaces_id == ^doc.replaces_purchase_id) or
             Repo.exists?(
               from p in PriceImport,
                 where:
                   p.replaces_purchase_id == ^doc.replaces_purchase_id and
                     not is_nil(p.confirmed_at)
             ),
           do: Repo.rollback(:already_replaced)

      true ->
        :ok
    end
  end

  def record_retry(id, run, revision, message, metadata) do
    Repo.transaction(fn ->
      doc = locked!(id)
      active!(doc, run, revision)
      update_private!(change(doc, error: message, metadata: Map.merge(doc.metadata, metadata)))
    end)
  end

  def refresh_mappings(id, revision) do
    Repo.transaction(fn ->
      doc = locked!(id)
      editable!(doc, revision)
      mappings = KitchenCosts.list_mappings()

      versions =
        Map.new(mappings, &{mapping_key(&1.merchant_key, &1.source_key), &1.lock_version})

      update_private!(
        change(doc,
          draft:
            doc.draft
            |> Map.put("mapping_versions", versions)
            |> Map.delete("conversion_versions")
            |> Map.update!("lines", fn lines ->
              Enum.map(lines, fn line ->
                line = Map.drop(line, ~w(approval conversion_context))

                if get_in(line, ["conversion", "origin"]) == "remembered",
                  do: Map.delete(line, "conversion"),
                  else: line
              end)
            end)
            |> UnitConversionRules.prepare(),
          revision: revision + 1
        )
      )
    end)
  end

  defp clean_draft(attrs, previous) do
    lines = attrs["lines"] || []
    lines = if is_map(lines), do: KitchenCosts.review_lines(lines), else: lines
    unless is_list(lines) and length(lines) <= 200, do: Repo.rollback("Nejvýše 200 řádků.")

    draft =
      Map.take(attrs, @header ++ ~w(allow_duplicate))
      |> Map.put("discount_warning", previous["discount_warning"])

    if byte_size(Jason.encode!(draft)) > 10_000 or byte_size(Jason.encode!(lines)) > 200_000,
      do: Repo.rollback("Návrh je příliš velký.")

    ids = Enum.map(lines, & &1["id"]) |> Enum.reject(&(&1 in [nil, ""]))
    if length(ids) != length(Enum.uniq(ids)), do: Repo.rollback(:invalid_conversion)

    draft
    |> Map.put("conversion_versions", previous["conversion_versions"] || %{})
    |> Map.put("mapping_versions", previous["mapping_versions"] || %{})
    |> Map.put(
      "lines",
      Enum.with_index(lines, 1)
      |> Enum.map(fn {line, n} ->
        old =
          if is_binary(line["id"]),
            do: Enum.find(previous["lines"] || [], %{}, &(&1["id"] == line["id"])),
            else: %{}

        id = old["id"] || Ecto.UUID.generate()

        Map.merge(
          Map.take(old, ~w(uncertainty position conversion_context conversion_conflict)),
          Map.take(line, @line)
        )
        |> Map.put("id", id)
        |> Map.update("ingredient_id", nil, &canonical_id/1)
        |> Map.put("conversion", clean_conversion(line["conversion"], old["conversion"]))
        |> preserve_approval(old, attrs["merchant"], previous["merchant"])
        |> Map.put("line_number", n)
      end)
    )
  end

  defp canonical_id(value) do
    case Ecto.UUID.cast(value) do
      {:ok, id} -> id
      _ -> value
    end
  end

  defp compact_conversion(value, fields),
    do:
      Map.take(value, fields)
      |> Map.filter(fn {_, v} -> is_binary(v) and v != "" and byte_size(v) <= 4000 end)

  defp clean_conversion(nil, old), do: old

  defp clean_conversion(value, old) when is_map(value) do
    fields = ~w(kind factor target_quantity measurement explanation)
    editable = compact_conversion(value, fields)

    if old && compact_conversion(old, fields) == editable do
      old
    else
      Map.merge(editable, %{
        "origin" => "manual",
        "version" => if(old, do: old["version"] || 1, else: 0) + 1
      })
    end
  end

  defp clean_conversion(_, _), do: nil

  defp preserve_approval(line, old, merchant, old_merchant) do
    approval = old["approval"]

    if approval && merchant == old_merchant &&
         approved?(line |> Map.put("approval", approval), merchant, approval["base_unit"]),
       do: Map.put(line, "approval", approval),
       else: line
  end

  defp approved?(line, merchant, target) do
    approval = line["approval"] || %{}
    approval["fingerprint"] == UnitConversion.fingerprint(line, merchant, target)
  end

  defp parse_optional(v) when v in [nil, ""], do: nil
  defp parse_optional(v), do: Decimal.new(v)

  defp valid_header?(proposal) do
    proposal["currency"] == "CZK" and is_binary(proposal["merchant"]) and
      String.trim(proposal["merchant"]) != "" and
      is_binary(proposal["purchased_on"]) and
      match?({:ok, _}, Date.from_iso8601(proposal["purchased_on"]))
  end

  def decimal?(value) when is_binary(value), do: Regex.match?(~r/^\d{1,10}(\.\d{1,8})?$/, value)
  def decimal?(_), do: false
  defp selected?(line), do: line["selected"] in [true, "true"]

  defp editable!(doc, revision) do
    if doc.revision != revision, do: Repo.rollback(:stale_revision)
    if doc.state not in @editable or doc.archived_at, do: Repo.rollback(:not_editable)
  end

  defp active!(doc, run, revision) do
    if doc.run_id != run or doc.revision != revision or doc.state not in ~w(queued processing),
      do: Repo.rollback(:stale_run)
  end

  defp encode(%Decimal{} = v), do: Decimal.to_string(v, :normal)
  defp encode(%Date{} = v), do: Date.to_iso8601(v)
  defp encode(v), do: v
  defp mapping_key(merchant, source), do: Jason.encode!([merchant, source])

  defp advisory(key),
    do: Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", ["kitchen-" <> key])

  defp update_private!(changeset), do: Repo.update!(changeset, log: false)
  defp insert_private!(changeset), do: Repo.insert!(changeset, log: false)
  defp insert_or_update_private(changeset), do: Repo.insert_or_update(changeset, log: false)

  defp unwrap!({:ok, value}), do: value
  defp unwrap!({:error, reason}), do: Repo.rollback(reason)
  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
