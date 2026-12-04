defmodule CozyCheckout.Repo.Migrations.AddMailDeletions do
  use Ecto.Migration

  def change do
    create table(:correspondence_deletions, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :fingerprint, :text
      add :targets, {:array, :map}, null: false, default: []
      add :state, :text, null: false
      add :error, :text
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:correspondence_deletions, [:fingerprint])
    create index(:correspondence_deletions, [:updated_at], where: "state <> 'done'")

    create constraint(:correspondence_deletions, :valid_deletion_state,
             check: "state IN ('pending', 'failed', 'done')"
           )
  end
end
