defmodule CozyCheckout.ProductImages.Worker do
  use Oban.Worker,
    queue: :product_images,
    max_attempts: 3,
    unique: [
      period: 600,
      fields: [:args],
      states: [:available, :scheduled, :executing, :retryable]
    ]

  alias CozyCheckout.ProductImages

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"generation_id" => id}}) do
    case ProductImages.reserve(id) do
      {:ok, :skip} ->
        :ok

      {:ok, run} ->
        # A committed reservation precedes the only POST. Crashes are reconciled, never resubmitted.
        try do
          case ProductImages.Client.generate(run) do
            {:ok, bytes} ->
              case ProductImages.complete(run, bytes) do
                {:error, _} ->
                  ProductImages.fail(
                    id,
                    "needs_attention",
                    "Výsledek nebyl uložen; požadavek mohl být zpoplatněn."
                  )

                result ->
                  result
              end

            {:error, state, message} ->
              ProductImages.fail(id, Atom.to_string(state), message)
          end

          :ok
        rescue
          _ ->
            ProductImages.fail(
              id,
              "needs_attention",
              "Výsledek nebyl uložen. Požadavek mohl být zpoplatněn; zkontrolujte jej před ručním opakováním."
            )

            :ok
        end

      {:error, _} = error ->
        error
    end
  end
end

defmodule CozyCheckout.ProductImages.ReconcileWorker do
  use Oban.Worker, queue: :product_images, max_attempts: 1
  @impl Oban.Worker
  def perform(_job), do: CozyCheckout.ProductImages.reconcile()
end
