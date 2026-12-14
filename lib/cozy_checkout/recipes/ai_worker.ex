defmodule CozyCheckout.Recipes.AIWorker do
  use Oban.Worker, queue: :recipe_ai, max_attempts: 1
  import Ecto.Query
  import Ecto.Changeset
  alias CozyCheckout.{Repo, Recipes}
  alias CozyCheckout.Recipes.{AI, AIRun}
  @impl Oban.Worker
  def timeout(_), do: 90_000
  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"id" => id}}) do
    claimed =
      Repo.transaction(fn ->
        run = Repo.one!(from r in AIRun, where: r.id == ^id, lock: "FOR UPDATE")
        if run.status != "queued", do: Repo.rollback(:already_claimed)
        run |> change(status: "running") |> Repo.update!()
      end)

    case claimed do
      {:ok, run} ->
        notify(run)

        {prepared, result} =
          if AI.enabled?() do
            case AI.prepare_source(run) do
              {:ok, prepared} ->
                {count, _} =
                  Repo.update_all(
                    from(r in AIRun, where: r.id == ^run.id and r.status == "running"),
                    set: [input: prepared.input, metadata: prepared.metadata]
                  )

                result =
                  if count == 1,
                    do: AI.generate(prepared),
                    else: {:error, "Běh již není aktivní."}

                {prepared, result}

              {:error, error} ->
                {run, {:error, error}}
            end
          else
            {run, {:error, "AI není nakonfigurována."}}
          end

        Repo.transaction(fn ->
          current = Repo.one!(from r in AIRun, where: r.id == ^id, lock: "FOR UPDATE")

          if current.status == "running" do
            recipe = Recipes.get_recipe!(run.recipe_id)

            attrs =
              case result do
                {:ok, document, usage} ->
                  %{
                    result: document,
                    metadata: Map.put(prepared.metadata, "usage", usage),
                    status:
                      if(recipe.lock_version == run.input["recipe_revision"],
                        do: "ready",
                        else: "stale"
                      )
                  }

                {:error, error} ->
                  %{status: "failed", error: error}
              end

            current |> change(attrs) |> Repo.update!()
          end
        end)

        notify(run)
        :ok

      _ ->
        :ok
    end
  end

  defp notify(run) do
    Phoenix.PubSub.broadcast(
      CozyCheckout.PubSub,
      "recipe-ai:#{run.recipe_id}",
      {:recipe_ai_changed, run.recipe_id}
    )
  end
end
