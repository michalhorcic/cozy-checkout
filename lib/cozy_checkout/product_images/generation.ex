defmodule CozyCheckout.ProductImages.Generation do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "product_image_generations" do
    belongs_to :product, CozyCheckout.Catalog.Product
    field :state, :string, default: "queued"
    field :missing_only, :boolean, default: true
    field :name_snapshot, :string
    field :description_snapshot, :string
    field :style_version, :string
    field :model, :string
    field :quality, :string
    field :attempt_id, Ecto.UUID
    field :submitted_at, :utc_datetime_usec
    field :error, :string
    timestamps(type: :utc_datetime_usec)
  end
end
