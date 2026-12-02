defmodule CozyCheckout.KitchenConversionSuggestionsTest do
  use ExUnit.Case, async: true
  alias CozyCheckout.KitchenCosts.{ConversionSuggestions, UnitConversion}

  defp ingredient(name, unit), do: %{name: name, base_unit: unit}

  test "unambiguous package name supplies a documented proposal without rewriting receipt facts" do
    line = %{"source_name" => "Máslo značka 250 g", "quantity" => "3", "unit" => "ks"}
    proposal = ConversionSuggestions.suggest(line, ingredient("Máslo", "kg"))
    assert proposal["origin"] == "document"
    assert proposal["evidence"] =~ line["source_name"]
    assert Decimal.equal?(Decimal.new(proposal["factor"]), Decimal.new("0.25"))
    assert {:ok, result} = UnitConversion.calculate(Map.put(line, "conversion", proposal), "kg")
    assert Decimal.equal?(result, Decimal.new("0.75"))
    refute Map.has_key?(proposal, "approval")
    assert line["quantity"] == "3"

    decimal = Map.put(line, "source_name", "Balení 0,25 KG")
    assert ConversionSuggestions.suggest(decimal, ingredient("Máslo", "kg"))["factor"] == "0.25"
  end

  test "ambiguous names, multipacks and conflicting packaging do not create documented factors" do
    for name <- [
          "Máslo",
          "Máslo 2 × 250 g",
          "Máslo 2x250g",
          "Máslo 200 až 250g",
          "Máslo 4ks 250g",
          "Máslo 200–250 g",
          "Máslo 250g + 50g",
          "Máslo 0g"
        ] do
      line = %{"source_name" => name, "quantity" => "2", "unit" => "ks"}
      assert ConversionSuggestions.suggest(line, ingredient("Máslo", "kg")) == nil
    end

    line = %{
      "source_name" => "Máslo 250g",
      "quantity" => "2",
      "unit" => "ks",
      "package_quantity" => "200"
    }

    assert ConversionSuggestions.suggest(line, ingredient("Máslo", "kg")) == nil
  end

  test "typical estimates are explicit, conservative and work in both conversion directions" do
    for {name, source, target, quantity, expected} <- [
          {"Vejce", "ks", "kg", "10", "0.6"},
          {"Vejce", "kg", "ks", "0.6", "10"},
          {"Mléko", "ml", "kg", "1000", "1.03"},
          {"Řepkový olej", "kg", "l", "0.92", "1"}
        ] do
      line = %{"source_name" => name, "quantity" => quantity, "unit" => source}
      proposal = ConversionSuggestions.suggest(line, ingredient(name, target))
      assert proposal["origin"] == "typical_estimate"
      assert proposal["measurement"] == "estimate"
      assert proposal["explanation"] =~ "Pracovní odhad"
      refute Map.has_key?(proposal, "approval")

      assert {:ok, result} =
               UnitConversion.calculate(Map.put(line, "conversion", proposal), target)

      assert Decimal.equal?(result, Decimal.new(expected))
    end
  end

  test "unknown and composite ingredients never receive a generic water density" do
    line = %{"quantity" => "1", "unit" => "l"}

    for name <- ["Omáčka", "Vejce v prášku", "Kokosové mléko", "Olejová marináda"] do
      assert ConversionSuggestions.suggest(line, ingredient(name, "kg")) == nil
    end

    assert ConversionSuggestions.suggest(
             %{"quantity" => "1", "unit" => "ks"},
             ingredient("Mléko", "l")
           ) == nil
  end
end
