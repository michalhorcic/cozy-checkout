defmodule CozyCheckout.Repo.Migrations.AddLocalMailSpool do
  use Ecto.Migration

  def change do
    alter table(:correspondence_imap_objects) do
      # Existing object references retain their original IMAP source.
      add :storage, :text, null: false, default: "imap"
      add :delete_after, :utc_datetime_usec
    end

    create constraint(:correspondence_imap_objects, :valid_mail_object_storage,
             check: "storage IN ('imap', 'local')"
           )

    create index(:correspondence_imap_objects, [:storage, :state, :delete_after])
  end
end
