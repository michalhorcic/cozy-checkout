defmodule CozyCheckout.Repo.Migrations.AddMailContactsAndCompose do
  use Ecto.Migration

  def change do
    create table(:correspondence_contacts, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :email, :text, null: false
      add :guest_id, references(:guests, type: :uuid, on_delete: :restrict), null: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:correspondence_contacts, [:email])

    create index(:guests, ["lower(email)"],
             where: "deleted_at IS NULL",
             name: :guests_active_lower_email_index
           )

    alter table(:correspondence_drafts) do
      modify :message_id, :uuid, null: true, from: {:uuid, null: false}
      add :booking_id, references(:bookings, type: :uuid, on_delete: :restrict)
    end

    create unique_index(:correspondence_drafts, ["coalesce(booking_id::text, 'global')"],
             where: "message_id IS NULL",
             name: :correspondence_compose_scope_index
           )

    alter table(:correspondence_outbox) do
      modify :source_message_id, :uuid, null: true, from: {:uuid, null: false}
    end
  end
end
