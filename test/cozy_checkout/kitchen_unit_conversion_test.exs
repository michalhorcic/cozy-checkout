defmodule CozyCheckout.KitchenUnitConversionTest do
  use ExUnit.Case, async: true
  alias CozyCheckout.KitchenCosts.UnitConversion, as: C

  defp line(quantity, unit, kind, factor) do
    %{
      "quantity" => quantity,
      "unit" => unit,
      "conversion" => %{
        "kind" => kind,
        "factor" => factor,
        "measurement" => "estimate",
        "explanation" => "Test"
      }
    }
  end

  test "all receipt directions share Decimal calculations and preserve fractional pieces" do
    for {q, u, target, kind, factor, expected} <- [
          {"4", "ks", "kg", "piece_weight", "0.15", "0.6"},
          {"1000", "g", "ks", "piece_weight", "0.25", "4"},
          {"1", "kg", "ks", "piece_weight", "0.3", "3.333333333333"},
          {"1000", "ml", "kg", "density", "0.92", "0.92"},
          {"920", "g", "l", "density", "0.92", "1"},
          {"1", "l", "kg", "density", "0.92", "0.92"},
          {"0.92", "kg", "l", "density", "0.92", "1"}
        ] do
      assert {:ok, result} = C.calculate(line(q, u, kind, factor), target)
      assert Decimal.equal?(result, Decimal.new(expected))
      assert result.exp == -12
    end

    assert {:ok, exact} = C.calculate(%{"quantity" => "500", "unit" => "ml"}, "l")
    assert Decimal.equal?(exact, Decimal.new("0.5"))
  end

  test "invalid factors, unsupported dimensions and out of range results fail" do
    for factor <- [nil, "0", "-1", "NaN", "Infinity", "1e9", "0.0000000000001", 0.15] do
      assert {:error, _} = C.calculate(line("4", "ks", "piece_weight", factor), "kg")
    end

    assert {:error, _} = C.calculate(line("4", "ks", "density", "1"), "l")

    assert {:error, _} =
             C.calculate(line("999999999999", "ks", "piece_weight", "999999999999"), "kg")

    assert {:error, _} =
             C.calculate(line("0.000000000001", "ks", "piece_weight", "0.000000000001"), "kg")

    refute CozyCheckout.Recipes.compatible?("ks", "kg")
  end

  test "measured total and documented contents use the same result and validate packaging" do
    total = put_in(line("4", "ks", "total", nil), ["conversion", "target_quantity"], "0.63")
    assert {:ok, result} = C.calculate(total, "kg")
    assert Decimal.equal?(result, Decimal.new("0.63"))

    packed =
      Map.merge(line("4", "ks", "piece_weight", "0.25"), %{
        "package_count" => "4",
        "package_quantity" => "250",
        "package_unit" => "g"
      })

    assert Decimal.equal?(Decimal.new(C.document(packed, "kg")["factor"]), Decimal.new("0.25"))
    assert {:ok, result} = C.calculate(packed, "kg")
    assert Decimal.equal?(result, Decimal.new(1))
    assert {:error, _} = C.calculate(Map.put(packed, "package_count", "3"), "kg")
    assert {:error, _} = C.calculate(put_in(packed, ["conversion", "factor"], "0.15"), "kg")

    density =
      Map.merge(line("920", "g", "density", "0.92"), %{
        "package_count" => "2",
        "package_quantity" => "460",
        "package_unit" => "g"
      })

    assert {:ok, _} = C.calculate(density, "l")
  end

  test "calculation identifies the field preventing confirmation" do
    valid = line("4", "ks", "piece_weight", "0.15")

    for {path, value, field} <- [
          {["quantity"], "0", :quantity},
          {["conversion", "kind"], "density", :kind},
          {["conversion", "measurement"], "", :measurement},
          {["conversion", "explanation"], "   ", :explanation},
          {["conversion", "explanation"], String.duplicate("x", 1001), :explanation},
          {["conversion", "factor"], "", :factor},
          {["conversion", "factor"], "0,15", :factor}
        ] do
      assert {:error, {:invalid_conversion, ^field}} =
               C.calculate(put_in(valid, path, value), "kg")
    end

    total = put_in(valid, ["conversion", "kind"], "total")
    assert {:error, {:invalid_conversion, :target_quantity}} = C.calculate(total, "kg")
  end

  test "packaging and range failures retain their specific reasons" do
    valid = line("4", "ks", "piece_weight", "0.15")

    assert {:error, :packaging_conflict} =
             C.calculate(Map.put(valid, "package_count", "4"), "kg")

    assert {:error, :packaging_conflict} =
             C.calculate(
               Map.merge(valid, %{
                 "package_count" => "4",
                 "package_quantity" => "250",
                 "package_unit" => "g"
               }),
               "kg"
             )

    assert {:error, :conversion_range} =
             C.calculate(line("999999999999", "ks", "piece_weight", "2"), "kg")
  end
end
