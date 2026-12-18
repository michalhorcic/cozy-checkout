defmodule CozyCheckout.Cooking.StepTextTest do
  use ExUnit.Case, async: true
  alias CozyCheckout.Cooking.StepText

  defp snapshot(overrides \\ %{}) do
    Map.merge(
      %{
        "adults" => 30,
        "children" => 0,
        "factor" => "0.7",
        "components" => [%{"id" => "soup", "base_servings" => "4", "batch_servings" => nil}]
      },
      overrides
    )
  end

  test "30 portions scale source-dose quantities, ranges and decimals but preserve time and temperature" do
    text = "Přidej 600–750 ml vývaru, 0,5 kg brambor a 4 g soli. Vař 20 minut při 100 °C."

    assert StepText.scale(text, snapshot(), %{"id" => "soup:step:batch:1"}) ==
             "Přidej 4500–5625 ml vývaru, 3,75 kg brambor a 30 g soli. Vař 20 minut při 100 °C."
  end

  test "children and the final partial batch use the same portion calculation as ingredient rows" do
    data =
      snapshot(%{
        "adults" => 20,
        "children" => 6,
        "components" => [%{"id" => "soup", "base_servings" => "4", "batch_servings" => 8}]
      })

    assert StepText.scale("600 ml", data, %{"id" => "soup:step:batch:1", "batch" => 1}) ==
             "1200 ml"

    assert StepText.scale("600 ml", data, %{"id" => "soup:step:batch:4", "batch" => 4}) == "30 ml"
  end

  test "quantities explicitly stated per person stay unchanged" do
    assert StepText.scale("5 g na porci a 100 ml/osobu", snapshot(), %{"id" => "soup:step"}) ==
             "5 g na porci a 100 ml/osobu"
  end

  test "base dose preserves original spelling and stored source text is never changed" do
    assert StepText.scale("0.5 kg", snapshot(%{"adults" => 4}), %{"id" => "soup:step"}) ==
             "0.5 kg"

    assert StepText.scale(nil, snapshot(), %{"id" => "soup:step"}) == nil
  end
end
