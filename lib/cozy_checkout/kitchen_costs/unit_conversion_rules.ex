defmodule CozyCheckout.KitchenCosts.UnitConversionRules do
  @moduledoc "Bulk receipt suggestions and transactional conversion memory."
  import Ecto.Query
  import Ecto.Changeset
  alias CozyCheckout.{Repo, Recipes, KitchenCosts}
  alias CozyCheckout.KitchenCosts.{UnitConversion, UnitConversionRule, ConversionSuggestions}

  def key(merchant, line, target) do
    packaging =
      case UnitConversion.positive(line["package_quantity"]) do
        {:ok, amount} ->
          unit = UnitConversion.dimension(line["package_unit"])

          case Recipes.to_base(amount, line["package_unit"], unit) do
            {:ok, value} -> [Decimal.to_string(Decimal.normalize(value), :normal), unit]
            _ -> [line["package_quantity"], line["package_unit"]]
          end

        _ ->
          ["", ""]
      end

    Jason.encode!([
      KitchenCosts.normalize_purchase_name(merchant),
      KitchenCosts.normalize_purchase_name(line["source_name"]),
      line["ingredient_id"],
      UnitConversion.dimension(line["unit"]),
      target,
      packaging
    ])
  end

  def prepare(draft) do
    ids =
      draft["lines"]
      |> Enum.map(& &1["ingredient_id"])
      |> Enum.flat_map(fn value ->
        case Ecto.UUID.cast(value) do
          {:ok, id} -> [id]
          _ -> []
        end
      end)
      |> Enum.uniq()

    sources =
      draft["lines"]
      |> Enum.map(&KitchenCosts.normalize_purchase_name(&1["source_name"]))
      |> Enum.uniq()

    ingredients =
      Repo.all(from i in Recipes.Ingredient, where: i.id in ^ids and is_nil(i.archived_at))
      |> Map.new(&{&1.id, &1})

    merchant = KitchenCosts.normalize_purchase_name(draft["merchant"])

    rules =
      Repo.all(
        from r in UnitConversionRule,
          where:
            r.merchant_key == ^merchant and r.source_key in ^sources and r.ingredient_id in ^ids and
              is_nil(r.archived_at)
      )
      |> Map.new(&{&1.context_key, &1})

    {lines, versions} =
      Enum.map_reduce(draft["lines"], draft["conversion_versions"] || %{}, fn line, versions ->
        ingredient = ingredients[line["ingredient_id"]]

        if ingredient && UnitConversion.kind(line["unit"], ingredient.base_unit) do
          context = key(draft["merchant"], line, ingredient.base_unit)
          rule = rules[context]
          versions = Map.put_new(versions, context, if(rule, do: rule.lock_version))
          previous_context = line["conversion_context"]

          line =
            if previous_context && previous_context != context,
              do: Map.drop(line, ~w(conversion approval remember_conversion archive_conversion)),
              else: line

          document =
            UnitConversion.document(line, ingredient.base_unit) ||
              ConversionSuggestions.document(line, ingredient.base_unit)

          remembered =
            if rule,
              do:
                Map.merge(rule.proposal, %{
                  "original_origin" =>
                    rule.proposal["original_origin"] || rule.proposal["origin"],
                  "origin" => "remembered",
                  "rule_id" => rule.id,
                  "rule_version" => rule.lock_version
                })

          existing = line["conversion"]

          conversion =
            if existing && existing["origin"] in ["manual", "document", "remembered"],
              do: existing,
              else:
                document || remembered || existing ||
                  ConversionSuggestions.suggest(line, ingredient)

          conflict =
            document && remembered && not Decimal.equal?(document["factor"], remembered["factor"])

          line =
            line
            |> Map.put("conversion_context", context)
            |> Map.put("conversion", conversion)
            |> Map.put(
              "conversion_conflict",
              if(conflict,
                do: "Obsah balení se liší od zapamatovaného pravidla. Zkontrolujte originál."
              )
            )

          {line, versions}
        else
          {Map.drop(
             line,
             ~w(conversion_context approval conversion remember_conversion archive_conversion)
           ), versions}
        end
      end)

    draft |> Map.put("lines", lines) |> Map.put("conversion_versions", versions)
  end

  def persist!(draft, selected, ingredients) do
    lines =
      Enum.filter(selected, fn l ->
        not is_nil(UnitConversion.kind(l["unit"], ingredients[l["ingredient_id"]].base_unit)) &&
          l["conversion"] &&
          (l["remember_conversion"] in [true, "true"] or l["archive_conversion"] in [true, "true"] or
             l["conversion"]["rule_id"])
      end)

    grouped =
      Enum.group_by(
        lines,
        &key(draft["merchant"], &1, ingredients[&1["ingredient_id"]].base_unit)
      )
      |> Enum.sort_by(&elem(&1, 0))

    Enum.each(grouped, fn {key, _} ->
      Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
        "kitchen-conversion:" <> key
      ])
    end)

    keys = Enum.map(grouped, &elem(&1, 0))

    current =
      Repo.all(
        from r in UnitConversionRule,
          where: r.context_key in ^keys and is_nil(r.archived_at),
          order_by: r.context_key,
          lock: "FOR UPDATE"
      )
      |> Map.new(&{&1.context_key, &1})

    Enum.each(grouped, fn {context, entries} ->
      rule = current[context]
      expected = (draft["conversion_versions"] || %{})[context]
      if (rule && rule.lock_version) != expected, do: Repo.rollback(:conversion_rule_changed)

      signatures =
        Enum.map(entries, fn l ->
          {Map.take(l["conversion"], ~w(kind factor measurement explanation)),
           l["remember_conversion"] in [true, "true"], l["archive_conversion"] in [true, "true"]}
        end)
        |> Enum.uniq()

      if length(signatures) != 1, do: Repo.rollback(:conversion_rule_conflict)
      line = hd(entries)
      conversion = line["conversion"]

      if line["remember_conversion"] in [true, "true"] and
           line["archive_conversion"] in [true, "true"],
         do: Repo.rollback(:conversion_rule_conflict)

      cond do
        line["archive_conversion"] in [true, "true"] && rule ->
          Repo.update!(
            change(rule, archived_at: DateTime.utc_now() |> DateTime.truncate(:second))
            |> optimistic_lock(:lock_version)
          )

        line["remember_conversion"] in [true, "true"] ->
          if conversion["kind"] == "total", do: Repo.rollback(:conversion_total_not_reusable)
          [merchant, source, ingredient, source_unit, target, packaging] = Jason.decode!(context)

          attrs = %{
            context_key: context,
            merchant_key: merchant,
            source_key: source,
            ingredient_id: ingredient,
            source_unit: source_unit,
            target_unit: target,
            packaging_signature: Jason.encode!(packaging),
            kind: conversion["kind"],
            factor: Decimal.new(conversion["factor"]),
            proposal:
              Map.drop(
                conversion,
                ~w(rule_id rule_version approved_at fingerprint base_quantity base_unit source_quantity source_unit line_id factor_unit)
              )
          }

          cs = change(rule || %UnitConversionRule{}, attrs)
          cs = if rule, do: optimistic_lock(cs, :lock_version), else: cs
          Repo.insert_or_update!(cs)

        true ->
          :ok
      end
    end)
  end
end
