defmodule CozyCheckout.Recipes.Print do
  @moduledoc "Recipe print selection and server-rendered PDF using the existing offline browser."
  alias CozyCheckout.Recipes
  alias CozyCheckout.Recipes.Consumption

  def selection(id, params) do
    recipe = Recipes.get_recipe!(id) |> Recipes.procedures()

    defaults = %{
      "adults" => to_string(max(Decimal.to_integer(recipe.base_servings), 1)),
      "children" => "0",
      "percent" =>
        Decimal.to_string(Decimal.mult(Recipes.settings().hot_child_factor, 100), :normal)
    }

    with {:ok, adults, children, factor} <-
           Consumption.parse_portions(Map.merge(defaults, Map.take(params, Map.keys(defaults)))) do
      {:ok,
       %{
         recipe: recipe,
         result: Consumption.calculate([recipe], adults, children, factor),
         timings: Map.new(recipe.methods, &{&1.id, Recipes.method_timing(&1)})
       }}
    else
      _ -> {:error, :invalid_portions}
    end
  end

  @doc "Omit the imported shared operating appendix from printed recipe notes."
  def notes_for_print(nil), do: nil

  def notes_for_print(notes) do
    notes
    |> String.split(~r/^[\t ]*Společné provozní předpoklady:[\t ]*\r?$/m, parts: 2)
    |> hd()
    |> String.trim()
    |> case do
      "" -> nil
      text -> text
    end
  end

  def pdf(html) do
    with {:ok, encoded} <-
           CozyCheckout.Billing.PdfBrowser.print_on(
             CozyCheckout.Kitchen.ShoppingPdfBrowser,
             {:html, html},
             print_to_pdf: %{printBackground: true, preferCSSPageSize: true}
           ),
         {:ok, bytes} <- Base.decode64(encoded) do
      {:ok, bytes}
    else
      _ -> {:error, :pdf_unavailable}
    end
  rescue
    _ -> {:error, :pdf_unavailable}
  catch
    :exit, _ -> {:error, :pdf_unavailable}
  end
end
