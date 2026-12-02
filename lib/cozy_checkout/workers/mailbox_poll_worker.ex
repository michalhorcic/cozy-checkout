defmodule CozyCheckout.Workers.MailboxPollWorker do
  @moduledoc "Schedules independent folder jobs without blocking other folders on retries."
  use Oban.Worker, queue: :mailbox_sync, max_attempts: 3, unique: [period: 240]

  @impl Oban.Worker
  def perform(_job) do
    CozyCheckout.Correspondence.Sync.enqueue()
    :ok
  end
end
