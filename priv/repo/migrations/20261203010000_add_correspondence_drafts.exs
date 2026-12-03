defmodule CozyCheckout.Repo.Migrations.AddCorrespondenceDrafts do
  use Ecto.Migration

  def change do
    alter table(:correspondence_messages) do
      add :reply_to, {:array, :map}
      add :to_recipients, {:array, :map}
      add :cc_recipients, {:array, :map}
    end

    create table(:correspondence_drafts, primary_key: false) do
      add :id, :uuid, primary_key: true

      add :message_id, references(:correspondence_messages, type: :uuid, on_delete: :restrict),
        null: false

      add :to, :text, null: false, default: ""
      add :cc, :text, null: false, default: ""
      add :subject, :text, null: false, default: ""
      add :body, :text, null: false, default: ""
      add :signature, :text, null: false, default: ""
      add :lock_version, :integer, null: false, default: 1
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:correspondence_drafts, [:message_id])
  end
end
