defmodule CozyCheckout.KitchenCosts.UnitConversion do
  @moduledoc "Receipt-only conversions. Factors are kg/piece or kg/l; never used by recipes."
  alias CozyCheckout.Recipes

  def dimension("g"), do: "kg"
  def dimension("ml"), do: "l"
  def dimension(unit), do: unit

  def kind(source, target) do
    case {dimension(source), target} do
      {"ks", "kg"} -> "piece_weight"
      {"kg", "ks"} -> "piece_weight"
      {"l", "kg"} -> "density"
      {"kg", "l"} -> "density"
      _ -> nil
    end
  end

  def positive(value) when is_binary(value) do
    if Regex.match?(~r/^\d{1,12}(\.\d{1,12})?$/, value) do
      number = Decimal.new(value)
      if Decimal.positive?(number), do: {:ok, number}, else: {:error, :invalid_conversion}
    else
      {:error, :invalid_conversion}
    end
  end

  def positive(_), do: {:error, :invalid_conversion}

  defp positive(value, field) do
    case positive(value) do
      {:ok, number} -> {:ok, number}
      {:error, _} -> {:error, {:invalid_conversion, field}}
    end
  end

  def calculate(line, target) do
    with {:ok, quantity} <- positive(line["quantity"], :quantity) do
      if Recipes.compatible?(line["unit"], target) do
        with {:ok, result} <- Recipes.to_base(quantity, line["unit"], target),
             do: quantize(result)
      else
        cross(line, quantity, target)
      end
    end
  end

  defp cross(line, quantity, target) do
    conversion = line["conversion"] || %{}
    expected = kind(line["unit"], target)

    with :ok <- validate_conversion(conversion, expected),
         {:ok, computed} <- convert(quantity, line["unit"], target, conversion),
         {:ok, result} <- quantize(computed),
         :ok <- packaging(line, target, result) do
      {:ok, result}
    end
  end

  defp validate_conversion(conversion, expected) do
    explanation = conversion["explanation"]

    cond do
      is_nil(expected) or conversion["kind"] not in [expected, "total"] ->
        {:error, {:invalid_conversion, :kind}}

      conversion["measurement"] not in ["measured", "estimate"] ->
        {:error, {:invalid_conversion, :measurement}}

      not is_binary(explanation) or String.trim(explanation) == "" or
          String.length(explanation) > 1000 ->
        {:error, {:invalid_conversion, :explanation}}

      true ->
        :ok
    end
  end

  defp convert(_, _, _, %{"kind" => "total"} = c),
    do: positive(c["target_quantity"], :target_quantity)

  defp convert(quantity, unit, target, c) do
    with {:ok, factor} <- positive(c["factor"], :factor),
         {:ok, normalized} <- Recipes.to_base(quantity, unit, dimension(unit)) do
      {:ok,
       if(target == "kg",
         do: Decimal.mult(normalized, factor),
         else: Decimal.div(normalized, factor)
       )}
    end
  end

  # Cross-dimensional packaging is accepted only by this receipt flow.
  def packaging(line, target, result) do
    fields = Enum.map(~w(package_count package_quantity package_unit), &line[&1])

    if Enum.all?(fields, &(&1 in [nil, ""])) do
      :ok
    else
      with {:ok, count} <- positive(line["package_count"]),
           {:ok, quantity} <- positive(line["quantity"]),
           {:ok, contents} <- positive(line["package_quantity"]) do
        if dimension(line["package_unit"]) == dimension(line["unit"]) do
          with {:ok, packed} <-
                 Recipes.to_base(
                   Decimal.mult(count, contents),
                   line["package_unit"],
                   dimension(line["unit"])
                 ),
               {:ok, input} <- Recipes.to_base(quantity, line["unit"], dimension(line["unit"])),
               true <- Decimal.equal?(packed, input),
               do: :ok,
               else: (_ -> {:error, :packaging_conflict})
        else
          with "ks" <- line["unit"],
               true <- Decimal.equal?(count, quantity),
               {:ok, total} <-
                 Recipes.to_base(Decimal.mult(count, contents), line["package_unit"], target),
               {:ok, packed} <- quantize(total),
               true <- Decimal.equal?(packed, result),
               do: :ok,
               else: (_ -> {:error, :packaging_conflict})
        end
      else
        _ -> {:error, :packaging_conflict}
      end
    end
  end

  def quantize(result) do
    # Check before padding the scale: Decimal itself rejects coefficients beyond its precision.
    if Decimal.positive?(result) and Decimal.compare(result, Decimal.new("1000000000000")) == :lt do
      value = Decimal.round(result, 12)

      if Decimal.positive?(value) and Decimal.compare(value, Decimal.new("1000000000000")) == :lt,
        do: {:ok, value},
        else: {:error, :conversion_range}
    else
      {:error, :conversion_range}
    end
  end

  def document(line, target) do
    with "ks" <- line["unit"],
         "kg" <- target,
         {:ok, count} <- positive(line["package_count"]),
         {:ok, quantity} <- positive(line["quantity"]),
         true <- Decimal.equal?(count, quantity),
         {:ok, contents} <- positive(line["package_quantity"]),
         {:ok, factor} <- Recipes.to_base(contents, line["package_unit"], target) do
      %{
        "kind" => "piece_weight",
        "factor" => Decimal.to_string(factor, :normal),
        "origin" => "document",
        "measurement" => "measured",
        "version" => 1,
        "explanation" =>
          "Balení: #{line["package_count"]} × #{line["package_quantity"]} #{line["package_unit"]}. Zkontrolujte podle originálu."
      }
    else
      _ -> nil
    end
  end

  def fingerprint(line, merchant, target) do
    values =
      Enum.map(
        ~w(id source_name ingredient_id quantity unit package_count package_quantity package_unit line_total conversion),
        &line[&1]
      )

    :crypto.hash(:sha256, :erlang.term_to_binary({merchant, target, values}))
    |> Base.encode16(case: :lower)
  end

  def description(nil), do: nil

  def description(c) do
    amount =
      if c["kind"] == "total",
        do: "Celkem #{c["target_quantity"]}",
        else:
          "Faktor #{c["factor"]} #{if c["kind"] == "density", do: "kg/l (g/ml)", else: "kg/ks"}"

    origin =
      case c["origin"] do
        "document" -> "doklad"
        "remembered" -> "zapamatované pravidlo"
        "ai_estimate" -> "AI odhad"
        "typical_estimate" -> "typický pracovní odhad"
        _ -> "ruční zadání"
      end

    evidence = if c["evidence"] in [nil, ""], do: "", else: " · Doložení: #{c["evidence"]}"

    "#{amount} · #{if c["measurement"] == "estimate", do: "množství odhadnuto", else: "doložené / změřené množství"} · #{origin}: #{c["explanation"]}#{evidence}"
  end
end
