defmodule CozyCheckout.Repo.Migrations.AddSentCopyWorkflow do
  use Ecto.Migration

  def change do
    alter table(:correspondence_outbox) do
      # Old accepted replies are not written remotely without an explicit request.
      add :sent_copy_mode, :text, null: false, default: "server"
      add :sent_copy_state, :text, null: false, default: "pending"
      add :sent_copy_attempt, :integer, null: false, default: 1
      add :sent_copy_uncertain, :boolean, null: false, default: false
      add :sent_copy_host, :text
      add :sent_copy_folder, :text
      add :sent_copy_append_at, :utc_datetime_usec
      add :sent_copy_started_at, :utc_datetime_usec
      add :sent_copy_checked_at, :utc_datetime_usec
      add :sent_copy_saved_at, :utc_datetime_usec
      add :sent_copy_error, :text
      add :sent_copy_uid_validity, :bigint
      add :sent_copy_uid, :bigint
    end

    create index(:correspondence_outbox, [:sent_message_id, :inserted_at])
    create index(:correspondence_outbox, [:sent_copy_mode, :sent_copy_state, :state])

    create constraint(:correspondence_outbox, :valid_sent_copy_mode,
             check: "sent_copy_mode IN ('imap', 'server')"
           )

    create constraint(:correspondence_outbox, :valid_sent_copy_state,
             check:
               "sent_copy_state IN ('pending', 'checking', 'appending', 'stored', 'failed', 'unknown')"
           )

    create constraint(:correspondence_outbox, :positive_sent_copy_attempt,
             check: "sent_copy_attempt > 0"
           )

    execute(
      "UPDATE correspondence_outbox SET sent_copy_state = 'stored', sent_copy_saved_at = copy_seen_at WHERE copy_seen_at IS NOT NULL",
      "SELECT 1"
    )
  end
end
