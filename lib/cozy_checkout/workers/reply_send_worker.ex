defmodule CozyCheckout.Workers.ReplySendWorker do
  use Oban.Worker, queue: :mailbox_replies, max_attempts: 5
  alias CozyCheckout.Correspondence.{Outbox, ReplyConfig}

  @impl Oban.Worker
  def timeout(_), do: :timer.minutes(2)

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"outbox_id" => id, "attempt" => attempt}}) do
    case Outbox.claim(id, attempt) do
      {:ok, :skip} ->
        :ok

      {:ok, {outgoing, config}} ->
        result =
          try do
            ReplyConfig.adapter().deliver(outgoing, config)
          rescue
            _ -> {:unknown, "transport_exception"}
          catch
            _, _ -> {:unknown, "transport_interrupted"}
          end

        case Outbox.finish(id, attempt, result) do
          {:ok, _} -> :ok
          {:error, _} -> {:error, :reply_result_not_saved}
        end

      {:error, _} ->
        {:error, :reply_claim_failed}
    end
  end
end
