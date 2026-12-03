defmodule CozyCheckout.Repo.Migrations.AddCorrespondenceOutbox do
  use Ecto.Migration

  def change do
    create table(:correspondence_outbox, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :draft_id, references(:correspondence_drafts, type: :uuid, on_delete: :nilify_all)

      add :source_message_id,
          references(:correspondence_messages, type: :uuid, on_delete: :restrict), null: false

      add :sent_message_id,
          references(:correspondence_messages, type: :uuid, on_delete: :restrict)

      add :booking_id, references(:bookings, type: :uuid, on_delete: :restrict)
      add :account, :text, null: false
      add :from_address, :text, null: false
      add :to_addresses, {:array, :text}, null: false
      add :cc_addresses, {:array, :text}, null: false, default: []
      add :subject, :text, null: false
      add :body, :text, null: false
      add :raw, :text, null: false
      add :message_id_header, :text, null: false
      add :content_fingerprint, :text, null: false
      add :state, :text, null: false, default: "queued"
      add :attempt, :integer, null: false, default: 1
      add :error_category, :text
      add :result_source, :text
      add :started_at, :utc_datetime_usec
      add :finished_at, :utc_datetime_usec
      add :copy_seen_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:correspondence_outbox, [:draft_id])
    create unique_index(:correspondence_outbox, [:message_id_header])
    create index(:correspondence_outbox, [:source_message_id, :inserted_at])
    create index(:correspondence_outbox, [:state, :started_at])

    create constraint(:correspondence_outbox, :valid_reply_state,
             check: "state IN ('queued', 'sending', 'accepted', 'failed', 'unknown')"
           )

    create constraint(:correspondence_outbox, :positive_reply_attempt, check: "attempt > 0")
  end
end
