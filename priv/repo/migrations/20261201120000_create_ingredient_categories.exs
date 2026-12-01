defmodule CozyCheckout.Repo.Migrations.CreateIngredientCategories do
  use Ecto.Migration

  def up do
    create table(:kitchen_ingredient_categories, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :string, null: false
      add :name_key, :text, null: false
      add :archived_at, :utc_datetime
      add :lock_version, :integer, null: false, default: 1
      timestamps(type: :utc_datetime)
    end

    create unique_index(:kitchen_ingredient_categories, [:name])
    create index(:kitchen_ingredient_categories, [:name_key])

    alter table(:kitchen_ingredients) do
      add :category_id,
          references(:kitchen_ingredient_categories, type: :binary_id, on_delete: :restrict)
    end

    create index(:kitchen_ingredients, [:category_id])
    flush()

    execute """
    CREATE FUNCTION kitchen_ingredient_category_key(value text) RETURNS text
    LANGUAGE sql IMMUTABLE STRICT AS $$
      SELECT btrim(regexp_replace(
        regexp_replace(normalize(lower(value), NFD), U&'[\\0300-\\036f]', '', 'g'),
        '[[:space:]]+', ' ', 'g'))
    $$
    """

    flush()

    # Keep every distinct spelling, including categories used only by archived ingredients.
    # Use raw tables and versioned normalization so future schemas cannot change this migration.
    names = repo().query!("SELECT DISTINCT category FROM kitchen_ingredients").rows
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    for [name] <- names do
      id = Ecto.UUID.generate() |> Ecto.UUID.dump!()
      [[key]] = repo().query!("SELECT kitchen_ingredient_category_key($1)", [name]).rows

      repo().insert_all("kitchen_ingredient_categories", [
        %{id: id, name: name, name_key: key, inserted_at: now, updated_at: now}
      ])

      repo().query!("UPDATE kitchen_ingredients SET category_id = $1 WHERE category = $2", [
        id,
        name
      ])
    end

    alter table(:kitchen_ingredients) do
      modify :category_id, :binary_id, null: false
      modify :category, :string, null: true
    end

    # Retain the old text only as a migration snapshot until a later cleanup release.
    rename table(:kitchen_ingredients), :category, to: :legacy_category

    # Install after the backfill: legacy spelling collisions remain separate, while
    # every subsequent insert/rename is checked in the database, including raw SQL.
    execute """
    CREATE FUNCTION check_kitchen_ingredient_category_name() RETURNS trigger
    LANGUAGE plpgsql AS $$
    BEGIN
      IF TG_OP = 'UPDATE' AND NEW.name IS NOT DISTINCT FROM OLD.name THEN
        NEW.name_key := OLD.name_key;
        RETURN NEW;
      END IF;
      NEW.name_key := kitchen_ingredient_category_key(NEW.name);
      PERFORM pg_advisory_xact_lock(hashtextextended(NEW.name_key, 612011200));
      IF NEW.name_key = '' THEN
        RAISE check_violation USING MESSAGE = 'Category name cannot be blank', CONSTRAINT = 'ingredient_category_name_present';
      END IF;
      IF EXISTS (SELECT 1 FROM kitchen_ingredient_categories WHERE name_key = NEW.name_key AND id <> NEW.id) THEN
        RAISE unique_violation USING MESSAGE = 'Category already exists', CONSTRAINT = 'ingredient_categories_normalized_name';
      END IF;
      RETURN NEW;
    END
    $$
    """

    execute """
    CREATE TRIGGER kitchen_ingredient_category_name
    BEFORE INSERT OR UPDATE ON kitchen_ingredient_categories
    FOR EACH ROW EXECUTE FUNCTION check_kitchen_ingredient_category_name()
    """
  end

  def down do
    rename table(:kitchen_ingredients), :legacy_category, to: :category
    flush()

    execute "UPDATE kitchen_ingredients i SET category = c.name FROM kitchen_ingredient_categories c WHERE c.id = i.category_id"

    alter table(:kitchen_ingredients) do
      modify :category, :string, null: false
      remove :category_id
    end

    drop table(:kitchen_ingredient_categories)
    execute "DROP FUNCTION check_kitchen_ingredient_category_name()"
    execute "DROP FUNCTION kitchen_ingredient_category_key(text)"
  end
end
