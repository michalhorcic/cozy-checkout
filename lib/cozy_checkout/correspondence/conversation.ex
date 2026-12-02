defmodule CozyCheckout.Correspondence.Conversation do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "correspondence_conversations" do
    field :work_state, :string, default: "done"
    field :remind_at, :utc_datetime_usec
    field :work_changed_at, :utc_datetime_usec
    field :work_source, :string, default: "migration"
    field :manual, :boolean, default: false
    timestamps(type: :utc_datetime_usec)
  end
end
