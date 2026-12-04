defmodule CozyCheckout.Workers.ReplySentCopyWorker do
  use Oban.Worker,
    queue: :mailbox_replies,
    max_attempts: 5,
    unique: [
      period: :infinity,
      states: [:available, :scheduled, :executing, :retryable],
      keys: [:outbox_id, :copy_attempt]
    ]

  alias CozyCheckout.Correspondence.SentCopies
  @impl Oban.Worker
  def timeout(_), do: :timer.minutes(2)

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"outbox_id" => id, "copy_attempt" => attempt}}) do
    case SentCopies.claim(id, attempt) do
      {:ok, :skip} ->
        :ok

      {:ok, {outgoing, opts}} ->
        result =
          try do
            copy(outgoing, opts)
          rescue
            _ -> {:error, :sent_copy_interrupted}
          catch
            _, _ -> {:error, :sent_copy_interrupted}
          end

        case SentCopies.finish(id, attempt, result) do
          {:ok, _} -> :ok
          {:error, _} -> {:error, :sent_copy_result_not_saved}
        end

      {:error, _} ->
        {:error, :sent_copy_claim_failed}
    end
  end

  defp copy(outgoing, opts) do
    adapter = SentCopies.adapter()

    with {:ok, client} <- adapter.open(opts, outgoing.sent_copy_folder) do
      try do
        case adapter.find_sent_copy(client, outgoing) do
          {:found, entry} ->
            {:found, entry, client.uid_validity}

          :absent when outgoing.sent_copy_uncertain ->
            :absent

          :absent ->
            with {:ok, raw} <- CozyCheckout.Correspondence.Outbox.load_raw(outgoing) do
              case SentCopies.prepare_append(outgoing.id, outgoing.sent_copy_attempt) do
                {:ok, :ready} ->
                  adapter.append_sent(
                    client,
                    outgoing.sent_copy_folder,
                    raw,
                    outgoing.finished_at || outgoing.inserted_at
                  )

                _ ->
                  :skip
              end
            end

          error ->
            error
        end
      after
        adapter.close(client)
      end
    end
  end
end
