defmodule CozyCheckout.KitchenCosts.PriceImport do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "kitchen_price_imports" do
    field :original, :binary, load_in_query: false, redact: true
    field :filename, :string
    field :content_type, :string
    field :sha256, :string
    field :merchant, :string
    field :purchased_on, :date
    field :document_number, :string
    field :currency, :string, default: "CZK"
    field :state, :string, default: "draft"
    field :draft, :map, default: %{}, load_in_query: false, redact: true
    field :proposal, :map, load_in_query: false, redact: true
    field :metadata, :map, default: %{}, load_in_query: false, redact: true
    field :revision, :integer, default: 1
    field :run_id, Ecto.UUID
    field :job_id, :integer
    field :error, :string
    field :withdrawal, :boolean, default: false
    field :confirmed_at, :utc_datetime
    field :archived_at, :utc_datetime
    belongs_to :source_import, __MODULE__
    belongs_to :replaces, __MODULE__
    belongs_to :replaces_purchase, CozyCheckout.KitchenCosts.Purchase
    has_many :lines, CozyCheckout.KitchenCosts.PriceObservation
    timestamps(type: :utc_datetime)
  end
end
