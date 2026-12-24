defmodule CozyCheckout.Catalog.Product do
  use Ecto.Schema
  use Flop.Schema
  import Ecto.Changeset

  @flop_options [
    tiebreaker: false,
    filterable: [:name, :category_id, :active],
    sortable: [],
    default_limit: 50
  ]

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "products" do
    field :name, :string
    field :description, :string
    field :image_description, :string
    field :image_request_id, Ecto.UUID
    field :card_export_fingerprint, :string
    field :active, :boolean, default: true
    field :track_stock, :boolean, default: true
    field :visible_in_pos, :boolean, default: true
    field :unit, :string
    field :default_unit_amounts, :string
    field :low_stock_threshold, :integer, default: 0
    field :track_bar_stock, :boolean, default: false
    field :bar_reference_amount, :decimal
    field :bar_stock_threshold, :decimal, default: Decimal.new("0")
    field :deleted_at, :utc_datetime

    belongs_to :category, CozyCheckout.Catalog.Category
    has_one :image, CozyCheckout.ProductImages.Image
    has_many :pricelists, CozyCheckout.Catalog.Pricelist
    has_many :order_items, CozyCheckout.Sales.OrderItem
    has_many :pos_product_shortcuts, CozyCheckout.Catalog.PosProductShortcut

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(product, attrs) do
    product
    |> cast(attrs, [
      :name,
      :description,
      :image_description,
      :category_id,
      :active,
      :track_stock,
      :visible_in_pos,
      :unit,
      :default_unit_amounts,
      :low_stock_threshold,
      :track_bar_stock,
      :bar_stock_threshold,
      :bar_reference_amount
    ])
    |> validate_length(:image_description, max: 2000)
    |> validate_required([:name])
    |> validate_inclusion(:unit, ["ml", "L", "pcs", nil], message: "must be ml, L, pcs, or empty")
    |> validate_number(:low_stock_threshold, greater_than_or_equal_to: 0)
    |> validate_number(:bar_stock_threshold, greater_than_or_equal_to: 0)
    |> validate_number(:bar_reference_amount, greater_than: 0)
    |> validate_unit_amounts()
    |> foreign_key_constraint(:category_id)
  end

  defp validate_unit_amounts(changeset) do
    unit = get_field(changeset, :unit)
    default_amounts = get_change(changeset, :default_unit_amounts)

    cond do
      is_nil(unit) && is_nil(default_amounts) ->
        changeset

      is_nil(unit) && not is_nil(default_amounts) ->
        add_error(changeset, :default_unit_amounts, "can only be set when unit is specified")

      not is_nil(default_amounts) ->
        case Jason.decode(default_amounts) do
          {:ok, amounts} when is_list(amounts) ->
            if Enum.all?(amounts, &is_number/1) do
              changeset
            else
              add_error(changeset, :default_unit_amounts, "must be a JSON array of numbers")
            end

          _ ->
            add_error(changeset, :default_unit_amounts, "must be a valid JSON array")
        end

      true ->
        changeset
    end
  end
end
