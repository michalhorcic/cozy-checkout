defmodule CozyCheckout.Correspondence.Message do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "correspondence_messages" do
    field :work_initialized, :boolean, default: false
    belongs_to :conversation, CozyCheckout.Correspondence.Conversation, type: :binary_id
    field :normalized_message_id, :string
    field :in_reply_to, {:array, :string}, default: []
    field :reference_ids, {:array, :string}, default: []
    field :thread_headers_error, :string
    field :thread_headers_loaded, :boolean, default: false
    field :message_id_header, :string
    field :content_fingerprint, :string
    field :unread, :boolean, default: false, read_after_writes: true
    field :mailbox_received_at, :utc_datetime_usec
    field :direction, :string
    field :sent_at, :utc_datetime_usec
    field :reply_to, {:array, :map}
    field :to_recipients, {:array, :map}
    field :cc_recipients, {:array, :map}
    field :sender, :map
    field :recipients, {:array, :map}, default: []
    field :subject, :string
    field :html_body, :string
    field :text_body, :string
    field :display_text, :string
    field :encoding_repaired, :boolean, default: false
    field :has_attachments, :boolean, default: false
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(message, attrs) do
    message
    |> cast(attrs, [
      :normalized_message_id,
      :in_reply_to,
      :reference_ids,
      :thread_headers_loaded,
      :mailbox_received_at,
      :direction,
      :sent_at,
      :reply_to,
      :to_recipients,
      :cc_recipients,
      :sender,
      :recipients,
      :subject,
      :text_body,
      :display_text,
      :has_attachments,
      :encoding_repaired
    ])
    |> validate_required([:direction, :sent_at, :sender])
    |> validate_inclusion(:direction, ["incoming", "outgoing"])
    |> put_default(:subject)
    |> put_default(:text_body)
    |> validate_change(:sender, &validate_addresses/2)
    |> validate_change(:recipients, &validate_addresses/2)
    |> check_constraint(:direction, name: :valid_direction)
  end

  defp put_default(cs, field) do
    if is_nil(get_field(cs, field)), do: put_change(cs, field, ""), else: cs
  end

  defp validate_addresses(:recipients, []), do: []

  defp validate_addresses(field, value) do
    addresses = if is_list(value), do: value, else: [value]

    if addresses != [] and
         Enum.all?(addresses, &(is_map(&1) and is_binary(&1["address"]) and &1["address"] != "")),
       do: [],
       else: [{field, "must contain email addresses"}]
  end
end
