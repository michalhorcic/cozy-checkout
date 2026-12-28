defmodule CozyCheckout.Kitchen.ShoppingPrintChrome do
  @moduledoc false
  use ChromicPDF.Supervisor
end

defmodule CozyCheckout.Kitchen.ShoppingPrint do
  @moduledoc "Self-contained A4 shopping PDF with two fixed columns, paired within each category."
  alias CozyCheckout.Kitchen.ShoppingList
  alias CozyCheckout.Recipes

  @external_resource "assets/css/shopping_pdf.css"
  @styles File.read!(@external_resource)

  def selection(params) do
    today = Date.utc_today()
    monday = Date.add(today, 1 - Date.day_of_week(today))

    params =
      params
      |> Map.put_new("from", Date.to_iso8601(Date.add(monday, 4)))
      |> Map.put_new("to", Date.to_iso8601(Date.add(monday, 6)))

    with {:ok, original} <- ShoppingList.from_params(params) do
      excluded = decode(params["excluded"], [])
      excluded = if is_list(excluded), do: Enum.filter(excluded, &is_binary/1), else: []
      checked = decode(params["checked"], %{})
      checked = if is_map(checked), do: checked, else: %{}
      result = ShoppingList.exclude_recipes(original, excluded)

      filters = %{
        search: params["search"] || "",
        category: params["category"] || "",
        mode: params["mode"] || "",
        print_unchecked: params["unchecked"] == "true",
        checked_items: checked
      }

      booking = Enum.find(original.booking_options, &(&1.id == params["booking"]))

      excluded_names =
        original.meal_services
        |> Enum.flat_map(& &1.recipes)
        |> Enum.filter(&(&1.id in excluded))
        |> Enum.uniq_by(& &1.id)
        |> Enum.map(& &1.name)

      {:ok,
       %{
         result: result,
         rows: ShoppingList.visible_rows(result, filters),
         filters: filters,
         booking_label:
           if(Map.has_key?(original, :variant),
             do: original.variant.name,
             else: if(booking, do: booking.guest.name, else: "Všechny skupiny")
           ),
         excluded_names: excluded_names
       }}
    else
      {:error, :booking_unavailable} -> {:error, :booking_unavailable}
      _ -> {:error, :invalid_range}
    end
  end

  def pdf(selection) do
    with {:ok, encoded} <-
           CozyCheckout.Billing.PdfBrowser.print_on(
             CozyCheckout.Kitchen.ShoppingPdfBrowser,
             {:html, html(selection)},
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

  def html(selection) do
    %{result: result, filters: filters} = selection

    filter_labels =
      [
        if(filters.print_unchecked, do: "Jen nezaškrtnuté položky"),
        case filters.mode do
          "Sezona" -> "Na celé období"
          "Průběžně" -> "Průběžně"
          "" -> "Všechny způsoby nákupu"
          mode -> mode
        end,
        if(filters.category != "", do: "Kategorie: #{filters.category}"),
        if(filters.search != "", do: "Hledání: #{filters.search}")
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" · ")

    groups =
      selection.rows
      |> Enum.chunk_by(& &1.ingredient.category.name)
      |> Enum.map_join(fn rows ->
        pairs = rows |> Enum.chunk_every(2) |> Enum.map_join(&pair/1)

        """
        <table class="shopping-category-table"><colgroup><col class="item-column"><col class="gutter"><col class="item-column"></colgroup>
        <thead><tr><th colspan="3">#{escape(hd(rows).ingredient.category.name)}</th></tr></thead>
        <tbody>#{pairs}</tbody></table>
        """
      end)

    empty =
      if selection.rows == [],
        do:
          "<p class=\"empty\">Žádná surovina k nákupu neodpovídá výběru. Zaškrtnuté položky nebo vyřazené recepty mohou být vynechané.</p>",
        else: ""

    excluded =
      if selection.excluded_names != [],
        do: "<p>Vyřazené recepty: #{escape(Enum.join(selection.excluded_names, ", "))}</p>",
        else: ""

    buffet =
      if result.buffet?,
        do:
          "<p class=\"note\">Snídaňový bufet používá upravitelné pracovní normy. Před prvním víkendem je zkontrolujte.</p>",
        else: ""

    """
    <!doctype html><html lang="cs"><head><meta charset="utf-8"><title>Nákup pro kuchyň</title><style>#{@styles}</style></head><body>
    <header><h1>#{escape(Map.get(selection, :title, "Nákup pro kuchyň"))}</h1><p>#{ShoppingList.period_label(result)} · #{escape(selection.booking_label)}</p>
    <p>#{escape(filter_labels)}</p>#{excluded}</header>
    #{warnings(result.issues)}#{buffet}#{empty}#{groups}
    <footer>#{if Map.has_key?(selection, :title), do: "Uložený seznam", else: "Bez rezervy a odečtení zásob · Průběžně = spotřeba za celé období."}</footer>
    </body></html>
    """
  end

  defp pair([left, right]),
    do:
      "<tr><td class=\"item-cell\">#{item(left)}</td><td></td><td class=\"item-cell\">#{item(right)}</td></tr>"

  defp pair([left]),
    do: "<tr><td class=\"item-cell\">#{item(left)}</td><td></td><td></td></tr>"

  defp item(row) do
    quantity =
      if row.buy_quantity,
        do: Recipes.format_quantity(row.buy_quantity, row.unit),
        else: "Doplnit nákup"

    packages =
      if row.packages,
        do:
          "<p class=\"packages\">#{number(row.packages)} balení × #{escape(Recipes.format_quantity(row.ingredient.package_size, row.unit))}</p>",
        else: ""

    mode =
      if row.ingredient.purchase_mode == "Průběžně",
        do: "<p class=\"mode\">Průběžně</p>",
        else: ""

    """
    <div class="item"><span class="paper-check"></span><div class="name"><strong>#{escape(row.ingredient.name)}</strong>#{mode}#{notes(row)}</div><div class="quantity"><strong>#{escape(quantity)}</strong>#{packages}</div></div>
    """
  end

  defp notes(row) do
    if Map.get(row, :notes) in [nil, ""],
      do: "",
      else: "<p class=\"item-notes\">#{escape(row.notes)}</p>"
  end

  defp warnings([]), do: ""

  defp warnings(issues) do
    items =
      Enum.map_join(issues, fn issue ->
        labels = [
          if(issue.booking, do: issue.booking.guest.name),
          if(issue.item,
            do:
              "#{ShoppingList.item_date_label(issue.item)} · #{ShoppingList.label(issue.item.meal_type)}"
          ),
          if(issue.ingredient, do: issue.ingredient.name),
          issue.message
        ]

        "<li>#{labels |> Enum.reject(&is_nil/1) |> Enum.join(": ") |> escape()}</li>"
      end)

    "<aside class=\"warnings\"><h2>Seznam zatím není úplný</h2><p>Chybějící jídla nejsou započtená.</p><ul>#{items}</ul></aside>"
  end

  defp decode(value, fallback) when is_binary(value) do
    case Jason.decode(value) do
      {:ok, decoded} -> decoded
      _ -> fallback
    end
  end

  defp decode(_, fallback), do: fallback
  defp escape(value), do: value |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

  defp number(value),
    do: value |> Decimal.normalize() |> Decimal.to_string(:normal) |> String.replace(".", ",")
end
