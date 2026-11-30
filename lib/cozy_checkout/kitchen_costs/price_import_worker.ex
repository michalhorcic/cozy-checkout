defmodule CozyCheckout.KitchenCosts.PriceImportWorker do
  use Oban.Worker, queue: :kitchen_prices, max_attempts: 3
  alias CozyCheckout.KitchenCosts.{PriceImports, PriceExtractor}

  @impl Oban.Worker
  def timeout(_), do: :timer.minutes(4)

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"id" => id, "run_id" => run, "revision" => revision}} = job) do
    case PriceImports.claim(id, run, revision, job.attempt) do
      {:ok, doc} ->
        cfg = Keyword.put(PriceImports.config(), :openai_model, doc.metadata["model"])

        if PriceImports.configured?() do
          case PriceExtractor.extract(PriceImports.original!(id), cfg) do
            {:retry, message, metadata} when job.attempt < job.max_attempts ->
              PriceImports.record_retry(id, run, revision, message, metadata)
              {:error, message}

            {:retry, message, metadata} ->
              PriceImports.finish(id, run, revision, {:error, message, metadata})
              {:cancel, message}

            result ->
              PriceImports.finish(id, run, revision, result)
              :ok
          end
        else
          PriceImports.finish(
            id,
            run,
            revision,
            {:error, "AI je vypnutá nebo chybí konfigurace.", %{}}
          )

          {:cancel, :disabled}
        end

      {:error, :stale_run} ->
        :ok
    end
  end
end
