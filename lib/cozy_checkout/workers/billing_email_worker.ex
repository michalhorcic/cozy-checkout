defmodule CozyCheckout.Workers.BillingEmailWorker do
  use Oban.Worker, queue: :billing, max_attempts: 5
  import Ecto.Query
  import Swoosh.Email, except: [from: 2]
  alias CozyCheckout.{Billing, Repo, Mailer}
  alias CozyCheckout.Billing.Delivery

  def perform(job) do
    if Mailer.smtp?(), do: perform_smtp(job), else: perform_provider(job)
  end

  defp perform_smtp(%Oban.Job{args: %{"delivery_id" => id}, attempt: attempt} = job) do
    row = Repo.get!(Delivery, id)

    cond do
      row.state == "accepted" ->
        :ok

      row.state == "unknown" ->
        {:discard, "Nejasný výsledek; ověřte historii komunikace"}

      true ->
        with {:ok, document} <- Billing.ensure_pdf(row.document_id) do
          email =
            new()
            |> Swoosh.Email.from(Application.fetch_env!(:cozy_checkout, :email_from_address))
            |> to(row.recipient)
            |> subject(row.subject)
            |> text_body(row.body)
            |> html_body(Billing.Email.html_body(row.body))
            |> attachment(
              Swoosh.Attachment.new({:data, document.pdf},
                filename: "#{document.number}.pdf",
                content_type: "application/pdf"
              )
            )
            |> put_private(:booking_id, document.booking_id)
            |> put_private(:billing_delivery_id, row.id)
            |> put_private(:sent_at, row.inserted_at)
            |> put_provider_option(:idempotency_key, "billing-#{row.id}")

          case Mailer.deliver(email) do
            {:ok, _} ->
              :ok

            {:error, {:smtp_terminal, "sending"}} ->
              :ok

            {:error, {:smtp_terminal, state}} ->
              {:discard, "SMTP: #{state}; ověřte historii komunikace"}

            {:error, reason} ->
              preparation_failed(row, job, reason)
          end
        else
          {:error, reason} -> preparation_failed(row, job, reason)
        end
        |> tap(fn _ ->
          Repo.update_all(from(d in Delivery, where: d.id == ^id), set: [attempts: attempt])
        end)
    end
  end

  defp preparation_failed(row, job, reason) do
    # No SMTP claim has happened; preparing the immutable source can safely retry.
    Repo.update_all(
      from(d in Delivery, where: d.id == ^row.id and d.state in ["queued", "retrying"]),
      set: [
        state: if(job.attempt >= job.max_attempts, do: "failed", else: "retrying"),
        error: inspect(reason)
      ]
    )

    {:error, inspect(reason)}
  end

  defp perform_provider(%Oban.Job{
         args: %{"delivery_id" => id},
         attempt: attempt,
         max_attempts: max
       }) do
    delivery = Repo.get!(Delivery, id)

    with {:ok, document} <- Billing.ensure_pdf(delivery.document_id) do
      result =
        Repo.transaction(fn ->
          row = Repo.one!(from d in Delivery, where: d.id == ^id, lock: "FOR UPDATE")

          if row.state == "accepted" do
            :ok
          else
            email =
              new()
              |> Swoosh.Email.from(Application.fetch_env!(:cozy_checkout, :email_from_address))
              |> reply_to(Application.fetch_env!(:cozy_checkout, :email_from_address))
              |> to(row.recipient)
              |> subject(row.subject)
              |> text_body(row.body)
              |> html_body(Billing.Email.html_body(row.body))
              |> attachment(
                Swoosh.Attachment.new({:data, document.pdf},
                  filename: "#{document.number}.pdf",
                  content_type: "application/pdf"
                )
              )
              |> put_provider_option(:idempotency_key, "billing-#{row.id}")

            case Mailer.deliver(email) do
              {:ok, _} ->
                row
                |> Ecto.Changeset.change(
                  state: "accepted",
                  attempts: attempt,
                  error: nil,
                  accepted_at: DateTime.utc_now() |> DateTime.truncate(:second)
                )
                |> Repo.update!()

                :ok

              {:error, reason} ->
                row
                |> Ecto.Changeset.change(
                  state: if(attempt >= max, do: "failed", else: "retrying"),
                  attempts: attempt,
                  error: inspect(reason)
                )
                |> Repo.update!()

                {:error, inspect(reason)}
            end
          end
        end)

      case result do
        {:ok, value} -> value
        {:error, reason} -> {:error, inspect(reason)}
      end
    else
      {:error, reason} ->
        delivery
        |> Ecto.Changeset.change(
          state: if(attempt >= max, do: "failed", else: "retrying"),
          attempts: attempt,
          error: inspect(reason)
        )
        |> Repo.update!()

        {:error, inspect(reason)}
    end
  end
end
