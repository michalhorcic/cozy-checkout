defmodule CozyCheckout.Recipes do
  @moduledoc "Kitchen catalogue. Decimal quantities and compatible units throughout."
  import Ecto.Query
  import Ecto.Changeset
  alias CozyCheckout.Repo
  alias CozyCheckout.Recipes.{Recipe, RecipeLine, Ingredient, IngredientCategory, Settings}

  def normalize(text),
    do: text |> String.downcase() |> String.normalize(:nfd) |> String.replace(~r/\p{Mn}/u, "")

  def list_recipes(search \\ "", archived \\ false) do
    query =
      from r in Recipe, order_by: r.name, preload: [lines: [ingredient: ^ingredient_query()]]

    query = if archived, do: query, else: where(query, [r], is_nil(r.archived_at))
    query |> matching_recipe_names(search) |> Repo.all() |> with_procedure_summaries()
  end

  defp with_procedure_summaries([]), do: []

  defp with_procedure_summaries(recipes) do
    ids = Enum.map(recipes, & &1.id)

    summaries =
      Repo.all(
        from m in CozyCheckout.Recipes.Method,
          where: m.recipe_id in ^ids and is_nil(m.archived_at),
          select:
            {m.recipe_id, m.status,
             fragment(
               "(SELECT CASE WHEN bool_or(s->>'active' IS NULL) THEN NULL ELSE sum((s->>'active')::integer)::integer END FROM jsonb_array_elements(?->'steps') s)",
               m.document
             ),
             fragment(
               "(SELECT CASE WHEN bool_or(s->>'wait' IS NULL) THEN NULL ELSE sum((s->>'wait')::integer)::integer END FROM jsonb_array_elements(?->'steps') s)",
               m.document
             )}
      )
      |> Enum.group_by(&elem(&1, 0))

    rank = %{"draft" => 1, "reviewed" => 2, "tried" => 3}

    Enum.map(recipes, fn r ->
      methods = Map.get(summaries, r.id, [])

      r = %{
        r
        | procedure_count: length(methods),
          tried_method_count: Enum.count(methods, &(elem(&1, 1) == "tried"))
      }

      case methods |> Enum.max_by(&rank[elem(&1, 1)], fn -> nil end) do
        nil ->
          r

        {_, status, active, wait} ->
          %{r | procedure_status: status, procedure_active: active, procedure_wait: wait}
      end
    end)
  end

  @recipe_page_size 30

  @doc "A bounded catalogue page without ingredients; case and accent insensitive."
  def search_recipes(search, offset \\ 0)
      when is_binary(search) and is_integer(offset) and offset >= 0 do
    query =
      from r in Recipe,
        where: is_nil(r.archived_at),
        order_by: [asc: r.name, asc: r.id],
        offset: ^offset,
        limit: ^(@recipe_page_size + 1),
        select: struct(r, [:id, :name, :base_servings, :archived_at, :pictogram])

    rows = query |> matching_recipe_names(search) |> Repo.all()

    %{
      recipes: Enum.take(rows, @recipe_page_size),
      more?: length(rows) > @recipe_page_size,
      next_offset: offset + @recipe_page_size
    }
  end

  defp matching_recipe_names(query, search) do
    term = normalize(String.trim(search))

    if term == "" do
      query
    else
      where(
        query,
        [r],
        fragment(
          "strpos(regexp_replace(normalize(lower(?), NFD), '[\u0300-\u036f]', '', 'g'), ?) > 0",
          r.name,
          ^term
        )
      )
    end
  end

  @doc "Load selected recipes, including archived ones, in selection order with a fixed query count."
  def get_recipes([]), do: []

  def get_recipes(ids) do
    ids =
      ids
      |> Enum.filter(&match?({:ok, _}, Ecto.UUID.cast(&1)))
      |> Enum.uniq()

    recipes =
      Repo.all(
        from r in Recipe,
          where: r.id in ^ids,
          preload: [
            lines:
              ^from(l in RecipeLine,
                order_by: l.position,
                preload: [ingredient: ^ingredient_query()]
              )
          ]
      )
      |> Map.new(&{&1.id, &1})

    Enum.flat_map(ids, fn id -> if recipes[id], do: [recipes[id]], else: [] end)
  end

  def breakfast_buffet_id do
    Repo.one(
      from r in Recipe,
        where: r.source_key == "kitchen:breakfast-buffet:v1" and is_nil(r.archived_at),
        select: r.id
    )
  end

  def get_recipe!(id),
    do:
      Recipe
      |> Repo.get!(id)
      |> Repo.preload(
        lines:
          from(l in RecipeLine, order_by: l.position, preload: [ingredient: ^ingredient_query()])
      )

  @doc "Bulk procedure loading: a fixed number of queries regardless of catalogue size."
  def procedures(recipes) do
    Repo.preload(recipes,
      methods:
        from(m in CozyCheckout.Recipes.Method,
          where: is_nil(m.archived_at),
          order_by: [m.position, m.id]
        )
    )
  end

  def method_timing(method) do
    steps = method.document["steps"]
    {:ok, planned} = CozyCheckout.Cooking.Planner.plan(steps)

    sum = fn key ->
      if Enum.all?(steps, &is_integer(&1[key])),
        do: Enum.reduce(steps, 0, &(&1[key] + &2)),
        else: nil
    end

    %{
      active: sum.("active"),
      wait: sum.("wait"),
      earliest:
        if(Enum.any?(planned, & &1["unknown_time"]),
          do: nil,
          else: Enum.map(planned, & &1["finish"]) |> Enum.max(fn -> 0 end)
        ),
      verified_for: method.document["verified_for"]
    }
  end

  def save_method(recipe, method, attrs) do
    Repo.transaction(fn ->
      current = Repo.one!(from r in Recipe, where: r.id == ^recipe.id, lock: "FOR UPDATE")
      if current.lock_version != recipe.lock_version, do: Repo.rollback(:stale)
      recipe = get_recipe!(recipe.id)
      doc = attrs["document"] || %{}

      attrs =
        if method && method.status == "tried" && doc != method.document do
          Map.merge(attrs, %{
            "status" => "reviewed",
            "document" => Map.put(doc, "verified_for", "")
          })
        else
          attrs
        end

      doc = attrs["document"] || doc

      case CozyCheckout.Recipes.Procedure.validate(doc, Enum.map(recipe.lines, & &1.id)) do
        {:error, error} -> Repo.rollback(error)
        {:ok, _} -> :ok
      end

      method = if method, do: method, else: %CozyCheckout.Recipes.Method{recipe_id: recipe.id}
      if method.recipe_id != recipe.id, do: Repo.rollback(:invalid_method)
      cs = CozyCheckout.Recipes.Method.changeset(method, attrs)
      cs = if method.id, do: optimistic_lock(cs, :lock_version), else: cs

      saved =
        case Repo.insert_or_update(cs) do
          {:ok, saved} -> saved
          {:error, cs} -> Repo.rollback(cs)
        end

      current |> change() |> optimistic_lock(:lock_version) |> Repo.update!(force: true)
      saved
    end)
  rescue
    Ecto.StaleEntryError -> {:error, :stale}
  end

  def make_default_method(_recipe, nil), do: {:error, :invalid_method}

  def make_default_method(recipe, method) do
    Repo.transaction(fn ->
      current = Repo.one!(from r in Recipe, where: r.id == ^recipe.id, lock: "FOR UPDATE")
      if current.lock_version != recipe.lock_version, do: Repo.rollback(:stale)

      if method.recipe_id != recipe.id or
           not Repo.exists?(
             from m in CozyCheckout.Recipes.Method,
               where: m.id == ^method.id and is_nil(m.archived_at)
           ),
         do: Repo.rollback(:invalid_method)

      Repo.update_all(
        from(m in CozyCheckout.Recipes.Method,
          where: m.recipe_id == ^recipe.id and is_nil(m.archived_at),
          update: [
            set: [
              position:
                fragment(
                  "CASE WHEN ? = ?::uuid THEN 0 ELSE ? + 1 END",
                  m.id,
                  type(^method.id, :binary_id),
                  m.position
                )
            ],
            inc: [lock_version: 1]
          ]
        ),
        []
      )

      current |> change() |> optimistic_lock(:lock_version) |> Repo.update!(force: true)
      get_recipe!(recipe.id) |> procedures()
    end)
  end

  def archive_method(recipe, method) do
    Repo.transaction(fn ->
      current = Repo.one!(from r in Recipe, where: r.id == ^recipe.id, lock: "FOR UPDATE")

      if current.lock_version != recipe.lock_version or method.recipe_id != recipe.id,
        do: Repo.rollback(:stale)

      method
      |> change(archived_at: DateTime.truncate(DateTime.utc_now(), :second))
      |> optimistic_lock(:lock_version)
      |> Repo.update!()

      current |> change() |> optimistic_lock(:lock_version) |> Repo.update!(force: true)
    end)
  rescue
    Ecto.StaleEntryError -> {:error, :stale}
  end

  def create_variant(recipe, name) do
    Repo.transaction(fn ->
      current = Repo.one!(from r in Recipe, where: r.id == ^recipe.id, lock: "FOR SHARE")
      if current.lock_version != recipe.lock_version, do: Repo.rollback(:stale)
      recipe = get_recipe!(recipe.id) |> procedures()

      attrs = %{
        "name" => name,
        "base_servings" => recipe.base_servings,
        "variant_of_id" => recipe.id,
        "notes" => recipe.notes,
        "cooking_notes" => recipe.cooking_notes,
        "recommended_side_id" => recipe.recommended_side_id,
        "lines" =>
          Enum.map(recipe.lines, fn l ->
            Map.new(
              [:ingredient_id, :quantity, :unit, :notes],
              &{Atom.to_string(&1), Map.get(l, &1)}
            )
          end)
      }

      clone =
        case create_recipe(attrs) do
          {:ok, clone} -> clone
          {:error, error} -> Repo.rollback(error)
        end

      ids = Enum.zip(recipe.lines, clone.lines) |> Map.new(fn {old, new} -> {old.id, new.id} end)

      Enum.each(recipe.methods, fn method ->
        steps =
          Enum.map(
            method.document["steps"],
            &Map.update!(&1, "uses", fn uses ->
              Enum.map(uses, fn u -> Map.update!(u, "line_id", fn id -> ids[id] end) end)
            end)
          )

        exceptions =
          Enum.map(
            method.document["exceptions"],
            &Map.update!(&1, "line_id", fn id -> ids[id] end)
          )

        doc =
          Map.merge(method.document, %{
            "steps" => steps,
            "exceptions" => exceptions,
            "verified_for" => ""
          })

        %CozyCheckout.Recipes.Method{recipe_id: clone.id}
        |> CozyCheckout.Recipes.Method.changeset(%{
          name: method.name,
          document: doc,
          status: "draft",
          position: method.position
        })
        |> Repo.insert!()
      end)

      get_recipe!(clone.id)
    end)
  end

  def list_ingredients(search \\ "", archived \\ false) do
    query = ingredient_query() |> order_by([i], i.name)
    query = if archived, do: query, else: where(query, [i], is_nil(i.archived_at))

    Repo.all(query)
    |> Enum.filter(
      &String.contains?(normalize(&1.name <> " " <> &1.category.name), normalize(search))
    )
  end

  @doc "Ingredient query with its category joined, also usable for bulk association preloads."
  def ingredient_query do
    from i in Ingredient, join: c in assoc(i, :category), preload: [category: c]
  end

  def get_ingredient!(id), do: ingredient_query() |> Repo.get!(id)

  def search_ingredients(ingredients, query) do
    words = query |> normalize() |> String.split()

    Enum.filter(ingredients, fn ingredient ->
      text =
        normalize(
          Enum.join([ingredient.name, ingredient.category.name, ingredient.notes || ""], " ")
        )

      Enum.all?(words, &String.contains?(text, &1))
    end)
  end

  def create_ingredient(attrs) do
    Repo.transaction(fn ->
      cs = ingredient_changeset(%Ingredient{}, attrs)

      case Repo.insert(cs) do
        {:ok, ingredient} -> Repo.preload(ingredient, :category)
        {:error, cs} -> Repo.rollback(cs)
      end
    end)
  end

  defp ingredient_changeset(ingredient, attrs) do
    cs = Ingredient.changeset(ingredient, attrs)
    id = get_field(cs, :category_id)

    if cs.valid? && (is_nil(ingredient.id) || get_change(cs, :category_id)) do
      category = Repo.one(from c in IngredientCategory, where: c.id == ^id, lock: "FOR SHARE")

      if category && is_nil(category.archived_at),
        do: cs,
        else: add_error(cs, :category_id, "Vyberte aktivní kategorii")
    else
      cs
    end
  end

  def update_ingredient(ingredient, attrs) do
    Repo.transaction(fn ->
      current = Repo.one!(from i in Ingredient, where: i.id == ^ingredient.id, lock: "FOR UPDATE")
      if current.lock_version != ingredient.lock_version, do: Repo.rollback(:stale)
      cs = ingredient_changeset(current, attrs)

      cs =
        if get_change(cs, :base_unit) &&
             ingredient_unit_used?(ingredient.id),
           do:
             add_error(
               cs,
               :base_unit,
               "Jednotku používané suroviny nelze změnit. Založte jinou surovinu."
             ),
           else: cs

      case cs |> optimistic_lock(:lock_version) |> Repo.update() do
        {:ok, result} -> Repo.preload(result, :category, force: true)
        {:error, cs} -> Repo.rollback(cs)
      end
    end)
  end

  defp ingredient_unit_used?(id) do
    Repo.exists?(from f in CozyCheckout.Kitchen.FreezerItem, where: f.ingredient_id == ^id) or
      Repo.exists?(from l in RecipeLine, where: l.ingredient_id == ^id) or
      Repo.exists?(
        from l in CozyCheckout.KitchenCosts.PurchaseLine, where: l.ingredient_id == ^id
      ) or
      Repo.exists?(
        from p in CozyCheckout.KitchenCosts.PriceObservation, where: p.ingredient_id == ^id
      ) or
      Repo.exists?(from p in CozyCheckout.KitchenCosts.ManualPrice, where: p.ingredient_id == ^id)
  end

  def archive_ingredient(i),
    do:
      i
      |> change(archived_at: DateTime.truncate(DateTime.utc_now(), :second))
      |> optimistic_lock(:lock_version)
      |> Repo.update()

  def list_ingredient_categories(archived \\ false) do
    query = from c in IngredientCategory, order_by: [c.name, c.id]
    query = if archived, do: query, else: where(query, [c], is_nil(c.archived_at))
    Repo.all(query)
  end

  def ingredient_category_counts do
    Repo.all(from i in Ingredient, group_by: i.category_id, select: {i.category_id, count(i.id)})
    |> Map.new()
  end

  def get_ingredient_category!(id), do: Repo.get!(IngredientCategory, id)

  def create_ingredient_category(attrs),
    do: save_ingredient_category(%IngredientCategory{}, attrs)

  def update_ingredient_category(category, attrs), do: save_ingredient_category(category, attrs)

  defp save_ingredient_category(category, attrs) do
    Repo.transaction(fn ->
      # Match the database trigger lock before acquiring row locks on rename.
      proposed = IngredientCategory.changeset(category, attrs)

      if proposed.valid? do
        Repo.query!(
          "SELECT pg_advisory_xact_lock(hashtextextended(kitchen_ingredient_category_key($1), 612011200))",
          [get_field(proposed, :name)]
        )
      end

      current = if category.id, do: Repo.get!(IngredientCategory, category.id), else: category
      if current.lock_version != category.lock_version, do: Repo.rollback(:stale)
      cs = IngredientCategory.changeset(current, attrs)
      cs = if current.id, do: optimistic_lock(cs, :lock_version), else: cs

      case Repo.insert_or_update(cs) do
        {:ok, saved} -> saved
        {:error, cs} -> Repo.rollback(cs)
      end
    end)
  rescue
    Ecto.StaleEntryError -> {:error, :stale}
  end

  def archive_ingredient_category(category) do
    Repo.transaction(fn ->
      current =
        Repo.one!(from c in IngredientCategory, where: c.id == ^category.id, lock: "FOR UPDATE")

      if current.lock_version != category.lock_version, do: Repo.rollback(:stale)

      if Repo.exists?(from i in Ingredient, where: i.category_id == ^current.id),
        do: Repo.rollback(:in_use)

      current
      |> change(archived_at: DateTime.truncate(DateTime.utc_now(), :second))
      |> optimistic_lock(:lock_version)
      |> Repo.update!()
    end)
  end

  def restore_ingredient_category(category) do
    category |> change(archived_at: nil) |> optimistic_lock(:lock_version) |> Repo.update()
  rescue
    Ecto.StaleEntryError -> {:error, :stale}
  end

  def create_recipe(attrs), do: save_recipe(%Recipe{lines: []}, attrs)
  def update_recipe(recipe, attrs), do: save_recipe(recipe, attrs)

  def archive_recipe(r),
    do:
      r
      |> change(archived_at: DateTime.truncate(DateTime.utc_now(), :second))
      |> optimistic_lock(:lock_version)
      |> Repo.update()

  defp save_recipe(recipe, attrs) do
    Repo.transaction(fn ->
      if recipe.id do
        current = Repo.one!(from r in Recipe, where: r.id == ^recipe.id, lock: "FOR UPDATE")
        if current.lock_version != recipe.lock_version, do: Repo.rollback(:stale)
      end

      cs = Recipe.changeset(recipe, attrs)
      ids = get_field(cs, :lines, []) |> Enum.map(& &1.ingredient_id) |> Enum.reject(&is_nil/1)

      ingredients =
        Repo.all(from i in Ingredient, where: i.id in ^ids, lock: "FOR SHARE")
        |> Map.new(&{&1.id, &1})

      # Validate during a fresh cast. Re-putting an association after cast_assoc/3
      # reprocesses :replace actions and crashes when a persisted line is removed.
      cs = Recipe.changeset(recipe, attrs, &validate_ingredient_line(&1, ingredients))

      cs = protect_procedure_lines(cs, recipe)
      cs = if recipe.id, do: optimistic_lock(cs, :lock_version), else: cs

      case Repo.insert_or_update(cs) do
        {:ok, saved} -> get_recipe!(saved.id)
        {:error, cs} -> Repo.rollback(cs)
      end
    end)
  rescue
    Ecto.StaleEntryError -> {:error, :stale}
  end

  defp protect_procedure_lines(cs, %{id: nil}), do: cs

  defp protect_procedure_lines(cs, recipe) do
    retained = get_field(cs, :lines, []) |> Enum.map(& &1.id)

    methods =
      Repo.all(
        from m in CozyCheckout.Recipes.Method,
          where: m.recipe_id == ^recipe.id and is_nil(m.archived_at),
          select: m.document
      )

    if Enum.any?(methods, fn doc ->
         Enum.any?(doc["steps"], fn step ->
           Enum.any?(step["uses"], &(&1["line_id"] not in retained))
         end)
       end),
       do: add_error(cs, :lines, "Surovinu používá postup. Nejprve upravte jeho vazby."),
       else: cs
  end

  defp validate_ingredient_line(line, ingredients) do
    ingredient = ingredients[get_field(line, :ingredient_id)]

    cond do
      is_nil(ingredient) ->
        add_error(line, :ingredient_id, "Vyberte existující surovinu")

      ingredient.archived_at &&
          (is_nil(line.data.id) or line.data.ingredient_id != ingredient.id) ->
        add_error(line, :ingredient_id, "Surovina je archivovaná")

      not compatible?(get_field(line, :unit), ingredient.base_unit) ->
        add_error(line, :unit, "Jednotka neodpovídá surovině (#{ingredient.base_unit})")

      true ->
        line
    end
  end

  def compatible?(unit, base),
    do: {unit, base} in [{"kg", "kg"}, {"g", "kg"}, {"l", "l"}, {"ml", "l"}, {"ks", "ks"}]

  def to_base(q, unit, base) do
    cond do
      unit == base -> {:ok, q}
      {unit, base} in [{"g", "kg"}, {"ml", "l"}] -> {:ok, Decimal.div(q, 1000)}
      true -> {:error, :incompatible_unit}
    end
  end

  def settings, do: Repo.get!(Settings, 1)

  def update_settings(s, attrs) do
    s |> Settings.changeset(attrs) |> optimistic_lock(:lock_version) |> Repo.update()
  rescue
    Ecto.StaleEntryError -> {:error, :stale}
  end

  def source_url(%{source_reference: value}) when is_binary(value) do
    uri = URI.parse(value)
    if uri.scheme in ["http", "https"] and uri.host not in [nil, ""], do: value
  end

  def source_url(_), do: nil

  def format_quantity(value, unit) do
    {v, u} =
      if unit in ["kg", "l"] and Decimal.compare(value, 1) == :lt and
           Decimal.compare(value, 0) == :gt,
         do: {Decimal.mult(value, 1000), if(unit == "kg", do: "g", else: "ml")},
         else: {value, unit}

    text =
      v
      |> Decimal.round(3)
      |> Decimal.normalize()
      |> Decimal.to_string(:normal)
      |> String.replace(".", ",")

    if text == "0" and Decimal.compare(v, 0) == :gt, do: "< 0,001 #{u}", else: text <> " " <> u
  end
end
