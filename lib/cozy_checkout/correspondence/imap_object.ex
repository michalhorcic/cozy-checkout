defmodule CozyCheckout.Correspondence.IMAPObject do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "correspondence_imap_objects" do
    field :account_identity, :string
    field :folder, :string
    field :storage, :string, default: "imap"
    field :delete_after, :utc_datetime_usec
    field :role, :string
    field :state, :string, default: "reserved"
    field :message_id_header, :string
    field :content_fingerprint, :string
    field :sha256, :string
    field :manifest, {:array, :map}, default: []
    field :mime_date, :utc_datetime_usec
    field :uid_validity, :integer
    field :uid, :integer
    field :retired_at, :utc_datetime_usec
    timestamps(type: :utc_datetime_usec)
  end
end
