defmodule CozyCheckout.Recipes.Method do
  use Ecto.Schema
  import Ecto.Changeset
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "recipe_methods" do
    belongs_to :recipe, CozyCheckout.Recipes.Recipe
    field :name, :string
    field :position, :integer, default: 0
    field :status, :string, default: "draft"
    field :document, :map
    field :lock_version, :integer, default: 1
    field :archived_at, :utc_datetime
    timestamps(type: :utc_datetime)
  end

  def changeset(method, attrs) do
    method
    |> cast(attrs, [:name, :position, :status, :document])
    |> validate_required([:name, :status, :document])
    |> validate_length(:name, max: 120)
    |> validate_inclusion(:status, ["draft", "reviewed", "tried"])
    |> check_constraint(:status, name: :recipe_method_status)
    |> foreign_key_constraint(:recipe_id)
  end
end
