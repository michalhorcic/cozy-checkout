defmodule CozyCheckout.Repo.Migrations.AddMailAttachments do
  use Ecto.Migration

  def change do
    create table(:correspondence_imap_objects, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :account_identity, :text, null: false
      add :folder, :text, null: false
      add :role, :text, null: false
      add :state, :text, null: false, default: "reserved"
      add :message_id_header, :text, null: false
      add :content_fingerprint, :text, null: false
      add :sha256, :text, null: false
      add :manifest, {:array, :map}, null: false, default: []
      add :mime_date, :utc_datetime_usec, null: false
      add :uid_validity, :bigint
      add :uid, :bigint
      add :retired_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:correspondence_imap_objects, [:message_id_header])
    create index(:correspondence_imap_objects, [:state, :retired_at])

    create constraint(:correspondence_imap_objects, :valid_imap_object_state,
             check: "state IN ('reserved', 'appending', 'ready', 'deleting', 'deleted')"
           )

    create constraint(:correspondence_imap_objects, :valid_imap_object_role,
             check: "role IN ('draft', 'outgoing')"
           )

    create table(:correspondence_attachments, primary_key: false) do
      add :id, :uuid, primary_key: true

      add :occurrence_id,
          references(:correspondence_occurrences, type: :uuid, on_delete: :delete_all)

      add :message_id, references(:correspondence_messages, type: :uuid, on_delete: :delete_all)
      add :draft_id, references(:correspondence_drafts, type: :uuid, on_delete: :nilify_all)

      add :imap_object_id,
          references(:correspondence_imap_objects, type: :uuid, on_delete: :restrict)

      add :account_identity, :text, null: false
      add :filename, :text, null: false
      add :content_type, :text, null: false
      add :size, :bigint, null: false
      add :part, :text, null: false
      add :encoding, :text, null: false
      add :sha256, :text, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create index(:correspondence_attachments, [:message_id])
    create index(:correspondence_attachments, [:draft_id])
    create index(:correspondence_attachments, [:imap_object_id])
    create unique_index(:correspondence_attachments, [:occurrence_id, :part])

    create constraint(:correspondence_attachments, :bounded_attachment_size,
             check: "size >= 0 AND size <= 15000000"
           )

    alter table(:correspondence_occurrences) do
      add :attachments_loaded, :boolean, null: false, default: false
    end

    alter table(:correspondence_outbox) do
      modify :raw, :text, null: true, from: {:text, null: false}

      add :imap_object_id,
          references(:correspondence_imap_objects, type: :uuid, on_delete: :restrict)

      add :has_attachments, :boolean, null: false, default: false
      add :decoded_metadata, :map
    end

    create constraint(:correspondence_outbox, :attachment_raw_forbidden,
             check: "NOT has_attachments OR (raw IS NULL AND imap_object_id IS NOT NULL)"
           )

    # Raw is a legacy text-only path. Do not trust a caller's has_attachments flag.
    create constraint(:correspondence_outbox, :outbox_raw_text_only,
             check: """
             raw IS NULL OR (
               raw !~* '(?n)^content-disposition[[:blank:]]*:[[:space:]]*attachment' AND
               raw !~* '(?n)^content-type[[:blank:]]*:[[:space:]]*(?![[:space:]])(?!(?:text/(?:plain|html)|multipart/alternative)(?:[[:space:];]|$))' AND
               raw !~* '(;|^|[[:cntrl:]])[[:blank:]]*(filename|name)([*][^=]*)?='
             )
             """
           )

    create constraint(:correspondence_outbox, :outbox_source_required,
             check: "raw IS NOT NULL OR imap_object_id IS NOT NULL"
           )
  end
end
