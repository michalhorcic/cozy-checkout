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
        result =
          if AI.enabled?(), do: AI.generate(run), else: {:error, "AI není nakonfigurována."}

        Repo.transaction(fn ->
          current = Repo.one!(from r in AIRun, where: r.id == ^id, lock: "FOR UPDATE")

          if current.status == "running" do
            recipe = Recipes.get_recipe!(run.recipe_id)

            attrs =
              case result do
                {:ok, document, usage} ->
                  %{
                    result: document,
                    metadata: Map.put(run.metadata, "usage", usage),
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

        :ok

      _ ->
        :ok
    end
  end
end
