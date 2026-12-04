defmodule CozyCheckout.Correspondence.Outgoing do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "correspondence_outbox" do
    belongs_to :draft, CozyCheckout.Correspondence.Draft
    belongs_to :source_message, CozyCheckout.Correspondence.Message
    belongs_to :sent_message, CozyCheckout.Correspondence.Message
    field :deleted_source_message_id, :binary_id
    field :deleted_sent_message_id, :binary_id
    belongs_to :booking, CozyCheckout.Bookings.Booking
    field :local_time, :naive_datetime, virtual: true
    field :account, :string
    field :from_address, :string
    field :to_addresses, {:array, :string}
    field :cc_addresses, {:array, :string}, default: []
    field :subject, :string
    field :html_body, :string
    field :body, :string
    field :raw, :string
    field :message_id_header, :string
    field :content_fingerprint, :string
    field :state, :string, default: "queued"
    field :attempt, :integer, default: 1
    field :error_category, :string
    field :result_source, :string
    field :started_at, :utc_datetime_usec
    field :finished_at, :utc_datetime_usec
    field :sent_copy_mode, :string, default: "server"
    field :sent_copy_state, :string, default: "pending"
    field :sent_copy_attempt, :integer, default: 1
    field :sent_copy_uncertain, :boolean, default: false
    field :sent_copy_host, :string
    field :sent_copy_folder, :string
    field :sent_copy_append_at, :utc_datetime_usec
    field :sent_copy_started_at, :utc_datetime_usec
    field :sent_copy_checked_at, :utc_datetime_usec
    field :sent_copy_saved_at, :utc_datetime_usec
    field :sent_copy_error, :string
    field :sent_copy_uid_validity, :integer
    field :sent_copy_uid, :integer
    field :copy_seen_at, :utc_datetime_usec
    timestamps(type: :utc_datetime_usec)
  end
end
