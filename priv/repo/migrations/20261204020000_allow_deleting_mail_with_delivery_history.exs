defmodule CozyCheckout.Repo.Migrations.AllowDeletingMailWithDeliveryHistory do
  use Ecto.Migration

  def up do
    alter table(:correspondence_outbox) do
      add :deleted_source_message_id, :uuid
      add :deleted_sent_message_id, :uuid
    end

    replace_references("SET NULL")
  end

  def down do
    execute """
    DO $$ BEGIN
      IF EXISTS (SELECT 1 FROM correspondence_outbox
                 WHERE deleted_source_message_id IS NOT NULL OR deleted_sent_message_id IS NOT NULL) THEN
        RAISE EXCEPTION 'Cannot roll back after mail deletion: delivery history must retain deleted message identity';
      END IF;
    END $$;
    """

    replace_references("RESTRICT")

    alter table(:correspondence_outbox) do
      remove :deleted_source_message_id
      remove :deleted_sent_message_id
    end
  end

  defp replace_references(action) do
    for column <- ["source_message_id", "sent_message_id"] do
      execute """
      ALTER TABLE correspondence_outbox
        DROP CONSTRAINT correspondence_outbox_#{column}_fkey,
        ADD CONSTRAINT correspondence_outbox_#{column}_fkey
          FOREIGN KEY (#{column}) REFERENCES correspondence_messages(id) ON DELETE #{action}
      """
    end
  end
end
