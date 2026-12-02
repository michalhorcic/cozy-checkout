defmodule CozyCheckout.Repo.Migrations.AddLocalMailReadState do
  use Ecto.Migration

  def up do
    create table(:correspondence_read_activation, primary_key: false) do
      add :id, :integer, primary_key: true
      add :activated_at, :utc_datetime_usec, null: false
    end

    execute "INSERT INTO correspondence_read_activation VALUES (1, timezone('UTC', now()))"

    alter table(:correspondence_messages) do
      add :unread, :boolean, null: false, default: false
      add :mailbox_received_at, :utc_datetime_usec
    end

    # Existing rows stay read. New historical imports use server INTERNALDATE,
    # falling back to the message date only for locally created mail.
    execute """
    CREATE FUNCTION initialize_correspondence_read_state() RETURNS trigger AS $$
    BEGIN
      NEW.unread := NEW.direction = 'incoming' AND
        COALESCE(NEW.mailbox_received_at, NEW.sent_at) >=
        (SELECT activated_at FROM correspondence_read_activation WHERE id = 1);
      RETURN NEW;
    END;
    $$ LANGUAGE plpgsql
    """

    execute """
    CREATE TRIGGER initialize_correspondence_read_state
    BEFORE INSERT ON correspondence_messages FOR EACH ROW
    EXECUTE FUNCTION initialize_correspondence_read_state()
    """

    create index(:correspondence_messages, [:id],
             where: "unread AND direction = 'incoming'",
             name: :correspondence_unread_incoming
           )
  end

  def down do
    execute "DROP TRIGGER initialize_correspondence_read_state ON correspondence_messages"
    execute "DROP FUNCTION initialize_correspondence_read_state()"
    drop index(:correspondence_messages, [:id], name: :correspondence_unread_incoming)

    alter table(:correspondence_messages) do
      remove :unread
      remove :mailbox_received_at
    end

    drop table(:correspondence_read_activation)
  end
end
