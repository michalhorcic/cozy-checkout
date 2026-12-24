defmodule CozyCheckoutWeb.KitchenCostsLive.Helpers do
  def error(%Ecto.Changeset{} = cs) do
    cs
    |> Ecto.Changeset.traverse_errors(fn {message, opts} ->
      Enum.reduce(opts, message, fn {key, value}, acc ->
        token = "%{#{key}}"

        if String.contains?(acc, token),
          do: String.replace(acc, token, to_string(value)),
          else: acc
      end)
    end)
    |> messages()
    |> Enum.join(" · ")
  end

  def error(:stale_revision),
    do: "Koncept byl mezitím změněn. Obnovte stránku a zkontrolujte aktuální výběr."

  def error(:not_editable), do: "Tento podklad nyní nelze upravit."

  def error(:possible_duplicate),
    do: "Možná duplicita. Zkontrolujte podklady, případně povolte uložení v Dalších možnostech."

  def error(:already_replaced), do: "Tento nákup už má novější verzi. Otevřete poslední verzi."

  def error(:mapping_changed),
    do: "Slovník se změnil. V Dalších možnostech jej obnovte a zkontrolujte přiřazení."

  def error(:unconfirmed_mapping),
    do: "Potvrďte přiřazení u všech řádků označených jako surovina."

  def error(:invalid_conversion), do: "Doplňte platný převod, vysvětlení a souhlas balení."

  def error({:invalid_conversion, :quantity}),
    do: "Doplňte kladné Množství celkem. Desetinná čísla zadávejte s tečkou (např. 0.5)."

  def error({:invalid_conversion, :kind}),
    do:
      "V části Upravit převod vyberte způsob odpovídající jednotkám, nebo zadejte skutečné celkové množství."

  def error({:invalid_conversion, :measurement}),
    do: "V části Upravit převod vyberte Povahu množství: zváženo / doloženo, nebo pracovní odhad."

  def error({:invalid_conversion, :explanation}),
    do: "V části Upravit převod doplňte Vysvětlení / doložení (1 až 1000 znaků)."

  def error({:invalid_conversion, :factor}),
    do:
      "V části Upravit převod doplňte kladný Faktor. Použijte tečku (např. 0.15), nejvýše 12 desetinných míst."

  def error({:invalid_conversion, :target_quantity}),
    do:
      "V části Upravit převod doplňte kladné Skutečné celkové množství. Použijte tečku (např. 0.5), nejvýše 12 desetinných míst."

  def error(:packaging_conflict),
    do:
      "Údaje v části Balení a přiřazení jsou neúplné nebo nesouhlasí s množstvím a převodem. Opravte počet, obsah a jednotku balení, nebo všechna tři pole vyprázdněte, pokud balení nepoužíváte."

  def error(:conversion_range),
    do: "Výsledné množství je příliš malé nebo velké. Zkontrolujte množství a faktor převodu."

  def error(:conversion_rule_changed),
    do: "Pravidlo převodu se mezitím změnilo. Obnovte pravidla a převod znovu zkontrolujte."

  def error(:conversion_rule_conflict),
    do: "Řádky stejného výrobku navrhují rozdílná pravidla převodu."

  def error(:conversion_total_not_reusable),
    do: "Jednorázové celkové množství nelze zapamatovat jako pravidlo."

  def error(:invalid_ingredient), do: "Vyberte existující nearchivovanou surovinu."
  def error(v) when is_binary(v), do: v
  def error(_), do: "Údaje se nepodařilo uložit. Zkontrolujte formulář a obnovte podklady."

  def price_source_path(%{"source_type" => "price_import", "source_id" => id}),
    do: "/admin/kitchen-costs/imports/#{id}"

  def price_source_path(%{source_type: "price_import", source_id: id}),
    do: "/admin/kitchen-costs/imports/#{id}"

  def price_source_path(%{"purchase_id" => id}), do: "/admin/kitchen-costs/#{id}"
  def price_source_path(%{purchase_id: id}), do: "/admin/kitchen-costs/#{id}"

  defp messages(map) when is_map(map),
    do: Enum.flat_map(map, fn {key, value} -> Enum.map(messages(value), &"#{key}: #{&1}") end)

  defp messages(list) when is_list(list), do: Enum.flat_map(list, &messages/1)
  defp messages(text), do: [text]

  def source("weighted_average"), do: "Vážený průměr za 90 dní"
  def source("older_purchase"), do: "Starší nákup"
  def source("manual_estimate"), do: "Ruční odhad"
  def source(_), do: "Chybí cena"
  def money(nil), do: "Chybí cena"

  def money(value) when is_binary(value),
    do: value |> Decimal.new() |> CozyCheckoutWeb.CurrencyHelper.format_currency()

  def money(value), do: CozyCheckoutWeb.CurrencyHelper.format_currency(value)
  def number(nil), do: "—"

  def number(value),
    do: CozyCheckoutWeb.CurrencyHelper.format_number(value, precision: 4, decimal_separator: ",")
end
