defmodule CozyCheckout.Correspondence.Draft do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "correspondence_drafts" do
    belongs_to :message, CozyCheckout.Correspondence.Message, type: :binary_id
    belongs_to :booking, CozyCheckout.Bookings.Booking, type: :binary_id
    field :to, :string, default: ""
    field :cc, :string, default: ""
    field :subject, :string, default: ""
    field :body, :string, default: ""
    field :signature, :string, default: ""
    field :body_html, :string
    field :signature_html, :string
    field :lock_version, :integer, default: 1
    timestamps(type: :utc_datetime_usec)
  end

  # Incomplete addresses and placeholders are allowed in a draft. Sending needs
  # a separate, strict validation boundary once the transport is verified.
  def changeset(draft, attrs) do
    draft
    |> cast(attrs, [:to, :cc, :subject, :body, :signature], empty_values: [nil])
    |> CozyCheckout.Correspondence.RichText.changeset(attrs, [
      {:body, :body_html, :body},
      {:signature, :signature_html, :signature}
    ])
    |> validate_length(:to, max: 4000)
    |> validate_length(:cc, max: 4000)
    |> validate_length(:subject, max: 512)
    |> validate_length(:body, max: 100_000)
    |> validate_length(:signature, max: 4000)
    |> validate_format(:subject, ~r/\A[^\r\n\x00]*\z/)
    |> unique_constraint(:message_id)
  end
end
