defmodule CozyCheckout.Repo.Migrations.CreateCorrespondence do
  use Ecto.Migration

  def change do
    create table(:correspondence_messages, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :direction, :string, null: false
      add :sent_at, :utc_datetime_usec, null: false
      add :sender, :map, null: false
      add :recipients, {:array, :map}, null: false
      add :subject, :text, null: false
      add :text_body, :text, null: false
      add :has_attachments, :boolean, null: false, default: false
      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:correspondence_messages, :valid_direction,
             check: "direction IN ('incoming', 'outgoing')"
           )

    create index(:correspondence_messages, [:sent_at, :id])

    create table(:correspondence_assignments, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :message_id,
          references(:correspondence_messages, type: :binary_id, on_delete: :delete_all),
          null: false

      add :booking_id, references(:bookings, type: :binary_id, on_delete: :nilify_all)
      add :source, :string, null: false
      add :reason, :text, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:correspondence_assignments, [:message_id])
    create index(:correspondence_assignments, [:booking_id, :message_id])
    create constraint(:correspondence_assignments, :manual_source, check: "source = 'manual'")
  end
end
