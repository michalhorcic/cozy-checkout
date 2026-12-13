defmodule CozyCheckout.Repo.Migrations.ImportVegetarianRecipes do
  use Ecto.Migration

  def up, do: import_snapshot(repo())

  def import_snapshot(repo) do
    data =
      Application.app_dir(:cozy_checkout, "priv/recipes/vegetarian_2026.json")
      |> File.read!()
      |> Jason.decode!()

    # Serialize catalogue writes while checking normalized names, including archived rows.
    repo.query!(
      "LOCK TABLE recipes, kitchen_ingredients, kitchen_ingredient_categories IN SHARE ROW EXCLUSIVE MODE"
    )

    existing = repo.query!("SELECT name, source_key FROM recipes").rows
    names = MapSet.new(existing, fn [name, _] -> normalize(name) end)
    keys = MapSet.new(existing, fn [_, key] -> key end)

    pending =
      Enum.reject(data["recipes"], fn r ->
        MapSet.member?(names, normalize(r["name"])) or MapSet.member?(keys, r["source_key"])
      end)

    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    ingredients =
      repo.query!("SELECT name, id, base_unit FROM kitchen_ingredients").rows
      |> Enum.group_by(fn [name, _, _] -> normalize(name) end)

    required = pending |> Enum.flat_map(& &1["lines"]) |> Enum.uniq_by(& &1["ingredient_name"])

    category_id =
      if Enum.any?(required, &(not Map.has_key?(ingredients, normalize(&1["ingredient_name"])))) do
        case repo.query!(
               "SELECT id FROM kitchen_ingredient_categories WHERE name_key = 'ostatni' ORDER BY name LIMIT 1"
             ).rows do
          [[id]] ->
            id

          [] ->
            id = uuid()

            repo.insert_all("kitchen_ingredient_categories", [
              %{id: id, name: "Ostatní", name_key: "ostatni", inserted_at: now, updated_at: now}
            ])

            id
        end
      end

    ids =
      Map.new(required, fn line ->
        name = line["ingredient_name"]
        base = base_unit(line["unit"])

        id =
          case Map.get(ingredients, normalize(name), []) do
            [] ->
              id = uuid()

              repo.insert_all("kitchen_ingredients", [
                %{
                  id: id,
                  name: name,
                  category_id: category_id,
                  base_unit: base,
                  source_key: "kitchen:vegetarian-2026:ingredient:" <> normalize(name),
                  inserted_at: now,
                  updated_at: now
                }
              ])

              id

            [[_, id, ^base]] ->
              id

            _ ->
              raise "Nejednoznačná surovina nebo neslučitelné jednotky: #{name}"
          end

        {name, id}
      end)

    for recipe <- pending do
      id = uuid()

      repo.insert_all("recipes", [
        %{
          id: id,
          name: recipe["name"],
          base_servings: Decimal.new(recipe["base_servings"]),
          source_key: recipe["source_key"],
          source_reference: "Cozy Checkout – import 20 vegetariánských receptů (2026)",
          notes: recipe["notes"],
          inserted_at: now,
          updated_at: now
        }
      ])

      lines =
        Enum.with_index(recipe["lines"], fn line, position ->
          %{
            id: uuid(),
            recipe_id: id,
            ingredient_id: Map.fetch!(ids, line["ingredient_name"]),
            quantity: Decimal.new(line["quantity"]),
            unit: line["unit"],
            notes: line["notes"],
            position: position,
            inserted_at: now,
            updated_at: now
          }
        end)

      repo.insert_all("recipe_lines", lines)
    end
  end

  # Imported rows may already have user edits and menu/stock references. Keep them on rollback;
  # stable source keys make a subsequent up safe as well.
  def down, do: :ok

  defp uuid, do: Ecto.UUID.generate() |> Ecto.UUID.dump!()
  defp base_unit("g"), do: "kg"
  defp base_unit("ml"), do: "l"
  defp base_unit("ks"), do: "ks"

  defp normalize(name),
    do:
      name
      |> String.trim()
      |> String.downcase()
      |> String.normalize(:nfd)
      |> String.replace(~r/\p{Mn}/u, "")
end
