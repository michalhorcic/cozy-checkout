defmodule CozyCheckoutWeb.RecipePrintHTML do
  use CozyCheckoutWeb, :html
  import CozyCheckoutWeb.KitchenComponents
  import CozyCheckoutWeb.RecipePrintComponents

  @external_resource "assets/css/recipe_pdf.css"
  @styles File.read!(@external_resource)

  def document(selection) do
    selection
    |> Map.put(:__changed__, nil)
    |> Map.put(:styles, @styles)
    |> Map.put(:print_notes, CozyCheckout.Recipes.Print.notes_for_print(selection.recipe.notes))
    |> page()
    |> Phoenix.HTML.Safe.to_iodata()
    |> IO.iodata_to_binary()
  end

  defp page(assigns) do
    ~H"""
    <!DOCTYPE html>
    <html lang="cs">
      <head>
        <meta charset="utf-8" /><title>{@recipe.name}</title><style>
          <%= Phoenix.HTML.raw(@styles) %>
        </style>
      </head>
      <body>
        <header>
          <h1>{@recipe.name}</h1>
          <p>
            {@result.adults} dospělých · {@result.children} dětí · dětská porce {Decimal.to_string(
              Decimal.mult(@result.factor, 100),
              :normal
            )} %
          </p>
          <p>Základní dávka: {Decimal.to_string(@recipe.base_servings, :normal)} porcí</p>
          <p :if={@print_notes} class="notes">{@print_notes}</p>
        </header>
        <main class="recipe-columns">
          <.consumption_table result={@result} />
          <p :for={line <- @recipe.lines} :if={line.notes not in [nil, ""]} class="ingredient-note">
            <strong>{line.ingredient.name}:</strong> {line.notes}
          </p>
          <.recipe_directions recipe={@recipe} timings={@timings} />
        </main>
      </body>
    </html>
    """
  end
end
