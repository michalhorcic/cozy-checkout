defmodule CozyCheckout.Cooking.StepText do
  @moduledoc "Scales source-dose quantities in prose without changing stored procedures or snapshots."

  # Only explicit ingredient units: durations and temperatures stay unchanged.
  @quantity ~r/(?<![\p{L}\d.,\/])(?<low>\d+(?:[.,]\d+)?)(?:\s*(?<dash>[–-])\s*(?<high>\d+(?:[.,]\d+)?))?(?<space>\s*)(?<unit>kg|mg|g|ml|cl|dl|l|ks)\b(?!\s*(?:\/\s*|na\s+)(?:porci|osobu|osob|porce)\b)/u

  def scale(text, snapshot, step) when is_binary(text) do
    component =
      Enum.find(snapshot["components"], &String.starts_with?(step["id"], &1["id"] <> ":"))

    if component do
      effective =
        Decimal.add(
          snapshot["adults"],
          Decimal.mult(snapshot["children"], Decimal.new(snapshot["factor"]))
        )

      portion =
        if component["batch_servings"] do
          capacity = Decimal.new(to_string(component["batch_servings"]))

          Decimal.min(
            capacity,
            Decimal.sub(effective, Decimal.mult(capacity, (step["batch"] || 1) - 1))
          )
        else
          effective
        end

      ratio = Decimal.div(portion, Decimal.new(component["base_servings"]))
      replace(text, ratio)
    else
      text
    end
  end

  def scale(text, _, _), do: text

  defp replace(text, ratio) do
    Regex.replace(@quantity, text, fn match, low, dash, high, space, unit ->
      if Decimal.equal?(ratio, 1) do
        match
      else
        range = if high == "", do: "", else: dash <> amount(high, ratio)
        amount(low, ratio) <> range <> space <> unit
      end
    end)
  end

  defp amount(value, ratio) do
    value
    |> String.replace(",", ".")
    |> Decimal.new()
    |> Decimal.mult(ratio)
    |> Decimal.round(3)
    |> Decimal.normalize()
    |> Decimal.to_string(:normal)
    |> String.replace(".", ",")
  end
end
