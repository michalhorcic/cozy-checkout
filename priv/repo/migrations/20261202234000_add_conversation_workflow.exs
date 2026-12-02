defmodule CozyCheckout.Repo.Migrations.AddConversationWorkflow do
  use Ecto.Migration

  def change do
    create table(:correspondence_work_activation, primary_key: false) do
      add :id, :integer, primary_key: true
      add :activated_at, :utc_datetime_usec, null: false
    end

    execute "INSERT INTO correspondence_work_activation VALUES (1, timezone('UTC', now()))",
            "DELETE FROM correspondence_work_activation"

    alter table(:correspondence_conversations) do
      add :work_state, :text, null: false, default: "done"
      add :remind_at, :utc_datetime_usec
      add :work_changed_at, :utc_datetime_usec
      add :work_source, :text, null: false, default: "migration"
    end

    create constraint(:correspondence_conversations, :valid_work_state,
             check:
               "work_state IN ('needs_reply', 'waiting_guest', 'done') AND (work_state <> 'done' OR remind_at IS NULL)"
           )

    create index(:correspondence_conversations, [:work_state, :remind_at])

    execute "UPDATE correspondence_conversations SET work_changed_at = (SELECT activated_at FROM correspondence_work_activation WHERE id = 1)",
            "SELECT 1"

    alter table(:correspondence_messages) do
      add :work_initialized, :boolean, null: false, default: false
    end

    execute "UPDATE correspondence_messages SET work_initialized = true", "SELECT 1"
  end
end
