defmodule CozyCheckout.KitchenPriceExtractorTest do
  use CozyCheckout.DataCase, async: false
  import CozyCheckout.RecipeFixtures
  import CozyCheckout.PriceImportFixtures

  alias CozyCheckout.KitchenCosts.{
    PriceExtractor,
    PriceImports,
    PriceImportWorker,
    PriceImport,
    PriceObservation
  }

  setup do
    previous = Req.default_options()
    previous_cfg = Application.get_env(:cozy_checkout, :kitchen_price_imports)

    cfg = [
      enabled: true,
      openai_api_key: "test-key",
      openai_model: "test-model",
      original_only: true
    ]

    Req.default_options(plug: {Req.Test, __MODULE__})
    Application.put_env(:cozy_checkout, :kitchen_price_imports, cfg)
    Req.Test.verify_on_exit!()

    on_exit(fn ->
      Req.default_options(previous)

      if previous_cfg,
        do: Application.put_env(:cozy_checkout, :kitchen_price_imports, previous_cfg),
        else: Application.delete_env(:cozy_checkout, :kitchen_price_imports)
    end)

    %{cfg: cfg}
  end

  defp completed(conn, data) do
    Req.Test.json(conn, %{
      "status" => "completed",
      "usage" => %{"input_tokens" => 12},
      "output" => [
        %{
          "type" => "message",
          "content" => [%{"type" => "output_text", "text" => Jason.encode!(data)}]
        }
      ]
    })
  end

  test "batch uploads enqueue each new file once without publishing any prices" do
    bytes = "%PDF-1.7 batch " <> Ecto.UUID.generate()
    assert {:ok, first} = PriceImports.upload_for_review(bytes, "first.pdf")
    assert {:ok, duplicate} = PriceImports.upload_for_review(bytes, "renamed.pdf")

    assert {:ok, second} =
             PriceImports.upload_for_review(bytes <> " second", "second.pdf")

    assert first.state == "queued"
    assert second.state == "queued"
    assert duplicate.id == first.id
    assert duplicate.job_id == first.job_id
    assert first.job_id != second.job_id
    assert Repo.get!(Oban.Job, first.job_id).args["id"] == first.id
    assert Repo.get!(Oban.Job, second.job_id).args["id"] == second.id
    assert Repo.aggregate(PriceObservation, :count) == 0

    assert {:error, _} = PriceImports.upload_for_review("invalid", "bad.pdf")
    assert length(PriceImports.review_queue()) == 2
  end

  test "uploading a saved draft or confirmed receipt does not start another reading" do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    doc = price_import_fixture()
    source = PriceImports.original!(doc.id)
    {:ok, saved} = PriceImports.save(doc.id, doc.revision, price_draft([price_line(ingredient)]))

    assert {:ok, repeated} = PriceImports.upload_for_review(source.original, "again.pdf")
    assert repeated.id == saved.id
    assert repeated.state == "review"
    assert repeated.job_id == nil

    {:ok, confirmed} = PriceImports.confirm(saved.id, saved.revision, saved.draft)
    assert {:ok, repeated} = PriceImports.upload_for_review(source.original, "again.pdf")
    assert repeated.id == confirmed.id
    assert repeated.state == "confirmed"
    assert repeated.job_id == nil
    assert PriceImports.review_queue() == []
    assert Repo.aggregate(PriceObservation, :count) == 1
  end

  test "uploads remain editable persistent drafts when AI is disabled" do
    Application.put_env(:cozy_checkout, :kitchen_price_imports, enabled: false)
    assert {:ok, doc} = PriceImports.upload_for_review("%PDF-1.7 manual", "manual.pdf")
    assert doc.state == "draft"
    assert doc.job_id == nil
    assert PriceImports.get!(doc.id).draft == %{"currency" => "CZK", "lines" => []}
  end

  defp body(conn) do
    {:ok, raw, conn} = Plug.Conn.read_body(conn)
    {Jason.decode!(raw), conn}
  end

  defp run(doc, attempt \\ 1) do
    PriceImportWorker.perform(%Oban.Job{
      args: %{"id" => doc.id, "run_id" => doc.run_id, "revision" => doc.revision},
      attempt: attempt,
      max_attempts: 3
    })
  end

  test "Responses PDF and image inputs include the bounded catalogue and aliases, strict schema and store:false",
       %{cfg: cfg} do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    {:ok, _} = CozyCheckout.KitchenCosts.set_mapping("Test obchod", "Smetana", ingredient.id, nil)

    for {bytes, mime, input_type} <- [
          {"%PDF-1.7 data", "application/pdf", "input_file"},
          {<<255, 216, 255, 0>>, "image/jpeg", "input_image"},
          {<<137, 80, 78, 71, 13, 10, 26, 10, 0>>, "image/png", "input_image"}
        ] do
      Req.Test.expect(__MODULE__, fn conn ->
        {request, conn} = body(conn)
        assert request["store"] == false
        assert request["model"] == "test-model"
        assert request["text"]["format"]["strict"]
        [text, source] = hd(request["input"])["content"]
        context = Jason.decode!(text["text"])
        assert Enum.any?(context["catalog"], &(&1["id"] == ingredient.id))
        assert hd(context["aliases"])["ingredient_id"] == ingredient.id
        assert source["type"] == input_type
        assert (source["file_data"] || source["image_url"]) =~ "data:#{mime};base64,"
        completed(conn, proposal(ingredient))
      end)

      assert {:ok, data, %{"usage" => %{"input_tokens" => 12}}} =
               PriceExtractor.extract(%{original: bytes, content_type: mime}, cfg)

      assert data["currency"] == "CZK"
    end
  end

  test "worker persists a review proposal, usage and attempts without creating prices" do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    doc = price_import_fixture()
    {:ok, queued} = PriceImports.enqueue(doc.id, 1)
    Req.Test.expect(__MODULE__, &completed(&1, proposal(ingredient)))
    assert :ok = run(queued)
    saved = PriceImports.get!(doc.id)
    assert saved.state == "review"
    assert hd(saved.draft["lines"])["selected"]
    assert saved.metadata["usage"]["input_tokens"] == 12
    assert saved.metadata["attempts"] == 1
    assert Repo.aggregate(PriceObservation, :count) == 0
  end

  test "an empty catalogue retains unmatched food rows for manual ingredient creation" do
    # Recipe migrations seed ingredients. This change is rolled back with the test sandbox.
    Repo.update_all(
      from(i in CozyCheckout.Recipes.Ingredient, where: is_nil(i.archived_at)),
      set: [archived_at: DateTime.truncate(DateTime.utc_now(), :second)]
    )

    assert CozyCheckout.Recipes.list_ingredients() == []
    doc = price_import_fixture()
    {:ok, queued} = PriceImports.enqueue(doc.id, doc.revision)
    data = proposal(%{id: nil})
    [line] = data["lines"]

    incomplete =
      Map.merge(line, %{
        "source_name" => "Neznámá potravina",
        "quantity" => nil,
        "line_total" => nil
      })

    data = Map.put(data, "lines", [line, incomplete])

    Req.Test.expect(__MODULE__, fn conn ->
      {request, conn} = body(conn)
      [context | _] = hd(request["input"])["content"]
      assert Jason.decode!(context["text"])["catalog"] == []
      completed(conn, data)
    end)

    assert :ok = run(queued)
    saved = PriceImports.get!(doc.id)
    assert saved.state == "review"
    [retained, uncertain] = saved.draft["lines"]
    assert retained["ingredient_id"] == nil
    assert retained["source_name"] == "Smetana"
    assert retained["quantity"] == "500"
    assert retained["unit"] == "ml"
    assert retained["line_total"] == "79.80"
    refute retained["selected"]
    assert uncertain["source_name"] == "Neznámá potravina"
    assert uncertain["quantity"] == nil
    refute uncertain["selected"]
    assert Repo.aggregate(PriceObservation, :count) == 0
    assert CozyCheckout.Recipes.list_ingredients() == []
  end

  test "unknown and archived IDs, nulls, conflicts, uncertain lines and global coupon are never preselected" do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    other = ingredient_fixture(%{base_unit: "l"})

    {:ok, archived} =
      ingredient_fixture(%{base_unit: "l"}) |> CozyCheckout.Recipes.archive_ingredient()

    {:ok, _} = CozyCheckout.KitchenCosts.set_mapping("Test obchod", "Smetana", other.id, nil)

    for attrs <- [
          proposal(ingredient),
          proposal(ingredient, %{"discount_warning" => "Kupon na vše"}),
          proposal(ingredient, %{
            "lines" => [
              Map.put(hd(proposal(ingredient)["lines"]), "ingredient_id", Ecto.UUID.generate())
            ]
          }),
          proposal(archived),
          proposal(other, %{"lines" => [Map.put(hd(proposal(other)["lines"]), "quantity", nil)]}),
          proposal(other, %{
            "lines" => [Map.put(hd(proposal(other)["lines"]), "uncertainty", "Nečitelná sleva")]
          })
        ] do
      doc = price_import_fixture()
      {:ok, queued} = PriceImports.enqueue(doc.id, 1)
      Req.Test.expect(__MODULE__, &completed(&1, attrs))
      assert :ok = run(queued)
      refute hd(PriceImports.get!(doc.id).draft["lines"])["selected"]
    end

    assert Repo.aggregate(PriceObservation, :count) == 0
  end

  test "invalid numeric output and excess output become safe failures", %{cfg: cfg} do
    ingredient = ingredient_fixture(%{base_unit: "l"})
    line = hd(proposal(ingredient)["lines"])

    for invalid <- ["NaN", "-10", "1e100", 1.2, "9999999999999999999999999"] do
      Req.Test.expect(
        __MODULE__,
        &completed(&1, proposal(ingredient, %{"lines" => [Map.put(line, "quantity", invalid)]}))
      )

      assert {:error, _, _} =
               PriceExtractor.extract(PriceImports.original!(price_import_fixture().id), cfg)
    end

    Req.Test.expect(
      __MODULE__,
      &completed(&1, proposal(ingredient, %{"lines" => List.duplicate(line, 201)}))
    )

    assert {:error, _, _} =
             PriceExtractor.extract(PriceImports.original!(price_import_fixture().id), cfg)

    Req.Test.expect(__MODULE__, fn conn ->
      Req.Test.json(conn, %{
        "status" => "completed",
        "output" => [
          %{
            "type" => "message",
            "content" => [%{"type" => "output_text", "text" => String.duplicate("a", 200_001)}]
          }
        ]
      })
    end)

    assert {:error, _, _} =
             PriceExtractor.extract(PriceImports.original!(price_import_fixture().id), cfg)
  end

  test "v2 separates AI estimates from facts and ignores invalid optional conversions", %{
    cfg: cfg
  } do
    ingredient = ingredient_fixture(%{base_unit: "kg"})
    base = proposal(ingredient)

    line =
      hd(base["lines"])
      |> Map.merge(%{
        "unit" => "ks",
        "quantity" => "4",
        "package_count" => nil,
        "package_quantity" => nil,
        "package_unit" => nil
      })

    estimate = %{
      "kind" => "piece_weight",
      "factor" => "0.15",
      "origin" => "ai_estimate",
      "measurement" => "estimate",
      "explanation" => "Běžná cibule; velikost se liší",
      "evidence" => nil,
      "approval" => true
    }

    for suggestion <- [estimate, Map.put(estimate, "factor", "0"), nil] do
      data =
        Map.merge(base, %{
          "schema_version" => 2,
          "lines" => [Map.put(line, "conversion", suggestion)]
        })

      Req.Test.expect(__MODULE__, &completed(&1, data))

      assert {:ok, result, _} =
               PriceExtractor.extract(PriceImports.original!(price_import_fixture().id), cfg)

      assert hd(result["lines"])["quantity"] == "4"
      converted = PriceExtractor.conversion(hd(result["lines"])["conversion"])

      if suggestion == estimate do
        assert converted["measurement"] == "estimate"
        refute converted["approval"]
      else
        assert converted == nil
      end
    end

    assert :ok = PriceExtractor.validate(Map.put(base, "schema_version", 2))

    assert PriceExtractor.conversion(Map.put(estimate, "evidence", %{"invalid" => true}))[
             "evidence"
           ] == nil

    undocumented = Map.put(estimate, "origin", "document")
    assert PriceExtractor.conversion(undocumented)["origin"] == "ai_estimate"
    documented = Map.put(undocumented, "evidence", "Strana 1, řádek 2: 250 g/ks")
    assert PriceExtractor.conversion(documented)["origin"] == "document"
  end

  test "worker keeps cross-dimensional suggestions unselected and never accepts AI approval" do
    ingredient = ingredient_fixture(%{base_unit: "kg"})
    base = proposal(ingredient)

    line =
      hd(base["lines"])
      |> Map.merge(%{
        "quantity" => "4",
        "unit" => "ks",
        "package_count" => nil,
        "package_quantity" => nil,
        "package_unit" => nil,
        "conversion" => %{
          "kind" => "piece_weight",
          "factor" => "0.15",
          "origin" => "ai_estimate",
          "measurement" => "estimate",
          "explanation" => "Proměnlivá velikost kusu",
          "evidence" => nil,
          "approval" => true
        }
      })

    doc = price_import_fixture()
    {:ok, queued} = PriceImports.enqueue(doc.id, doc.revision)

    Req.Test.expect(
      __MODULE__,
      &completed(&1, Map.merge(base, %{"schema_version" => 2, "lines" => [line]}))
    )

    assert :ok = run(queued)
    saved = PriceImports.get!(doc.id)
    row = hd(saved.draft["lines"])
    assert row["conversion"]["origin"] == "ai_estimate"
    refute row["selected"]
    refute row["approval"]
    refute row["conversion"]["approval"]
    {:ok, approved} = PriceImports.approve_conversion(saved.id, saved.revision, row["id"])
    {:ok, again} = PriceImports.enqueue(approved.id, approved.revision)

    Req.Test.expect(
      __MODULE__,
      &completed(&1, Map.merge(base, %{"schema_version" => 2, "lines" => [line]}))
    )

    assert :ok = run(again)
    refute hd(PriceImports.get!(doc.id).draft["lines"])["approval"]
  end

  test "401, incomplete and refusal are terminal; 429, 5xx and transport timeout retry", %{
    cfg: cfg
  } do
    source = PriceImports.original!(price_import_fixture().id)

    for status <- [401, 400] do
      Req.Test.expect(__MODULE__, &Plug.Conn.send_resp(&1, status, "secret provider detail"))
      assert {:error, message, _} = PriceExtractor.extract(source, cfg)
      refute message =~ "secret"
    end

    for status <- [429, 500, 503] do
      Req.Test.expect(__MODULE__, &Plug.Conn.send_resp(&1, status, ""))
      assert {:retry, _, _} = PriceExtractor.extract(source, cfg)
    end

    Req.Test.expect(__MODULE__, &Req.Test.transport_error(&1, :timeout))
    assert {:retry, _, _} = PriceExtractor.extract(source, cfg)
    Req.Test.expect(__MODULE__, &Req.Test.json(&1, %{"status" => "incomplete", "output" => []}))
    assert {:error, _, _} = PriceExtractor.extract(source, cfg)

    Req.Test.expect(
      __MODULE__,
      &Req.Test.json(&1, %{
        "status" => "completed",
        "output" => [
          %{"type" => "message", "content" => [%{"type" => "refusal", "refusal" => "No"}]}
        ]
      })
    )

    assert {:error, _, _} = PriceExtractor.extract(source, cfg)
  end

  test "retries are bounded and old runs cannot overwrite manual changes or newer runs" do
    doc = price_import_fixture()
    {:ok, queued} = PriceImports.enqueue(doc.id, 1)
    assert {:error, :not_editable} = PriceImports.save(doc.id, queued.revision, price_draft([]))
    Req.Test.expect(__MODULE__, &Plug.Conn.send_resp(&1, 429, ""))
    assert {:error, _} = run(queued)
    assert PriceImports.get!(doc.id).state == "processing"
    Req.Test.expect(__MODULE__, &Plug.Conn.send_resp(&1, 503, ""))
    assert {:cancel, _} = run(queued, 3)
    failed = PriceImports.get!(doc.id)
    assert failed.state == "failed"
    assert failed.metadata["attempts"] == 3
    {:ok, edited} = PriceImports.save(doc.id, failed.revision, price_draft([]))

    assert {:error, :stale_run} =
             PriceImports.finish(doc.id, queued.run_id, queued.revision, {:error, "late", %{}})

    {:ok, newer} = PriceImports.enqueue(doc.id, edited.revision)
    assert :ok = run(queued)
    assert PriceImports.get!(doc.id).run_id == newer.run_id
  end

  test "cancelled, exhausted and orphaned jobs recover to an editable failed draft" do
    for state <- ["discarded", "cancelled", "completed", "executing"] do
      doc = price_import_fixture()
      {:ok, queued} = PriceImports.enqueue(doc.id, 1)
      job = Repo.get!(Oban.Job, queued.job_id)

      Repo.update!(
        Ecto.Changeset.change(job,
          state: state,
          attempted_at: DateTime.add(DateTime.utc_now(), -700, :second)
        )
      )

      assert {:ok, recovered} = PriceImports.reconcile(doc.id)
      assert recovered.state == "failed"
      assert recovered.revision > queued.revision
      assert {:ok, _} = PriceImports.save(doc.id, recovered.revision, price_draft([]))
    end
  end

  test "AI can be disabled independently; existing confirmed prices and manual drafts remain usable" do
    Application.put_env(:cozy_checkout, :kitchen_price_imports, enabled: false)
    ingredient = ingredient_fixture(%{base_unit: "l"})
    doc = confirm_price(ingredient)

    assert CozyCheckout.KitchenCosts.price_for(ingredient.id, ~D[2026-11-30]).source ==
             "weighted_average"

    assert Repo.get!(PriceImport, doc.id).state == "confirmed"
    draft = price_import_fixture()
    assert {:error, _} = PriceImports.enqueue(draft.id, 1)
    assert {:ok, _} = PriceImports.save(draft.id, 1, price_draft([]))
  end
end
