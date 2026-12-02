defmodule CozyCheckout.Workers.MailboxSyncWorker do
  use Oban.Worker,
    queue: :mailbox_sync,
    max_attempts: 5,
    unique: [
      period: :infinity,
      states: [:available, :scheduled, :executing, :retryable],
      keys: [:account, :folder, :retry_id, :backfill_headers]
    ]

  alias CozyCheckout.Correspondence.{Config, Sync}

  @impl Oban.Worker
  def timeout(_job), do: :timer.minutes(2)

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    case Config.get() do
      :disabled ->
        :ok

      {:ok, opts} ->
        direction =
          Config.folders(opts)
          |> Enum.find_value(fn {folder, direction} ->
            if folder == args["folder"], do: direction
          end)

        if args["account"] == opts[:account] and direction do
          case Sync.run(
                 opts,
                 args["folder"],
                 direction,
                 if(args["backfill_headers"], do: :backfill_headers, else: args["retry_id"])
               ) do
            {:ok, :more} -> {:snooze, 1}
            {:ok, :busy} -> {:snooze, 10}
            {:ok, :done} -> :ok
            {:error, _} -> {:error, :mailbox_sync_failed}
          end
        else
          {:discard, :mailbox_not_configured}
        end
    end
  end
end
