defmodule CozyCheckout.Repo.Migrations.CreateProductImages do
  use Ecto.Migration

  def change do
    alter table(:products) do
      add :image_description, :text
      add :image_request_id, :uuid
      add :card_export_fingerprint, :string
    end

    create table(:product_images, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :product_id, references(:products, type: :uuid, on_delete: :delete_all), null: false
      add :version, :uuid, null: false
      add :original, :binary, null: false
      add :thumbnail, :binary, null: false
      add :mime, :string, null: false
      add :width, :integer, null: false
      add :height, :integer, null: false
      add :byte_size, :integer, null: false
      add :digest, :string, null: false
      add :source, :string, null: false
      add :name_snapshot, :text, null: false
      add :description_snapshot, :text
      add :style_version, :string
      add :model, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:product_images, [:product_id])

    create constraint(:product_images, :product_image_source,
             check: "source IN ('uploaded','generated')"
           )

    create table(:product_image_generations, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :product_id, references(:products, type: :uuid, on_delete: :delete_all), null: false
      add :state, :string, null: false, default: "queued"
      add :missing_only, :boolean, null: false, default: true
      add :name_snapshot, :text, null: false
      add :description_snapshot, :text
      add :style_version, :string, null: false
      add :model, :string, null: false
      add :quality, :string, null: false
      add :attempt_id, :uuid
      add :submitted_at, :utc_datetime_usec
      add :error, :text
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:product_image_generations, [:product_id],
             name: :product_image_one_active_generation,
             where: "state IN ('queued','generating')"
           )

    create index(:product_image_generations, [:product_id, :inserted_at])

    create constraint(:product_image_generations, :product_image_generation_state,
             check:
               "state IN ('queued','generating','ready','failed','needs_attention','superseded')"
           )
  end
end
