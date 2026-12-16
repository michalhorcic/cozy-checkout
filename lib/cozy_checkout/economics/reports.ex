defmodule CozyCheckout.Economics.Reports do
  @moduledoc "Strict, pure accounting normalization and exact Decimal reconciliation."
  alias CozyCheckout.Economics.AccountMapping
  @zero Decimal.new(0)

  def period(row) do
    first = date!(row["platiOdData"])
    last = date!(row["platiDoData"])

    if first.day != 1 or Date.end_of_month(last) != last or Date.compare(first, last) == :gt,
      do: throw(:invalid_period)

    %{"code" => text!(row["kod"]), "from" => to_string(first), "to" => to_string(last)}
  end

  def periods(rows) do
    safely(fn ->
      periods = Enum.map(rows, &period/1)

      if length(Enum.uniq_by(periods, & &1["code"])) != length(periods),
        do: throw(:duplicate_period)

      Enum.sort_by(periods, & &1["from"])
    end)
  end

  def month(period, first, last, catalog, posted, unposted, trial, saldo) do
    safely(fn ->
      accounts = Map.new(catalog, &{text!(&1["kod"]), &1})
      if map_size(accounts) != length(catalog), do: throw(:duplicate_account)
      movements = Enum.map(posted, &movement!(&1, first, last, accounts, true)) |> Enum.sort()

      Enum.each(unposted, &filter!(&1, first, last, false))

      preliminary =
        case safely(fn ->
               Enum.map(unposted, &movement!(&1, first, last, accounts, false)) |> Enum.sort()
             end) do
          {:ok, rows} -> rows
          {:error, _} -> nil
        end

      balances = Enum.map(trial, &balance!(&1, period, accounts)) |> Enum.sort_by(& &1["account"])

      if length(Enum.uniq_by(balances, & &1["account"])) != length(balances),
        do: throw(:duplicate_balance)

      reconcile!(movements, balances)
      totals = totals(movements)

      open_items = open_items!(saldo, last)

      warnings = []

      warnings =
        if Enum.any?(movements ++ (preliminary || []), &(&1["currency"] == "")),
          do: ["missing_currency" | warnings],
          else: warnings

      warnings = if unposted != [], do: ["unposted_documents" | warnings], else: warnings
      warnings = if is_nil(preliminary), do: ["unposted_incomplete" | warnings], else: warnings

      warnings =
        if Enum.any?(
             movements,
             &(&1["category"] == "Nezařazeno" and &1["kind"] in ["expense", "revenue"])
           ), do: ["unmapped_accounts" | warnings], else: warnings

      warnings =
        if Enum.any?(open_items, &is_nil(&1["amount"])),
          do: ["unsupported_open_items" | warnings],
          else: warnings

      %{
        "from" => to_string(first),
        "to" => to_string(last),
        "totals" => totals,
        "preliminary_totals" => if(preliminary, do: totals(preliminary)),
        "unposted_count" => length(unposted),
        "movements" => movements,
        "balances" => balances,
        "open_items" => open_items,
        "warnings" => Enum.sort(warnings),
        "mapping_version" => AccountMapping.version()
      }
    end)
  end

  def cost_accounts(catalog) do
    catalog
    |> Enum.filter(&(kind!(&1) == "expense"))
    |> Enum.map(
      &%{
        "account" => text!(&1["kod"]),
        "name" => text!(&1["nazev"]),
        "category" => AccountMapping.category(&1["kod"])
      }
    )
    |> Enum.sort_by(& &1["account"])
  end

  def saldo(rows, %Date{} = date), do: safely(fn -> open_items!(rows, date) end)

  defp open_items!(rows, date) do
    items =
      Enum.map(rows, &open_item!(&1, date)) |> Enum.sort_by(&{&1["module"], &1["document_id"]})

    if length(Enum.uniq_by(items, &{&1["module"], &1["document_id"]})) != length(items),
      do: throw(:duplicate_open_item)

    Enum.reject(items, &(not is_nil(&1["amount"]) and Decimal.equal?(number!(&1["amount"]), 0)))
  end

  @doc "Financial confirmation hash, compatible with snapshots predating document labels."
  def month_fingerprint(month) do
    month
    |> Map.update!("movements", fn rows ->
      Enum.map(rows, &Map.delete(&1, "identification")) |> Enum.sort()
    end)
    |> Map.update!("open_items", fn rows ->
      Enum.map(rows, &Map.delete(&1, "identification"))
      |> Enum.sort_by(&{&1["module"], &1["document_id"]})
    end)
    |> fingerprint()
  end

  def fingerprint(value),
    do: :crypto.hash(:sha256, :erlang.term_to_binary(value)) |> Base.encode16(case: :lower)

  def totals(rows) do
    values =
      Enum.reduce(rows, %{revenue: @zero, expense: @zero, sales: @zero}, fn row, acc ->
        case row["kind"] do
          "revenue" ->
            amount = Decimal.sub(number!(row["dal"]), number!(row["md"]))
            acc = Map.update!(acc, :revenue, &Decimal.add(&1, amount))

            if AccountMapping.sales?(row["account"]),
              do: Map.update!(acc, :sales, &Decimal.add(&1, amount)),
              else: acc

          "expense" ->
            Map.update!(
              acc,
              :expense,
              &Decimal.add(&1, Decimal.sub(number!(row["md"]), number!(row["dal"])))
            )

          _ ->
            acc
        end
      end)

    values
    |> Map.put(:result, Decimal.sub(values.revenue, values.expense))
    |> Map.put(:other_revenue, Decimal.sub(values.revenue, values.sales))
    |> Map.new(fn {k, v} -> {to_string(k), string(v)} end)
  end

  def number!(value) when is_binary(value) or is_integer(value) do
    case Decimal.parse(to_string(value)) do
      {%Decimal{coef: coefficient} = decimal, ""} when is_integer(coefficient) -> decimal
      _ -> throw(:invalid_amount)
    end
  end

  def number!(_), do: throw(:invalid_amount)

  def date!(value) when is_binary(value) do
    if not Regex.match?(~r/^\d{4}-\d{2}-\d{2}(?:[+-]\d{2}:\d{2})?$/, value),
      do: throw(:invalid_date)

    case Date.from_iso8601(String.slice(value, 0, 10)) do
      {:ok, date} -> date
      _ -> throw(:invalid_date)
    end
  end

  def date!(_), do: throw(:invalid_date)

  defp filter!(row, first, last, posted?) do
    date = date!(row["datUcto"])

    if Date.compare(date, first) == :lt or Date.compare(date, last) == :gt,
      do: throw(:ignored_date_filter)

    if row["zuctovano"] not in [posted?, to_string(posted?)], do: throw(:ignored_posting_filter)
    date
  end

  defp movement!(row, first, last, catalog, posted?) do
    date = filter!(row, first, last, posted?)
    code = reference!(row["ucet"])
    account = account!(catalog, code)
    currency = currency!(row, "pohyb-na-uctech", ["CZK", "EUR", "USD", ""])

    %{
      "account" => code,
      "name" => text!(account["nazev"]),
      "kind" => kind!(account),
      "category" => AccountMapping.category(code),
      "date" => to_string(date),
      "md" => row["sumTuzMd"] |> number!() |> string(),
      "dal" => row["sumTuzDal"] |> number!() |> string(),
      "currency" => currency,
      "journal_id" => text!(row["idUcetniDenik"]),
      "document_id" => text!(row["idDokl"]),
      "module" => text!(row["modul"]),
      "identification" => identification(row, "doklad")
    }
  end

  defp balance!(row, period, catalog) do
    if reference!(row["ucetniObdobi"]) != period["code"], do: throw(:ignored_period_filter)
    currency!(row, "obratova-predvaha", ["CZK"])
    code = reference!(row["ucet"])
    account = account!(catalog, code)
    md = number!(row["obratMdVyb"])
    dal = number!(row["obratDalVyb"])
    opening = Decimal.sub(number!(row["pocatekMd"]), number!(row["pocatekDal"]))
    closing = Decimal.sub(number!(row["zustatekMd"]), number!(row["zustatekDal"]))

    if not Decimal.equal?(Decimal.add(opening, Decimal.sub(md, dal)), closing),
      do: throw(:invalid_balance)

    %{
      "account" => code,
      "name" => text!(account["nazev"]),
      "kind" => kind!(account),
      "md" => string(md),
      "dal" => string(dal),
      "opening" => string(opening),
      "closing" => string(closing)
    }
  end

  defp reconcile!(movements, balances) do
    actual = Enum.group_by(movements, & &1["account"])
    expected = Map.new(balances, &{&1["account"], &1})

    for code <- Enum.uniq(Map.keys(actual) ++ Map.keys(expected)) do
      rows = Map.get(actual, code, [])
      balance = Map.get(expected, code, %{"md" => "0", "dal" => "0"})

      for side <- ["md", "dal"] do
        sum = Enum.reduce(rows, @zero, &Decimal.add(number!(&1[side]), &2))
        if not Decimal.equal?(sum, number!(balance[side])), do: throw(:trial_balance_mismatch)
      end
    end
  end

  defp open_item!(row, date) do
    currency = currency!(row, "saldo-k-datu", ["CZK", "EUR", "USD"])
    booked = date!(row["datUcto"])
    if Date.compare(booked, date) == :gt, do: throw(:ignored_saldo_date)
    module = text!(row["modul"])
    if module not in ["FAV", "PHL", "FAP", "ZAV"], do: throw(:unknown_saldo_module)
    if row["storno"] not in [false, "false"], do: throw(:unsupported_saldo_cancellation)
    total = number!(row["sumCelkem"])
    current = number!(row["sumCelkemAkt"])
    paid = number!(row["juhSumDat"])
    # Differing document values need an independently verified historical correction contract.
    # Foreign-currency partial payments and exchange differences have not been
    # verified against the company ledger. Keep the row, but never publish a
    # seemingly complete CZK debt total from an unverified contract.
    amount =
      if currency == "CZK" and Decimal.equal?(total, current),
        do: string(Decimal.sub(total, paid)),
        else: nil

    due = if row["datSplat"] in [nil, ""], do: nil, else: to_string(date!(row["datSplat"]))

    item = %{
      "module" => module,
      "document_id" => text!(row["idDokl"]),
      "date" => to_string(booked),
      "due" => due,
      "amount" => amount,
      "kind" => if(module in ["FAV", "PHL"], do: "receivable", else: "payable"),
      "identification" => identification(row, "kod")
    }

    # Preserve the shape and confirmation hashes of existing CZK snapshots.
    if currency == "CZK",
      do: item,
      else:
        Map.merge(item, %{
          "currency" => currency,
          "amount_unavailable_reason" => "foreign_currency_saldo"
        })
  end

  defp identification(row, document_field) do
    %{
      "company" => optional_text(row["nazFirmy"], 200) || optional_text(row["firma@showAs"], 200),
      "partner_id" => partner_id(row["firma@internalId"]) || partner_id(row["firma"]),
      "description_truncated" =>
        is_binary(row["popis"]) and String.length(String.trim(row["popis"])) > 500,
      "document_number" => optional_text(row[document_field], 120),
      "description" => optional_text(row["popis"], 500),
      "variable_symbol" => optional_text(row["varSym"], 120),
      "supplier_number" => optional_text(row["cisDosle"], 120),
      "counter_account" =>
        optional_text(row["protiUcet@showAs"], 200) || optional_text(row["protiUcet"], 120)
    }
  end

  # Only explicit internal numeric identifiers are accepted. Mutable code/name references
  # stay unavailable for partner matching until ABRA provides an internal ID.
  defp partner_id(value) when is_integer(value) and value > 0, do: to_string(value)
  defp partner_id("id:" <> value), do: partner_id(value)

  defp partner_id(value) when is_binary(value) do
    if Regex.match?(~r/^[1-9][0-9]*$/, value), do: value, else: nil
  end

  defp partner_id(_), do: nil

  defp optional_text(value, limit) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      text -> if String.length(text) > limit, do: String.slice(text, 0, limit) <> "…", else: text
    end
  end

  defp optional_text(value, _limit) when is_integer(value), do: to_string(value)
  defp optional_text(_, _), do: nil

  defp account!(catalog, code) do
    case Map.fetch(catalog, code) do
      {:ok, account} -> account
      _ -> throw(:unknown_account)
    end
  end

  defp kind!(%{"typUctuK" => "typUctu.vysledkovy", "druhUctuK" => kind}) do
    case kind do
      "druhUctu.naklady" -> "expense"
      "druhUctu.vynosy" -> "revenue"
      _ -> throw(:unknown_account_type)
    end
  end

  defp kind!(%{"typUctuK" => type})
       when type in ["typUctu.rozvahovy", "typUctu.podrozvahovy", "typUctu.zaverkovy"],
       do: "other"

  defp kind!(_), do: throw(:unknown_account_type)

  defp currency!(row, evidence, supported) do
    currency =
      case row["mena"] do
        "code:" <> code when byte_size(code) > 0 -> code
        "" -> ""
        _ -> nil
      end

    if currency in supported do
      currency
    else
      throw(
        {:unsupported_currency, evidence, optional_text(row["mena"], 30) || "missing",
         optional_text(row["idDokl"] || row["ucet"], 80) || "unknown"}
      )
    end
  end

  defp reference!("code:" <> value), do: text!(value)
  defp reference!(_), do: throw(:invalid_reference)
  defp text!(value) when is_integer(value), do: to_string(value)
  defp text!(value) when is_binary(value) and byte_size(value) > 0, do: value
  defp text!(_), do: throw(:missing_field)
  defp string(decimal), do: Decimal.to_string(decimal, :normal)

  defp safely(fun) do
    {:ok, fun.()}
  catch
    reason when is_atom(reason) -> {:error, reason}
    {:unsupported_currency, _, _, _} = reason -> {:error, reason}
  end
end
