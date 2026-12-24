defmodule CozyCheckout.Inventory.BarStockValuation do
  @moduledoc "Proportional potential revenue, using a reference portion in ml or pieces."
  import Ecto.Query
  alias CozyCheckout.{Catalog.Pricelist, Repo}

  def snapshot(product) do
    date = Date.utc_today()

    prices =
      from(p in Pricelist,
        where: p.product_id == ^product.id and p.active and is_nil(p.deleted_at),
        where: p.valid_from <= ^date and (is_nil(p.valid_to) or p.valid_to >= ^date),
        order_by: [desc: p.valid_from, desc: p.inserted_at, desc: p.id]
      )
      |> Repo.all()

    case reference(product, prices, date) do
      nil ->
        %{valuation_status: "unpriced"}

      %{price: price, amount: amount} ->
        %{valuation_status: "priced", valuation_price: price, valuation_amount: amount}
    end
  end

  # Old ceník records need not still be active, but must cover the movement date.
  def reference(product, prices, date) do
    case Enum.find(prices, fn p ->
           Date.compare(p.valid_from, date) != :gt and
             (is_nil(p.valid_to) or Date.compare(p.valid_to, date) != :lt)
         end) do
      nil -> nil
      price -> portion(product, price)
    end
  end

  defp portion(product, %{price_tiers: tiers}) when is_list(tiers) and tiers != [] do
    tiers = Enum.sort_by(tiers, &Decimal.new(to_string(&1["unit_amount"])), {:asc, Decimal})
    amount = product.bar_reference_amount

    tier =
      if amount,
        do: Enum.find(tiers, &Decimal.equal?(amount, Decimal.new(to_string(&1["unit_amount"])))),
        else: hd(tiers)

    if tier do
      %{
        price: Decimal.new(to_string(tier["price"])),
        amount: Decimal.new(to_string(tier["unit_amount"]))
      }
    end
  end

  defp portion(%{unit: unit}, %{price: price})
       when unit not in ["ml", "L", "cl"] and not is_nil(price),
       do: %{price: price, amount: Decimal.new(1)}

  defp portion(_product, _price), do: nil
end
