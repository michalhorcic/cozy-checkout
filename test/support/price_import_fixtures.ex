defmodule CozyCheckout.PriceImportFixtures do
  alias CozyCheckout.KitchenCosts.PriceImports

  def price_import_fixture do
    {:ok, doc} = PriceImports.upload("%PDF-1.7\n" <> Ecto.UUID.generate(), "receipt.pdf")
    doc
  end

  def price_line(ingredient, attrs \\ %{}) do
    Map.merge(
      %{
        "source_name" => "Smetana",
        "ingredient_id" => ingredient.id,
        "quantity" => "500",
        "unit" => "ml",
        "package_count" => "2",
        "package_quantity" => "250",
        "package_unit" => "ml",
        "line_total" => "79.80",
        "selected" => true
      },
      attrs
    )
  end

  def price_draft(lines, attrs \\ %{}) do
    Map.merge(
      %{
        "merchant" => "Test obchod",
        "purchased_on" => "2026-11-30",
        "currency" => "CZK",
        "lines" => lines
      },
      attrs
    )
  end

  def confirm_price(ingredient, line_attrs \\ %{}, header_attrs \\ %{}) do
    doc = price_import_fixture()

    {:ok, doc} =
      PriceImports.confirm(
        doc.id,
        doc.revision,
        price_draft([price_line(ingredient, line_attrs)], header_attrs)
      )

    doc
  end

  def proposal(ingredient, attrs \\ %{}) do
    line =
      price_line(ingredient)
      |> Map.drop(["selected"])
      |> Map.merge(%{"uncertainty" => nil, "position" => "strana 1, řádek 2"})

    Map.merge(
      %{
        "schema_version" => 1,
        "merchant" => "Test obchod",
        "purchased_on" => "2026-11-30",
        "document_number" => nil,
        "currency" => "CZK",
        "discount_warning" => nil,
        "lines" => [line]
      },
      attrs
    )
  end
end
