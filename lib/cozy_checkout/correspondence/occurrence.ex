defmodule CozyCheckout.Correspondence.Occurrence do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "correspondence_occurrences" do
    belongs_to :mailbox, CozyCheckout.Correspondence.Mailbox
    belongs_to :message, CozyCheckout.Correspondence.Message
    field :uid_validity, :integer
    field :uid, :integer
    field :attachments_loaded, :boolean, default: false
    field :error, :string
    field :error_sender, :string
    field :error_subject, :string
    field :error_hidden, :boolean, default: false
    timestamps(type: :utc_datetime_usec)
  end
end
