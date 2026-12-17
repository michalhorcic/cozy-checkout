defmodule CozyCheckout.Kitchen.ShoppingListsConcurrencyTest do
  use ExUnit.Case, async: false
  import Ecto.Query
  alias Ecto.Adapters.SQL.Sandbox
  alias CozyCheckout.Repo
  alias CozyCheckout.Kitchen.{ShoppingList, ShoppingLists}
  alias CozyCheckout.Kitchen.ShoppingLists.{List, Item}

  setup do
    token = Ecto.UUID.generate()

    {list, ingredient, result} =
      Sandbox.unboxed_run(Repo, fn ->
        ingredient = CozyCheckout.RecipeFixtures.ingredient_fixture()
        {:ok, result} = ShoppingList.generate(~D[2098-01-01], ~D[2098-01-01])

        {:ok, list} =
          ShoppingLists.create(result, nil, [], %{}, token, ShoppingLists.signature(result))

        {list, ingredient, result}
      end)

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        ids = Repo.all(from l in List, where: l.creation_token == ^token, select: l.id)
        Repo.delete_all(from i in Item, where: i.shopping_list_id in ^ids)
        Repo.delete_all(from l in List, where: l.id in ^ids)
        Repo.delete_all(from i in CozyCheckout.Recipes.Ingredient, where: i.id == ^ingredient.id)

        Repo.delete_all(
          from c in CozyCheckout.Recipes.IngredientCategory,
            where: c.id == ^ingredient.category_id
        )
      end)
    end)

    %{list: list, ingredient: ingredient, result: result, token: token}
  end

  defp race(functions) do
    parent = self()

    tasks =
      Enum.map(functions, fn fun ->
        Task.async(fn ->
          send(parent, {:ready, self()})

          receive do
            :go -> Sandbox.unboxed_run(Repo, fun)
          end
        end)
      end)

    for _ <- tasks do
      receive do
        {:ready, _} -> :ok
      after
        5000 -> flunk("Task did not start")
      end
    end

    Enum.each(tasks, &send(&1.pid, :go))
    Enum.map(tasks, &Task.await(&1, 15_000))
  end

  test "concurrent creation retries return one list", %{result: result, token: token, list: list} do
    # Remove the seed to race the initial insert, including the advisory token lock.
    Sandbox.unboxed_run(Repo, fn -> Repo.delete!(list) end)

    results =
      race(
        for _ <- 1..2,
            do: fn ->
              ShoppingLists.create(result, nil, [], %{}, token, ShoppingLists.signature(result))
            end
      )

    [{:ok, first}, {:ok, second}] = results
    assert first.id == second.id
    # Cleanup follows the newly created ID too.
    Sandbox.unboxed_run(Repo, fn -> Repo.delete!(first) end)
  end

  test "concurrent additions cannot duplicate an ingredient", %{
    list: list,
    ingredient: ingredient
  } do
    attrs = %{"ingredient_id" => ingredient.id, "quantity" => "1", "unit" => "kg"}
    results = race(for _ <- 1..2, do: fn -> ShoppingLists.add_item(list.id, attrs) end)
    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    assert Enum.count(results, &match?({:error, {:duplicate, _}}, &1)) == 1
  end

  test "concurrent editors cannot silently overwrite notes", %{list: list, ingredient: ingredient} do
    {:ok, item} =
      Sandbox.unboxed_run(Repo, fn ->
        ShoppingLists.add_item(list.id, %{
          "ingredient_id" => ingredient.id,
          "quantity" => "1",
          "unit" => "kg"
        })
      end)

    results =
      race(
        for note <- ["First shop", "Second shop"],
            do: fn ->
              ShoppingLists.edit_item(list.id, item, %{
                "quantity" => "1",
                "unit" => "kg",
                "notes" => note
              })
            end
      )

    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    assert {:error, :stale} in results
  end

  test "archive serializes with adding an item", %{list: list, ingredient: ingredient} do
    results =
      race([
        fn ->
          ShoppingLists.update_list(list, %{
            archived_at: DateTime.utc_now() |> DateTime.truncate(:second)
          })
        end,
        fn ->
          ShoppingLists.add_item(list.id, %{
            "ingredient_id" => ingredient.id,
            "quantity" => "1",
            "unit" => "kg"
          })
        end
      ])

    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    assert Enum.any?(results, &(&1 in [{:error, :stale}, {:error, :archived}]))

    Sandbox.unboxed_run(Repo, fn ->
      {:ok, current} = ShoppingLists.get(list.id)

      if current.archived_at,
        do: assert(current.items == []),
        else: assert(length(current.items) == 1)
    end)
  end
end
