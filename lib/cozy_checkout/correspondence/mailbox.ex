defmodule CozyCheckout.Correspondence.Mailbox do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "correspondence_mailboxes" do
    field :account, :string
    field :folder, :string
    field :uid_validity, :integer
    field :last_uid, :integer, default: 0
    field :import_since, :date
    field :last_success_at, :utc_datetime_usec
    field :last_error, :string
    field :caught_up, :boolean, default: false
    timestamps(type: :utc_datetime_usec)
  end
end
