defmodule CozyCheckout.Repo.Migrations.LinkSmtpDeliveryOrigins do
  use Ecto.Migration

  def change do
    alter table(:correspondence_outbox) do
      add :billing_delivery_id, references(:billing_deliveries, type: :uuid, on_delete: :restrict)

      add :guest_delivery_id,
          references(:guest_email_deliveries, type: :uuid, on_delete: :restrict)
    end

    create unique_index(:correspondence_outbox, [:billing_delivery_id])
    create unique_index(:correspondence_outbox, [:guest_delivery_id])

    # Old provider attempts may have been accepted before the result was persisted.
    # Never turn an ambiguous Resend retry into a fresh SMTP delivery on rollout.
    execute(
      """
      UPDATE billing_deliveries
      SET state = 'unknown', error = 'legacy_transport_unknown'
      WHERE state IN ('sending', 'retrying')
      """,
      "SELECT 1"
    )

    execute(
      """
      UPDATE guest_email_deliveries
      SET state = 'unknown', last_error = 'legacy_transport_unknown'
      WHERE state IN ('sending', 'retrying')
      """,
      "SELECT 1"
    )
  end
end
