defmodule CozyCheckout.KitchenCosts.ConversionSuggestions do
  @moduledoc "Conservative, explainable fallback when AI supplies no receipt conversion."
  alias CozyCheckout.KitchenCosts
  alias CozyCheckout.KitchenCosts.UnitConversion

  # Deliberately exact catalogue names: composites and differently prepared foods
  # must not inherit a factor just because their name contains a known ingredient.
  @typical %{
    "vejce" =>
      {"piece_weight", "0.06",
       "Běžné vejce přibližně 60 g včetně skořápky; zkontrolujte velikost a použitelnou část."},
    "mléko" =>
      {"density", "1.03", "Orientační hustota mléka 1,03 kg/l; záleží na složení a teplotě."},
    "mleko" =>
      {"density", "1.03", "Orientační hustota mléka 1,03 kg/l; záleží na složení a teplotě."},
    "slunečnicový olej" =>
      {"density", "0.92",
       "Orientační hustota slunečnicového oleje 0,92 kg/l při pokojové teplotě."},
    "řepkový olej" =>
      {"density", "0.92", "Orientační hustota řepkového oleje 0,92 kg/l při pokojové teplotě."},
    "olivový olej" =>
      {"density", "0.91", "Orientační hustota olivového oleje 0,91 kg/l při pokojové teplotě."}
  }

  def suggest(line, ingredient) do
    document(line, ingredient.base_unit) || typical(line, ingredient)
  end

  def document(line, target) do
    name = line["source_name"] || ""
    # Multipacks, ranges and several sizes are ambiguous; never guess their meaning.
    matches = Regex.scan(~r/(\d+(?:[.,]\d+)?)\s*(kg|g)\b/iu, name)

    with "ks" <- line["unit"],
         "kg" <- target,
         true <-
           Enum.all?(~w(package_count package_quantity package_unit), &(line[&1] in [nil, ""])),
         false <- Regex.match?(~r/\d\s*(?:[x×*–\-]|až|az|ks\b|kus)/iu, name),
         [[_, amount, unit]] <- matches,
         amount <- String.replace(amount, ",", "."),
         {:ok, _} <- UnitConversion.positive(amount) do
      proposal =
        UnitConversion.document(
          %{
            "quantity" => line["quantity"],
            "unit" => "ks",
            "package_count" => line["quantity"],
            "package_quantity" => amount,
            "package_unit" => String.downcase(unit)
          },
          target
        )

      if proposal do
        proposal
        |> Map.put(
          "explanation",
          "Hmotnost jednoho balení podle nákupního názvu. Ověřte, že ks znamená právě toto balení."
        )
        |> Map.put("evidence", "Název řádku: #{name}")
      end
    else
      _ -> nil
    end
  end

  defp typical(line, ingredient) do
    name = KitchenCosts.normalize_purchase_name(ingredient.name)

    with {kind, factor, explanation} <- @typical[name],
         ^kind <- UnitConversion.kind(line["unit"], ingredient.base_unit) do
      proposal = %{
        "kind" => kind,
        "factor" => factor,
        "origin" => "typical_estimate",
        "measurement" => "estimate",
        "version" => 1,
        "explanation" => explanation <> " Pracovní odhad, nikoli údaj z dokladu."
      }

      case UnitConversion.calculate(Map.put(line, "conversion", proposal), ingredient.base_unit) do
        {:ok, _} -> proposal
        _ -> nil
      end
    else
      _ -> nil
    end
  end
end
