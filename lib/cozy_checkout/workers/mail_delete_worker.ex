defmodule CozyCheckout.Workers.MailDeleteWorker do
  use Oban.Worker,
    queue: :mailbox_deletions,
    max_attempts: 5,
    unique: [
      period: :infinity,
      states: [:available, :scheduled, :retryable],
      keys: [:deletion_id]
    ]

  @impl Oban.Worker
  def timeout(_), do: :timer.minutes(2)
  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"deletion_id" => id}}) do
    case CozyCheckout.Correspondence.Deletions.run(id) do
      {:ok, :done} -> :ok
      {:ok, :ok} -> :ok
      _ -> {:error, :remote_deletion_failed}
    end
  end
end
