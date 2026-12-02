defmodule CozyCheckout.Repo.Migrations.AddCorrespondenceConversations do
  use Ecto.Migration

  def change do
    create table(:correspondence_conversations, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :manual, :boolean, null: false, default: false
      timestamps(type: :utc_datetime_usec)
    end

    alter table(:correspondence_messages) do
      add :conversation_id,
          references(:correspondence_conversations, type: :uuid, on_delete: :restrict)

      add :normalized_message_id, :text
      add :in_reply_to, {:array, :text}, null: false, default: []
      add :reference_ids, {:array, :text}, null: false, default: []
      add :thread_headers_error, :string
      add :thread_headers_loaded, :boolean, null: false, default: false
    end

    create index(:correspondence_messages, [:conversation_id, :sent_at, :id])
    create index(:correspondence_messages, [:normalized_message_id])
    create index(:correspondence_messages, [:in_reply_to], using: :gin)
    create index(:correspondence_messages, [:reference_ids], using: :gin)

    execute """
            INSERT INTO correspondence_conversations (id, manual, inserted_at, updated_at)
            SELECT id, false, timezone('UTC', now()), timezone('UTC', now()) FROM correspondence_messages
            """,
            "SELECT 1"

    execute "UPDATE correspondence_messages SET conversation_id = id", "SELECT 1"

    execute """
            UPDATE correspondence_messages
            SET normalized_message_id = substring(message_id_header from '<([^<>[:space:]@]+@[^<>[:space:]@]+)>')
            WHERE octet_length(message_id_header) <= 8192 AND message_id_header ~ '^[[:space:]]*<[^<>[:space:]@]+@[^<>[:space:]@]+>[[:space:]]*$'
            """,
            "SELECT 1"
  end
end
