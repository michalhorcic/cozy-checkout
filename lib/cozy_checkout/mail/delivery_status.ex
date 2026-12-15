defmodule CozyCheckout.Mail.DeliveryStatus do
  @moduledoc "Mirrors SMTP results into their originating billing and guest email histories."
  import Ecto.Query
  alias CozyCheckout.Repo
  alias CozyCheckout.Correspondence.Outgoing

  def sync!(outgoing) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    completed_at =
      if outgoing.state in ["accepted", "failed", "unknown"],
        do: DateTime.truncate(outgoing.finished_at || now, :second)

    accepted_at = if outgoing.state == "accepted", do: completed_at

    if outgoing.billing_delivery_id do
      Repo.update_all(
        from(d in CozyCheckout.Billing.Delivery, where: d.id == ^outgoing.billing_delivery_id),
        set: [
          state: outgoing.state,
          attempts: outgoing.attempt,
          error: outgoing.error_category,
          accepted_at: accepted_at,
          updated_at: now
        ]
      )
    end

    if outgoing.guest_delivery_id do
      Repo.update_all(
        from(d in CozyCheckout.GuestEmails.Delivery, where: d.id == ^outgoing.guest_delivery_id),
        set: [
          state: outgoing.state,
          attempt_count: outgoing.attempt,
          completed_at: completed_at,
          last_error: outgoing.error_category,
          accepted_at: accepted_at,
          updated_at: now
        ]
      )
    end

    outgoing
  end

  # A single update per origin repairs interrupted attempts without per-message queries.
  def reconcile! do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Repo.update_all(
      from(d in CozyCheckout.Billing.Delivery,
        join: o in Outgoing,
        on: o.billing_delivery_id == d.id,
        where: o.state == "unknown" and d.state != "unknown"
      ),
      set: [state: "unknown", error: "worker_interrupted", updated_at: now]
    )

    Repo.update_all(
      from(d in CozyCheckout.GuestEmails.Delivery,
        join: o in Outgoing,
        on: o.guest_delivery_id == d.id,
        where: o.state == "unknown" and d.state != "unknown"
      ),
      set: [state: "unknown", last_error: "worker_interrupted", updated_at: now]
    )
  end
end
