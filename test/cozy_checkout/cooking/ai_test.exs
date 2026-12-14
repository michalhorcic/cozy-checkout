defmodule CozyCheckout.Cooking.AITest do
  use CozyCheckout.DataCase, async: false
  use Oban.Testing, repo: CozyCheckout.Repo
  import CozyCheckout.RecipeFixtures
  alias CozyCheckout.{Recipes, Repo}
  alias CozyCheckout.Recipes.{AI, AIRun, AIWorker, Procedure}

  setup do
    previous = Application.get_env(:cozy_checkout, :recipe_ai)

    Application.put_env(:cozy_checkout, :recipe_ai,
      enabled: true,
      api_key: "mock",
      model: "mock",
      daily_runs: 20,
      max_pending: 3,
      req_options: [plug: {Req.Test, __MODULE__}]
    )

    on_exit(fn ->
      if previous,
        do: Application.put_env(:cozy_checkout, :recipe_ai, previous),
        else: Application.delete_env(:cozy_checkout, :recipe_ai)
    end)

    :ok
  end

  defp output(doc) do
    %{
      "status" => "completed",
      "usage" => %{"output_tokens" => 100},
      "output" => [
        %{
          "type" => "message",
          "content" => [%{"type" => "output_text", "text" => Jason.encode!(doc)}]
        }
      ]
    }
  end

  defp doc do
    step =
      Map.merge(Procedure.step(), %{
        "title" => "Návrh",
        "instruction" => "Zkontrolovat",
        "origin" => "ai"
      })

    Map.put(Procedure.empty(), "steps", [step])
  end

  test "deduplicates requests, keeps drafts separate and requires review before adoption" do
    r = recipe_fixture()

    Req.Test.stub(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      request = Jason.decode!(body)
      assert request["store"] == false
      refute body =~ "guest_id"
      Req.Test.json(conn, output(doc()))
    end)

    assert {:ok, run} = AI.enqueue(r, nil, "missing", "Sporák")
    assert {:ok, same} = AI.enqueue(r, nil, "missing", "Sporák")
    assert same.id == run.id
    assert :ok = perform_job(AIWorker, %{id: run.id})
    run = Repo.get!(AIRun, run.id)
    assert run.status == "ready"
    assert Recipes.procedures(Recipes.get_recipe!(r.id)).methods == []
    assert {:ok, method} = AI.accept(run, r, nil, run.result, "Sporák")
    assert method.status == "reviewed"
    assert Repo.get!(AIRun, run.id).status == "accepted"
    assert {:error, :stale} = AI.accept(run, r, nil, run.result, "Sporák")
    assert Recipes.get_recipe!(r.id).lines == r.lines
  end

  test "a source edit during generation makes a proposal stale" do
    r = recipe_fixture()
    Req.Test.stub(__MODULE__, &Req.Test.json(&1, output(doc())))
    {:ok, run} = AI.enqueue(r, nil, "missing", "")
    {:ok, _} = Recipes.update_recipe(r, %{notes: "Ruční úprava"})
    assert :ok = perform_job(AIWorker, %{id: run.id})
    assert Repo.get!(AIRun, run.id).status == "stale"
    assert Recipes.get_recipe!(r.id).notes == "Ruční úprava"
  end

  test "refusal, invalid references, 429, 5xx and timeout cannot change a procedure" do
    r = recipe_fixture()

    invalid =
      put_in(doc(), ["steps", Access.at(0), "uses"], [
        %{"line_id" => Ecto.UUID.generate(), "share" => "1", "preparation" => ""}
      ])

    responses = [
      fn conn ->
        Req.Test.json(conn, %{
          "status" => "completed",
          "output" => [
            %{"type" => "message", "content" => [%{"type" => "refusal", "refusal" => "no"}]}
          ]
        })
      end,
      fn conn -> Req.Test.json(conn, output(invalid)) end,
      fn conn -> Plug.Conn.send_resp(conn, 429, "limited") end,
      fn conn -> Plug.Conn.send_resp(conn, 503, "unavailable") end,
      fn conn -> Req.Test.transport_error(conn, :timeout) end
    ]

    for {response, index} <- Enum.with_index(responses) do
      # Raise only the pending limit, never allow a real external call.
      Req.Test.stub(__MODULE__, response)
      {:ok, run} = AI.enqueue(r, nil, "missing", "pokus #{index}")
      assert :ok = perform_job(AIWorker, %{id: run.id})
      assert Repo.get!(AIRun, run.id).status == "failed"
      assert Recipes.procedures(Recipes.get_recipe!(r.id)).methods == []
    end
  end

  test "limits reject oversized input, concurrency and daily requests" do
    r = recipe_fixture()
    assert {:error, :input_limit} = AI.enqueue(r, nil, "missing", String.duplicate("x", 2001))
    cfg = AI.config()
    Application.put_env(:cozy_checkout, :recipe_ai, Keyword.put(cfg, :max_pending, 1))
    assert {:ok, _} = AI.enqueue(r, nil, "missing", "a")
    assert {:error, :limit} = AI.enqueue(r, nil, "missing", "b")
    Application.put_env(:cozy_checkout, :recipe_ai, Keyword.put(cfg, :daily_runs, 1))
    assert {:error, :limit} = AI.enqueue(r, nil, "missing", "c")
  end
end
