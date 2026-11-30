defmodule CozyCheckout.KitchenCosts.PriceImportReconcileWorker do
  use Oban.Worker, queue: :kitchen_prices, max_attempts: 1
  import Ecto.Query
  alias CozyCheckout.{Repo, KitchenCosts.PriceImport, KitchenCosts.PriceImports}
  @impl Oban.Worker
  def perform(_) do
    Repo.all(from p in PriceImport, where: p.state in ["queued", "processing"], select: p.id)
    |> Enum.each(&PriceImports.reconcile/1)

    :ok
  end
end
