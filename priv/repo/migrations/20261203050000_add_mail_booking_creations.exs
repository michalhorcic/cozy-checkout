defmodule CozyCheckout.Repo.Migrations.AddMailBookingCreations do
  use Ecto.Migration

  def change do
    create table(:correspondence_booking_creations, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :booking_id, references(:bookings, type: :uuid, on_delete: :restrict), null: false
      add :origin_kind, :text, null: false
      add :origin_id, :uuid, null: false
      add :message_ids, {:array, :uuid}, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create index(:correspondence_booking_creations, [:booking_id])

    create constraint(:correspondence_booking_creations, :valid_mail_booking_origin,
             check: "origin_kind IN ('message', 'conversation') AND cardinality(message_ids) > 0"
           )
  end
end
