defmodule CozyCheckout.Workers.BookingEmailWorker do
  @moduledoc """
  Delivers one guest email and retries transient provider failures.
  """

  use Oban.Worker, queue: :booking_emails, max_attempts: 5

  import Swoosh.Email

  alias CozyCheckout.GuestEmails
  alias CozyCheckout.GuestEmails.TemplateCatalog
  alias CozyCheckout.Mailer

  require Logger

  @impl Oban.Worker
  def perform(%Oban.Job{args: args} = job) do
    delivery =
      if args["delivery_id"], do: CozyCheckout.Repo.get(GuestEmails.Delivery, args["delivery_id"])

    cond do
      (Mailer.smtp?() and delivery) && delivery.state == "accepted" ->
        :ok

      (Mailer.smtp?() and delivery) && delivery.state == "unknown" ->
        {:discard, :smtp_result_unknown}

      true ->
        perform_delivery(job)
    end
  end

  defp perform_delivery(%Oban.Job{args: args, id: job_id} = job) do
    delivery_id = args["delivery_id"]
    :ok = GuestEmails.mark_sending(delivery_id, job.attempt)

    case deliver_job(job_id, args) do
      {:smtp_terminal, "sending"} ->
        :ok

      {:smtp_terminal, "unknown"} ->
        :ok = GuestEmails.mark_unknown(delivery_id)
        {:discard, :smtp_result_unknown}

      {:smtp_terminal, state} ->
        :ok = GuestEmails.mark_failed(delivery_id, state)
        {:discard, :smtp_rejected}

      :ok ->
        :ok = GuestEmails.mark_accepted(delivery_id)
        :ok

      {:discard, reason} ->
        :ok = GuestEmails.mark_failed(delivery_id, reason)
        {:discard, reason}

      {:error, reason} ->
        if job.attempt >= job.max_attempts do
          :ok = GuestEmails.mark_failed(delivery_id, reason)
        else
          :ok = GuestEmails.mark_retrying(delivery_id, reason)
        end

        {:error, reason}
    end
  end

  defp deliver_job(job_id, args) do
    with true <- GuestEmails.configured?(),
         {:ok, content} <- content_for_delivery(args),
         {:ok, _response} <-
           deliver(
             job_id,
             args,
             args["recipient_email"],
             args["subject"],
             content.html,
             content.text
           ) do
      :ok
    else
      false ->
        reason = if Mailer.smtp?(), do: :smtp_not_configured, else: :resend_api_key_not_configured
        {:discard, reason}

      {:error, {:smtp_terminal, state}} ->
        {:smtp_terminal, state}

      {:error, {:template_read_failed, template_id, reason}} ->
        Logger.error(
          "Booking email #{job_id} could not load template #{template_id}: #{inspect(reason)}"
        )

        {:discard, {:template_read_failed, template_id}}

      {:error, :empty_body} ->
        Logger.error("Booking email #{job_id} has an empty custom message")
        {:discard, :empty_body}

      {:error, {status, _provider_error} = reason} when status in 400..499 and status != 429 ->
        Logger.error("Resend rejected booking email #{job_id} with HTTP #{status}")
        {:discard, reason}

      {:error, reason} ->
        Logger.warning("Booking email #{job_id} failed and will be retried: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp content_for_delivery(%{"html_body" => html, "text_body" => text}) do
    {:ok, %{html: html, text: text}}
  end

  defp content_for_delivery(%{"template_id" => template_id}) do
    TemplateCatalog.render(template_id)
  end

  defp content_for_delivery(%{"content_mode" => "custom", "custom_body" => body}) do
    TemplateCatalog.render_custom(body)
  end

  defp content_for_delivery(_args), do: {:error, :missing_email_content}

  defp deliver(job_id, args, recipient_email, subject, html, text) do
    identity = if Mailer.smtp?(), do: args["delivery_id"] || job_id, else: job_id

    email =
      new()
      |> from(Application.fetch_env!(:cozy_checkout, :email_from_address))
      |> reply_to(Application.fetch_env!(:cozy_checkout, :email_from_address))
      |> to(recipient_email)
      |> subject(subject)
      |> html_body(html)
      |> maybe_text_body(text)
      |> put_private(:booking_id, args["booking_id"])
      |> put_private(:guest_delivery_id, args["delivery_id"])
      |> put_private(:sent_at, delivery_date(args["delivery_id"]))
      |> put_provider_option(:idempotency_key, "booking-email-#{identity}")

    Mailer.deliver(email)
  end

  defp delivery_date(nil), do: nil

  defp delivery_date(id),
    do: CozyCheckout.Repo.get!(CozyCheckout.GuestEmails.Delivery, id).inserted_at

  defp maybe_text_body(email, text) when is_binary(text), do: text_body(email, text)
  defp maybe_text_body(email, _text), do: email
end
