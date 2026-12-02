defmodule CozyCheckout.Repo.Migrations.AddMailboxSync do
  use Ecto.Migration

  def change do
    alter table(:correspondence_messages) do
      add :message_id_header, :text
      add :content_fingerprint, :string
    end

    create unique_index(:correspondence_messages, [:content_fingerprint])

    create table(:correspondence_mailboxes, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :account, :string, null: false
      add :folder, :string, null: false
      add :uid_validity, :bigint
      add :last_uid, :bigint, null: false, default: 0
      add :import_since, :date, null: false
      add :last_success_at, :utc_datetime_usec
      add :last_error, :string
      add :caught_up, :boolean, null: false, default: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:correspondence_mailboxes, [:account, :folder])

    create table(:correspondence_occurrences, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :mailbox_id,
          references(:correspondence_mailboxes, type: :binary_id, on_delete: :delete_all),
          null: false

      add :uid_validity, :bigint, null: false
      add :uid, :bigint, null: false

      add :message_id,
          references(:correspondence_messages, type: :binary_id, on_delete: :restrict)

      add :error, :string
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:correspondence_occurrences, [:mailbox_id, :uid_validity, :uid])
    create index(:correspondence_occurrences, [:message_id])

    create constraint(:correspondence_occurrences, :message_or_error,
             check:
               "(message_id IS NOT NULL AND error IS NULL) OR (message_id IS NULL AND error IS NOT NULL)"
           )
  end
end
