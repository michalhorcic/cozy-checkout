defmodule CozyCheckout.ProductImages.Image do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "product_images" do
    belongs_to :product, CozyCheckout.Catalog.Product
    field :version, Ecto.UUID
    # Lists and LiveView assigns must never load the media payloads.
    field :original, :binary, load_in_query: false
    field :thumbnail, :binary, load_in_query: false
    field :mime, :string
    field :width, :integer
    field :height, :integer
    field :byte_size, :integer
    field :digest, :string
    field :source, :string
    field :name_snapshot, :string
    field :description_snapshot, :string
    field :style_version, :string
    field :model, :string
    timestamps(type: :utc_datetime)
  end
end
