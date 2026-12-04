defmodule CozyCheckout.Workers.ReplyReconcileWorker do
  use Oban.Worker,
    queue: :mailbox_replies,
    max_attempts: 3,
    unique: [period: 55, states: [:available, :scheduled, :executing, :retryable]]

  @impl Oban.Worker
  def perform(_) do
    case CozyCheckout.Correspondence.Outbox.reconcile() do
      {:ok, _} ->
        CozyCheckout.Correspondence.ManagedObjects.reconcile()
        :ok

      {:error, _} ->
        {:error, :reply_reconciliation_failed}
    end
  end
end
