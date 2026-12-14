defmodule CozyCheckout.Repo.Migrations.AddRecipeCooking do
  use Ecto.Migration

  def change do
    alter table(:recipes) do
      add :variant_of_id, references(:recipes, type: :binary_id, on_delete: :restrict)
      add :recommended_side_id, references(:recipes, type: :binary_id, on_delete: :restrict)
      add :cooking_notes, :map, null: false, default: %{}
    end

    create table(:recipe_methods, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :recipe_id, references(:recipes, type: :binary_id, on_delete: :restrict), null: false
      add :name, :text, null: false
      add :position, :integer, null: false, default: 0
      add :status, :text, null: false, default: "draft"
      add :document, :map, null: false
      add :lock_version, :integer, null: false, default: 1
      add :archived_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create index(:recipe_methods, [:recipe_id])

    create constraint(:recipe_methods, :recipe_method_status,
             check: "status IN ('draft','reviewed','tried')"
           )

    create constraint(:recipe_methods, :recipe_method_document,
             check:
               "jsonb_typeof(document) = 'object' AND document->>'version' = '1' AND jsonb_typeof(document->'steps') = 'array' AND jsonb_array_length(document->'steps') BETWEEN 1 AND 100"
           )

    create constraint(:recipe_methods, :recipe_method_revision, check: "lock_version > 0")

    create table(:cooking_sessions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :snapshot, :map, null: false
      add :state, :map, null: false, default: %{}
      add :controller, :text, null: false
      add :lock_version, :integer, null: false, default: 1
      add :finished_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create index(:cooking_sessions, [:finished_at, :updated_at])

    create constraint(:cooking_sessions, :cooking_session_revision, check: "lock_version > 0")

    create table(:recipe_ai_runs, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :recipe_id, references(:recipes, type: :binary_id, on_delete: :restrict), null: false
      add :fingerprint, :text, null: false
      add :input, :map, null: false
      add :result, :map
      add :metadata, :map, null: false, default: %{}
      add :status, :text, null: false, default: "queued"
      add :error, :text
      timestamps(type: :utc_datetime)
    end

    create unique_index(:recipe_ai_runs, [:fingerprint])
    create index(:recipe_ai_runs, [:recipe_id, :inserted_at])
    create index(:recipe_ai_runs, [:status, :inserted_at])

    create constraint(:recipe_ai_runs, :recipe_ai_run_status,
             check: "status IN ('queued','running','ready','failed','accepted','stale')"
           )
  end
end
