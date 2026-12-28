defmodule CozyCheckout.Kitchen.ShoppingLists.List do
  use Ecto.Schema
  import Ecto.Changeset
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "kitchen_shopping_lists" do
    field :name, :string
    field :start_date, :date
    field :end_date, :date
    field :booking_id, :binary_id
    field :snapshot, :map
    field :snapshot_version, :integer, default: 1
    field :creation_token, Ecto.UUID
    field :archived_at, :utc_datetime
    field :lock_version, :integer, default: 1
    has_many :items, CozyCheckout.Kitchen.ShoppingLists.Item, foreign_key: :shopping_list_id
    timestamps(type: :utc_datetime)
  end

  def changeset(list, attrs) do
    list
    |> cast(attrs, [
      :name,
      :start_date,
      :end_date,
      :booking_id,
      :snapshot,
      :creation_token,
      :archived_at
    ])
    |> validate_required([:name, :snapshot, :creation_token])
    |> validate_length(:name, min: 1, max: 200)
    |> validate_range()
    |> check_constraint(:end_date, name: :shopping_list_range)
    |> foreign_key_constraint(:booking_id)
    |> unique_constraint(:creation_token)
  end

  defp validate_range(cs) do
    menu = (get_field(cs, :snapshot) || %{})["menu"]

    if is_map(menu) and is_nil(get_field(cs, :start_date)) and
         is_nil(get_field(cs, :end_date)) and is_nil(get_field(cs, :booking_id)) do
      cs
    else
      cs |> validate_required([:start_date, :end_date]) |> validate_dated_range()
    end
  end

  defp validate_dated_range(cs) do
    case CozyCheckout.Kitchen.ShoppingList.validate_range(
           get_field(cs, :start_date),
           get_field(cs, :end_date)
         ) do
      :ok -> cs
      _ -> add_error(cs, :end_date, "Zvolte platné období do 366 dnů")
    end
  end
end
