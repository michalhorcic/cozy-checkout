defmodule CozyCheckout.Kitchen.ShoppingLists do
  @moduledoc "Shared saved shopping snapshots. All item writes serialize with archival on the header."
  import Ecto.Query
  import Ecto.Changeset, only: [optimistic_lock: 2, change: 2]
  alias CozyCheckout.{Repo, Recipes}
  alias CozyCheckout.Kitchen.ShoppingList
  alias CozyCheckout.Kitchen.ShoppingLists.{List, Item}

  def get(id) do
    with {:ok, id} <- Ecto.UUID.cast(id), %List{} = list <- Repo.get(List, id) do
      {:ok,
       Repo.preload(list,
         items: from(i in Item, order_by: [asc: i.category, asc: i.name, asc: i.id])
       )}
    else
      _ -> {:error, :not_found}
    end
  end

  def list(archived \\ false, search \\ "") do
    counts =
      from i in Item,
        where: is_nil(i.deleted_at) and is_nil(i.checked_at),
        group_by: i.shopping_list_id,
        select: %{id: i.shopping_list_id, remaining: count(i.id)}

    Repo.all(
      from l in List,
        left_join: c in subquery(counts),
        on: c.id == l.id,
        where: is_nil(l.archived_at) == ^(not archived),
        order_by: [desc: l.updated_at, desc: l.id],
        select: {l, coalesce(c.remaining, 0)}
    )
    |> Enum.filter(fn {l, _} ->
      String.contains?(Recipes.normalize(l.name), Recipes.normalize(search))
    end)
  end

  def signature(result) do
    :crypto.hash(:sha256, result |> snapshot() |> Jason.encode!())
    |> Base.url_encode64(padding: false)
  end

  def create(result, booking_id, excluded, checks, token, expected_signature) do
    Repo.transaction(fn ->
      # Serializing on the token also covers retries while the first request is still in flight.
      Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [token])

      case Repo.get_by(List, creation_token: token) do
        %List{} = existing ->
          existing

        nil ->
          original =
            case recalculate(result, booking_id) do
              {:ok, value} -> value
              {:error, :invalid_variant} -> Repo.rollback(:changed_sources)
              {:error, reason} -> Repo.rollback(reason)
            end

          current = ShoppingList.exclude_recipes(original, excluded)
          if signature(current) != expected_signature, do: Repo.rollback(:changed_sources)
          booking_id = if Map.has_key?(original, :variant), do: nil, else: booking_id
          booking = Enum.find(original.booking_options, &(&1.id == booking_id))
          label = source_label(original, booking)
          recipes = original.meal_services |> Enum.flat_map(& &1.recipes) |> Enum.uniq_by(& &1.id)

          data =
            snapshot(current)
            |> Map.delete("rows")
            |> Map.put("booking_id", if(booking_id in [nil, ""], do: nil, else: booking_id))
            |> Map.put("booking_label", label)
            |> Map.put(
              "excluded_recipes",
              for(r <- recipes, r.id in excluded, do: %{"id" => r.id, "name" => r.name})
            )

          list =
            insert!(
              List.changeset(%List{}, %{
                name:
                  String.slice(
                    "Nákup #{ShoppingList.period_label(current)} · #{label}",
                    0,
                    200
                  ),
                start_date: current.start_date,
                end_date: current.end_date,
                booking_id: if(booking_id in [nil, ""], do: nil, else: booking_id),
                snapshot: data,
                creation_token: token
              })
            )

          Enum.each(current.rows, fn row ->
            insert!(
              Item.changeset(
                %Item{},
                Map.merge(item_snapshot(row), %{
                  shopping_list_id: list.id,
                  ingredient_id: row.id,
                  quantity: row.buy_quantity,
                  checked_at: if(row.buy_quantity && checks[row.id] == row.fingerprint, do: now())
                })
              )
            )
          end)

          list
      end
    end)
  end

  defp recalculate(%{variant: variant, adults: adults, children: children}, _booking_id),
    do: ShoppingList.generate_variant(variant.id, adults, children)

  defp recalculate(result, booking_id),
    do: ShoppingList.generate(result.start_date, result.end_date, booking_id)

  defp source_label(%{variant: variant, adults: adults, children: children}, _booking),
    do: "#{variant.name} · #{adults} dospělých + #{children} dětí"

  defp source_label(_, booking),
    do: if(booking, do: booking.guest.name, else: "Všechny skupiny")

  def period_label(%{snapshot: %{"menu" => %{"days" => days}}}), do: "#{days} dnů menu"
  def period_label(list), do: ShoppingList.period_label(list)

  def source_date_label(%{"day_number" => day}) when is_integer(day), do: "Den #{day}"

  def source_date_label(%{"date" => date}) when is_binary(date),
    do: date |> Date.from_iso8601!() |> ShoppingList.date_label()

  def source_date_label(_), do: nil

  def update_list(list, attrs) do
    Repo.transaction(fn ->
      current = lock_list!(list.id, true)
      if current.lock_version != list.lock_version, do: Repo.rollback(:stale)
      if current.archived_at && attrs != %{archived_at: nil}, do: Repo.rollback(:archived)

      current
      |> List.changeset(Map.take(attrs, [:name, :archived_at]))
      |> optimistic_lock(:lock_version)
      |> update!()
    end)
  end

  def edit_item(list_id, item, attrs) do
    mutate(list_id, fn ->
      current = Repo.get_by(Item, id: item.id, shopping_list_id: list_id)
      if is_nil(current), do: Repo.rollback(:not_found)
      if current.lock_version != item.lock_version, do: Repo.rollback(:stale)
      if current.deleted_at && not Map.has_key?(attrs, "restore"), do: Repo.rollback(:removed)

      attrs =
        cond do
          attrs["restore"] ->
            %{deleted_at: nil}

          attrs["remove"] ->
            %{deleted_at: now()}

          Map.has_key?(attrs, "checked") ->
            %{checked_at: if(attrs["checked"] == true, do: current.checked_at || now())}

          true ->
            q = quantity!(attrs["quantity"], attrs["unit"], current.base_unit)

            %{
              quantity: q,
              notes: attrs["notes"],
              checked_at:
                if(current.quantity && Decimal.equal?(q, current.quantity),
                  do: current.checked_at
                )
            }
        end

      current |> Item.changeset(attrs) |> optimistic_lock(:lock_version) |> update!()
    end)
  end

  def add_item(list_id, attrs, new_ingredient \\ nil) do
    mutate(list_id, fn ->
      ingredient =
        if new_ingredient do
          case Recipes.create_ingredient(new_ingredient) do
            {:ok, ingredient} -> ingredient
            {:error, error} -> Repo.rollback(error)
          end
        else
          case Ecto.UUID.cast(attrs["ingredient_id"]) do
            {:ok, id} ->
              Repo.one(
                from i in Recipes.Ingredient,
                  where: i.id == ^id,
                  lock: "FOR SHARE",
                  preload: :category
              )

            _ ->
              nil
          end
        end

      if is_nil(ingredient) || ingredient.archived_at, do: Repo.rollback(:ingredient_unavailable)

      existing =
        Repo.one(
          from i in Item,
            where: i.shopping_list_id == ^list_id and i.ingredient_id == ^ingredient.id,
            order_by: [asc_nulls_first: i.deleted_at],
            limit: 1
        )

      if existing, do: Repo.rollback({:duplicate, existing.id})
      q = quantity!(attrs["quantity"], attrs["unit"], ingredient.base_unit)

      insert!(
        Item.changeset(%Item{}, %{
          shopping_list_id: list_id,
          ingredient_id: ingredient.id,
          name: ingredient.name,
          category: ingredient.category.name,
          base_unit: ingredient.base_unit,
          snapshot: %{"version" => 1, "manual" => true},
          quantity: q,
          notes: attrs["notes"]
        })
      )
    end)
  end

  defp mutate(list_id, fun) do
    Repo.transaction(fn ->
      list = lock_list!(list_id, false)
      value = fun.()
      # Timestamps have second precision. Even when unchanged, every item write
      # must increment the header version so a stale archive cannot succeed.
      list
      |> change(updated_at: now())
      |> optimistic_lock(:lock_version)
      |> Repo.update!(force: true)

      value
    end)
  rescue
    Ecto.StaleEntryError -> {:error, :stale}
  end

  defp lock_list!(id, allow_archived) do
    case Repo.one(from l in List, where: l.id == ^id, lock: "FOR UPDATE") do
      nil ->
        Repo.rollback(:not_found)

      list ->
        if list.archived_at && not allow_archived, do: Repo.rollback(:archived)
        list
    end
  end

  defp quantity!(text, unit, base) do
    parsed =
      if is_binary(text),
        do: Decimal.parse(String.replace(String.trim(text), ",", ".")),
        else: :error

    with {%Decimal{coef: coef} = q, ""} when is_integer(coef) <- parsed,
         true <- Decimal.compare(q, 0) == :gt,
         {:ok, value} <- Recipes.to_base(q, unit, base),
         true <- base != "ks" || Decimal.equal?(value, Decimal.round(value, 0)) do
      value
    else
      _ -> Repo.rollback(:invalid_quantity)
    end
  end

  defp insert!(cs), do: unwrap(Repo.insert(cs))
  defp update!(cs), do: unwrap(Repo.update(cs))
  defp unwrap({:ok, value}), do: value
  defp unwrap({:error, error}), do: Repo.rollback(error)
  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
  defp iso_date(nil), do: nil
  defp iso_date(date), do: Date.to_iso8601(date)
  defp decimal(nil), do: nil
  defp decimal(value), do: Decimal.to_string(value, :normal)

  defp item_snapshot(row) do
    %{
      name: row.ingredient.name,
      category: row.ingredient.category.name,
      base_unit: row.unit,
      snapshot: %{
        "version" => 1,
        "incomplete" => is_nil(row.buy_quantity),
        "consumption" => decimal(row.quantity),
        "recommended" => decimal(row.buy_quantity),
        "purchase_mode" => row.ingredient.purchase_mode,
        "package_size" => decimal(row.ingredient.package_size),
        "packages" => decimal(row.packages),
        "fingerprint" => row.fingerprint,
        "sources" =>
          Enum.map(row.sources, fn s ->
            %{
              "recipe_id" => s.recipe.id,
              "recipe" => s.recipe.name,
              "booking_id" => s.booking && s.booking.id,
              "menu_item_id" => s.item.id,
              "booking" => s.booking && s.booking.guest.name,
              "date" => iso_date(s.date),
              "day_number" => Map.get(s.item, :day_number),
              "meal_type" => s.meal_type,
              "quantity" => decimal(s.quantity),
              "adults" => s.adults,
              "children" => s.children,
              "effective" => decimal(s.effective),
              "factor" => decimal(s.factor)
            }
          end)
      }
    }
  end

  defp snapshot(result) do
    %{
      "version" => 1,
      "from" => iso_date(result.start_date),
      "to" => iso_date(result.end_date),
      "menu" => menu_snapshot(result),
      "buffet" => result.buffet?,
      "services" => result.services,
      "covered_services" => result.covered_services,
      "portions" => result.portions,
      "groups" => result.groups,
      "rows" => Enum.map(result.rows, &item_snapshot/1),
      "issues" =>
        Enum.map(result.issues, fn issue ->
          %{
            "message" => issue.message,
            "booking" => if(issue.booking, do: issue.booking.guest.name),
            "ingredient" => if(issue.ingredient, do: issue.ingredient.name),
            "date" => if(issue.item, do: iso_date(Map.get(issue.item, :date))),
            "day_number" => if(issue.item, do: Map.get(issue.item, :day_number)),
            "meal_type" => if(issue.item, do: issue.item.meal_type)
          }
        end)
    }
  end

  defp menu_snapshot(%{variant: variant, adults: adults, children: children}) do
    %{
      "id" => variant.id,
      "name" => variant.name,
      "days" => variant.days,
      "adults" => adults,
      "children" => children
    }
  end

  defp menu_snapshot(_), do: nil

  def print_selection(list, all \\ false) do
    rows =
      for item <- list.items, is_nil(item.deleted_at), all || is_nil(item.checked_at) do
        %{
          id: item.id,
          unit: item.base_unit,
          buy_quantity: item.quantity,
          packages: nil,
          notes: item.notes,
          ingredient: %{name: item.name, category: %{name: item.category}, purchase_mode: nil}
        }
      end

    issues =
      Enum.map(list.snapshot["issues"], fn issue ->
        %{
          message:
            Enum.join(
              Enum.reject(
                [
                  issue["booking"],
                  source_date_label(issue),
                  issue["ingredient"],
                  issue["message"]
                ],
                &is_nil/1
              ),
              ": "
            ),
          booking: nil,
          item: nil,
          ingredient: nil
        }
      end)

    %{
      title: list.name,
      result: %{
        period_label: period_label(list),
        start_date: list.start_date,
        end_date: list.end_date,
        buffet?: list.snapshot["buffet"],
        issues: issues
      },
      rows: rows,
      booking_label: list.snapshot["booking_label"],
      excluded_names: Enum.map(list.snapshot["excluded_recipes"], & &1["name"]),
      filters: %{print_unchecked: not all, mode: "", category: "", search: ""}
    }
  end
end
