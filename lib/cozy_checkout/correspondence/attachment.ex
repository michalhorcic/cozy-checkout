defmodule CozyCheckout.Correspondence.Attachment do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "correspondence_attachments" do
    belongs_to :occurrence, CozyCheckout.Correspondence.Occurrence
    belongs_to :message, CozyCheckout.Correspondence.Message
    belongs_to :draft, CozyCheckout.Correspondence.Draft
    belongs_to :imap_object, CozyCheckout.Correspondence.IMAPObject
    field :account_identity, :string
    field :filename, :string
    field :content_type, :string
    field :size, :integer
    field :part, :string
    field :encoding, :string
    field :sha256, :string
    timestamps(type: :utc_datetime_usec)
  end
end
