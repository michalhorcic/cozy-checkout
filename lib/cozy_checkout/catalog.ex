defmodule CozyCheckout.Catalog do
  @moduledoc """
  The Catalog context.
  """

  import Ecto.Query, warn: false
  alias CozyCheckout.Repo

  alias CozyCheckout.Catalog.{Category, PosProductShortcut, Product, Pricelist}

  ## Categories

  @doc """
  Returns the list of categories.
  """
  def list_categories do
    Category
    |> where([c], is_nil(c.deleted_at))
    |> order_by([c], asc: c.order, asc: c.name)
    |> Repo.all()
  end

  @doc """
  Gets a single category.
  """
  def get_category!(id) do
    Category
    |> where([c], is_nil(c.deleted_at))
    |> Repo.get!(id)
  end

  @doc """
  Creates a category.
  """
  def create_category(attrs \\ %{}) do
    # If order is not provided, set it to max order + 1
    attrs =
      if Map.has_key?(attrs, "order") || Map.has_key?(attrs, :order) do
        attrs
      else
        max_order =
          Category
          |> where([c], is_nil(c.deleted_at))
          |> select([c], max(c.order))
          |> Repo.one()

        next_order = if max_order, do: max_order + 1, else: 1
        Map.put(attrs, :order, next_order)
      end

    %Category{}
    |> Category.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a category.
  """
  def update_category(%Category{} = category, attrs) do
    category
    |> Category.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a category (soft delete).
  """
  def delete_category(%Category{} = category) do
    category
    |> Ecto.Changeset.change(deleted_at: DateTime.utc_now() |> DateTime.truncate(:second))
    |> Repo.update()
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking category changes.
  """
  def change_category(%Category{} = category, attrs \\ %{}) do
    Category.changeset(category, attrs)
  end

  ## Products

  @doc """
  Returns the list of products.
  """
  def list_products do
    Product
    |> where([p], is_nil(p.deleted_at))
    |> preload([:category, :image])
    |> order_by([p], p.name)
    |> Repo.all()
  end

  def list_products_by_ids(ids) do
    Product
    |> where([p], p.id in ^ids and is_nil(p.deleted_at))
    |> preload([:category, :image])
    |> Repo.all()
  end

  def list_pos_products do
    Product
    |> where([p], is_nil(p.deleted_at) and p.active == true and p.visible_in_pos == true)
    |> preload([:category, :image])
    |> order_by([p], p.name)
    |> Repo.all()
  end

  def list_pos_shortcuts do
    PosProductShortcut
    |> join(:inner, [s], p in assoc(s, :product))
    |> where(
      [s, p],
      is_nil(s.deleted_at) and is_nil(p.deleted_at) and p.active and p.visible_in_pos
    )
    |> order_by([s, _p], asc: s.position, asc: s.inserted_at)
    |> preload([_s, p], product: {p, [:category, :image]})
    |> Repo.all()
  end

  def list_pos_shortcuts_for_admin do
    PosProductShortcut
    |> where([s], is_nil(s.deleted_at))
    |> order_by([s], asc: s.position, asc: s.inserted_at)
    |> preload(product: [:category, :image])
    |> Repo.all()
  end

  def next_pos_shortcut_position do
    max_position =
      PosProductShortcut
      |> where([s], is_nil(s.deleted_at))
      |> select([s], max(s.position))
      |> Repo.one()

    if max_position, do: max_position + 1, else: 0
  end

  def get_pos_shortcut!(id) do
    PosProductShortcut
    |> where([s], is_nil(s.deleted_at))
    |> preload(product: [:category, :image])
    |> Repo.get!(id)
  end

  def create_pos_shortcut(attrs \\ %{}) do
    attrs =
      if Map.has_key?(attrs, "position") || Map.has_key?(attrs, :position) do
        attrs
      else
        Map.put(attrs, :position, next_pos_shortcut_position())
      end

    %PosProductShortcut{}
    |> PosProductShortcut.changeset(attrs)
    |> validate_pos_shortcut_amount()
    |> Repo.insert()
  end

  def update_pos_shortcut(%PosProductShortcut{} = shortcut, attrs) do
    shortcut
    |> PosProductShortcut.changeset(attrs)
    |> validate_pos_shortcut_amount()
    |> Repo.update()
  end

  def delete_pos_shortcut(%PosProductShortcut{} = shortcut) do
    shortcut
    |> Ecto.Changeset.change(deleted_at: DateTime.utc_now() |> DateTime.truncate(:second))
    |> Repo.update()
  end

  def change_pos_shortcut(%PosProductShortcut{} = shortcut, attrs \\ %{}) do
    PosProductShortcut.changeset(shortcut, attrs)
  end

  defp validate_pos_shortcut_amount(changeset) do
    product_id = Ecto.Changeset.get_field(changeset, :product_id)
    unit_amount = Ecto.Changeset.get_field(changeset, :unit_amount)

    if product_id && unit_amount do
      case Repo.get(Product, product_id) do
        %Product{default_unit_amounts: encoded_amounts} ->
          amount_is_predefined? =
            case Jason.decode(encoded_amounts || "[]") do
              {:ok, amounts} when is_list(amounts) ->
                Enum.any?(amounts, fn
                  amount when is_number(amount) ->
                    Decimal.equal?(Decimal.new(to_string(amount)), unit_amount)

                  _ ->
                    false
                end)

              _ ->
                false
            end

          if amount_is_predefined? do
            changeset
          else
            Ecto.Changeset.add_error(
              changeset,
              :unit_amount,
              "must be a preset amount for this product"
            )
          end

        nil ->
          changeset
      end
    else
      changeset
    end
  end

  def list_trackable_products do
    Product
    |> where([p], is_nil(p.deleted_at) and p.track_stock == true)
    |> preload(:category)
    |> order_by([p], p.name)
    |> Repo.all()
  end

  def list_pos_categories do
    Category
    |> where([c], is_nil(c.deleted_at) and c.visible_in_pos == true)
    |> order_by([c], asc: c.order, asc: c.name)
    |> Repo.all()
  end

  @doc """
  Returns paginated, filtered products with Flop.
  Supports custom filters for product name search.
  """
  def list_products_with_flop(params \\ %{}) do
    base_query =
      Product
      |> where([p], is_nil(p.deleted_at))
      |> join(:left, [p], c in assoc(p, :category), as: :category)
      |> preload([p, category: c],
        category: c,
        image: ^CozyCheckout.ProductImages.metadata_query()
      )
      |> order_by([p], asc: p.name)

    # Apply custom filters
    query = base_query |> apply_product_name_filter(params) |> apply_missing_image_filter(params)

    Flop.validate_and_run(query, params, for: Product)
  end

  defp apply_missing_image_filter(query, %{"without_image" => "true"}) do
    from p in query,
      left_join: i in CozyCheckout.ProductImages.Image,
      on: i.product_id == p.id,
      where: is_nil(i.id)
  end

  defp apply_missing_image_filter(query, _), do: query

  # Filter by product name (partial match, case-insensitive)
  defp apply_product_name_filter(query, %{"product_name" => name})
       when is_binary(name) and name != "" do
    search_pattern = "%#{name}%"
    where(query, [p], ilike(p.name, ^search_pattern))
  end

  defp apply_product_name_filter(query, _params), do: query

  @doc """
  Preload categories for a list of products.
  """
  def preload_categories(products) do
    Repo.preload(products, :category)
  end

  @doc """
  Gets a single product.
  """
  def get_product!(id) do
    Product
    |> where([p], is_nil(p.deleted_at))
    |> preload([:category, :image])
    |> Repo.get!(id)
  end

  @doc """
  Creates a product.
  """
  def create_product(attrs \\ %{}) do
    %Product{}
    |> Product.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a product.
  """
  def update_product(%Product{} = product, attrs) do
    Repo.transaction(fn ->
      current = Repo.one!(from p in Product, where: p.id == ^product.id, lock: "FOR UPDATE")
      changeset = Product.changeset(current, attrs)

      changed? =
        Enum.any?(
          [:name, :image_description, :active, :visible_in_pos, :category_id],
          &Ecto.Changeset.changed?(changeset, &1)
        )

      changeset =
        if changed?,
          do: Ecto.Changeset.put_change(changeset, :image_request_id, Ecto.UUID.generate()),
          else: changeset

      case Repo.update(changeset) do
        {:ok, updated} ->
          if changed?, do: CozyCheckout.ProductImages.invalidate_locked(product.id)
          updated

        {:error, changeset} ->
          Repo.rollback(changeset)
      end
    end)
  end

  @doc """
  Deletes a product (soft delete).
  """
  def delete_product(%Product{} = product) do
    Repo.transaction(fn ->
      current = Repo.one!(from p in Product, where: p.id == ^product.id, lock: "FOR UPDATE")
      CozyCheckout.ProductImages.invalidate_locked(product.id)

      current
      |> Ecto.Changeset.change(
        deleted_at: DateTime.utc_now(:second),
        image_request_id: Ecto.UUID.generate()
      )
      |> Repo.update!()
    end)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking product changes.
  """
  def change_product(%Product{} = product, attrs \\ %{}) do
    Product.changeset(product, attrs)
  end

  ## Pricelists

  @doc """
  Returns the list of pricelists.
  """
  def list_pricelists do
    Pricelist
    |> where([p], is_nil(p.deleted_at))
    |> preload(:product)
    |> order_by([p], desc: p.valid_from)
    |> Repo.all()
  end

  @doc """
  Returns paginated, filtered pricelists with Flop.
  Supports custom filters for product name and category.
  """
  def list_pricelists_with_flop(params \\ %{}) do
    base_query =
      Pricelist
      |> where([pl], is_nil(pl.deleted_at))
      |> join(:left, [pl], p in assoc(pl, :product), as: :product)
      |> join(:left, [pl, product: p], c in assoc(p, :category), as: :category)
      |> preload([pl, product: p, category: c], product: {p, category: c})
      |> order_by([pl], desc: pl.valid_from)

    # Apply custom filters
    query =
      base_query
      |> apply_pricelist_product_name_filter(params)
      |> apply_pricelist_category_filter(params)

    Flop.validate_and_run(query, params, for: Pricelist)
  end

  # Filter by product name (partial match, case-insensitive)
  defp apply_pricelist_product_name_filter(query, %{"product_name" => name})
       when is_binary(name) and name != "" do
    search_pattern = "%#{name}%"
    where(query, [pl, product: p], ilike(p.name, ^search_pattern))
  end

  defp apply_pricelist_product_name_filter(query, _params), do: query

  # Filter by category
  defp apply_pricelist_category_filter(query, %{"category_id" => category_id})
       when is_binary(category_id) and category_id != "" do
    where(query, [pl, product: p], p.category_id == ^category_id)
  end

  defp apply_pricelist_category_filter(query, _params), do: query

  @doc """
  Gets a single pricelist.
  """
  def get_pricelist!(id) do
    Pricelist
    |> where([p], is_nil(p.deleted_at))
    |> preload(:product)
    |> Repo.get!(id)
  end

  @doc """
  Gets the active pricelist for a product on a given date.
  """
  def get_active_pricelist_for_product(product_id, date \\ Date.utc_today()) do
    Pricelist
    |> where([p], p.product_id == ^product_id)
    |> where([p], is_nil(p.deleted_at))
    |> where([p], p.active == true)
    |> where([p], p.valid_from <= ^date)
    |> where([p], is_nil(p.valid_to) or p.valid_to >= ^date)
    |> order_by([p], desc: p.valid_from)
    |> limit(1)
    |> Repo.one()
  end

  @doc """
  Gets the price for a product with a specific unit amount.
  Returns {:ok, price, vat_rate, pricelist} if found, {:error, reason} otherwise.
  """
  def get_price_for_product(product_id, unit_amount, date \\ Date.utc_today()) do
    case get_active_pricelist_for_product(product_id, date) do
      nil ->
        {:error, :no_active_pricelist}

      pricelist ->
        case Pricelist.get_price_for_amount(pricelist, unit_amount) do
          {:ok, price} ->
            {:ok, price, pricelist.vat_rate, pricelist}

          {:error, :no_price_for_amount} ->
            product = Repo.get(Product, product_id)

            if pricelist.price && not has_default_unit_amounts?(product) do
              {:ok, pricelist.price, pricelist.vat_rate, pricelist}
            else
              {:error, :no_price_for_amount}
            end
        end
    end
  end

  defp has_default_unit_amounts?(%Product{default_unit_amounts: amounts})
       when is_binary(amounts) do
    case Jason.decode(amounts) do
      {:ok, [_ | _]} -> true
      _ -> false
    end
  end

  defp has_default_unit_amounts?(_product), do: false

  @doc """
  Creates a pricelist.
  """
  def create_pricelist(attrs \\ %{}) do
    %Pricelist{}
    |> Pricelist.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a pricelist.
  """
  def update_pricelist(%Pricelist{} = pricelist, attrs) do
    pricelist
    |> Pricelist.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a pricelist (soft delete).
  """
  def delete_pricelist(%Pricelist{} = pricelist) do
    pricelist
    |> Ecto.Changeset.change(deleted_at: DateTime.utc_now() |> DateTime.truncate(:second))
    |> Repo.update()
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking pricelist changes.
  """
  def change_pricelist(%Pricelist{} = pricelist, attrs \\ %{}) do
    Pricelist.changeset(pricelist, attrs)
  end

  @doc """
  Gets all active pricelists grouped by category for printing.
  Only includes pricelists that are active and valid for today.
  Returns a list of {category, products_with_pricelists} tuples.

  ## Parameters
  - category_ids: List of category IDs to filter by (if empty, returns empty list)
  - date: The date to check validity against (defaults to today)
  """
  def get_active_pricelists_for_print(category_ids, date \\ Date.utc_today()) do
    # Return empty if no categories selected
    if category_ids == [] do
      []
    else
      # Get all active pricelists valid for the given date
      pricelists =
        Pricelist
        |> where([p], is_nil(p.deleted_at))
        |> where([p], p.active == true)
        |> where([p], p.valid_from <= ^date)
        |> where([p], is_nil(p.valid_to) or p.valid_to >= ^date)
        |> preload([p], product: [:category, :image])
        |> order_by([p], desc: p.valid_from)
        |> Repo.all()

      # Group by product (take most recent pricelist per product)
      pricelists_by_product =
        pricelists
        |> Enum.group_by(& &1.product_id)
        |> Enum.map(fn {_product_id, pricelists} ->
          # Take the most recent pricelist for this product
          List.first(pricelists)
        end)
        |> Enum.filter(&(&1.product != nil))
        |> Enum.filter(&(&1.product.active == true))
        |> Enum.filter(fn pricelist ->
          # Filter by selected categories
          pricelist.product.category_id in category_ids
        end)

      # Group by category
      pricelists_by_product
      |> Enum.group_by(& &1.product.category)
      |> Enum.sort_by(fn {category, _} ->
        if category do
          {category.order, category.name}
        else
          {999_999, ""}
        end
      end)
      |> Enum.map(fn {category, pricelists} ->
        # Sort products alphabetically with Czech collation support
        sorted_pricelists =
          Enum.sort(pricelists, &compare_czech_names(&1.product.name, &2.product.name))

        {category, sorted_pricelists}
      end)
    end
  end

  @doc """
  Returns all active products that have pricing issues.
  Returns a map with three keys:
  - :no_prices - products with no pricelists at all
  - :expired_prices - products with pricelists that are not valid for today
  - :incomplete_tiers - products with default_unit_amounts that don't have prices for all tiers
  """
  def get_products_with_pricing_issues(date \\ Date.utc_today()) do
    %{
      no_prices: get_products_without_prices(),
      expired_prices: get_products_with_expired_prices(date),
      incomplete_tiers: get_products_with_incomplete_tiers(date)
    }
  end

  @doc """
  Returns active products that have no pricelists at all.
  """
  def get_products_without_prices do
    from(p in Product,
      left_join: pl in Pricelist,
      on: pl.product_id == p.id and is_nil(pl.deleted_at),
      where: is_nil(p.deleted_at),
      where: p.active == true,
      where: is_nil(pl.id),
      preload: [:category],
      order_by: [asc: p.name]
    )
    |> Repo.all()
  end

  @doc """
  Returns active products whose pricelists are not valid for the given date.
  This includes products with only expired or future pricelists.
  """
  def get_products_with_expired_prices(date \\ Date.utc_today()) do
    # Get products that have pricelists but none valid for today
    products_with_invalid_prices =
      from(p in Product,
        join: pl in Pricelist,
        on: pl.product_id == p.id and is_nil(pl.deleted_at),
        where: is_nil(p.deleted_at),
        where: p.active == true,
        group_by: p.id,
        having:
          fragment(
            "COUNT(CASE WHEN ? <= ? AND (? IS NULL OR ? >= ?) THEN 1 END) = 0",
            pl.valid_from,
            ^date,
            pl.valid_to,
            pl.valid_to,
            ^date
          ),
        select: p.id
      )
      |> Repo.all()

    # Fetch full product data with preloads
    from(p in Product,
      where: p.id in ^products_with_invalid_prices,
      preload: [
        :category,
        pricelists:
          ^from(pl in Pricelist,
            where: is_nil(pl.deleted_at),
            order_by: [desc: pl.valid_to]
          )
      ],
      order_by: [asc: p.name]
    )
    |> Repo.all()
  end

  @doc """
  Returns active products with default_unit_amounts that don't have prices for all tiers.
  Only considers pricelists that are valid for the given date.
  """
  def get_products_with_incomplete_tiers(date \\ Date.utc_today()) do
    products =
      from(p in Product,
        where: is_nil(p.deleted_at),
        where: p.active == true,
        where: not is_nil(p.default_unit_amounts),
        where: p.default_unit_amounts != "" and p.default_unit_amounts != "[]",
        preload: [
          :category,
          pricelists:
            ^from(pl in Pricelist,
              where: is_nil(pl.deleted_at),
              where: pl.valid_from <= ^date,
              where: is_nil(pl.valid_to) or pl.valid_to >= ^date
            )
        ]
      )
      |> Repo.all()

    # Filter products that have missing tier prices
    Enum.filter(products, fn product ->
      # Parse the default_unit_amounts from JSON string
      required_amounts =
        case Jason.decode(product.default_unit_amounts || "[]") do
          {:ok, amounts} when is_list(amounts) -> amounts
          _ -> []
        end

      # Skip if no required amounts
      if required_amounts == [] do
        false
      else
        case product.pricelists do
          [] ->
            true

          pricelists ->
            # Check if any pricelist has all required tiers
            has_complete_pricing =
              Enum.any?(pricelists, fn pricelist ->
                configured_amounts =
                  Enum.map(pricelist.price_tiers || [], fn tier ->
                    tier["unit_amount"] || tier[:unit_amount]
                  end)

                missing_amounts = required_amounts -- configured_amounts
                length(missing_amounts) == 0
              end)

            !has_complete_pricing
        end
      end
    end)
  end

  # Private helper for Czech alphabet-aware string comparison
  defp compare_czech_names(a, b) do
    normalize_czech(a) <= normalize_czech(b)
  end

  # Normalize strings for Czech collation by replacing special characters
  # with sortable equivalents that maintain proper Czech alphabetical order
  defp normalize_czech(string) do
    string
    |> String.downcase()
    |> String.replace("á", "a\x01")
    |> String.replace("č", "c\x01")
    |> String.replace("ď", "d\x01")
    |> String.replace("é", "e\x01")
    |> String.replace("ě", "e\x02")
    |> String.replace("í", "i\x01")
    |> String.replace("ň", "n\x01")
    |> String.replace("ó", "o\x01")
    |> String.replace("ř", "r\x01")
    |> String.replace("š", "s\x01")
    |> String.replace("ť", "t\x01")
    |> String.replace("ú", "u\x01")
    |> String.replace("ů", "u\x02")
    |> String.replace("ý", "y\x01")
    |> String.replace("ž", "z\x01")
  end
end
