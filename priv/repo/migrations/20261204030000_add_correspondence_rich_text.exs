defmodule CozyCheckout.Repo.Migrations.AddCorrespondenceRichText do
  use Ecto.Migration

  def change do
    create table(:correspondence_settings, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :scope, :text, null: false, default: "global"
      add :signature_html, :text, null: false, default: ""
      add :signature_text, :text, null: false, default: ""
      add :lock_version, :integer, null: false, default: 1
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:correspondence_settings, [:scope])
    create constraint(:correspondence_settings, :global_scope, check: "scope = 'global'")

    execute """
            INSERT INTO correspondence_settings (id, scope, inserted_at, updated_at)
            VALUES ('#{Ecto.UUID.generate()}', 'global', timezone('UTC', now()), timezone('UTC', now()))
            """,
            "DELETE FROM correspondence_settings WHERE scope = 'global'"

    alter table(:correspondence_drafts) do
      add :body_html, :text
      add :signature_html, :text
    end

    alter table(:correspondence_outbox) do
      add :html_body, :text
    end

    alter table(:correspondence_messages) do
      add :html_body, :text
    end
  end
end
