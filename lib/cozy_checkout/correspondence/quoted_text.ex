defmodule CozyCheckout.Correspondence.QuotedText do
  @moduledoc "Lossless current/quoted text sections shared by snippets and message readers."

  @separator ~r/[-_]{2,}\s*(?:p[ůu]vodn[íi]\s+zpr[áa]va|original\s+message|forwarded\s+message|přeposlan[áa]\s+zpr[áa]va)\s*[-_]{2,}/iu
  @forwarded ~r/^\s*(?:begin forwarded message|začátek přeposílané zprávy|přeposlaná zpráva):\s*$/iu
  @attribution ~r/^(?:on\s+|dne\s+|dňa\s+|am\s+|\d{1,2}[.\/]\s*).+\b(?:wrote|napsal(?:a|\(a\))?|napísal(?:a|\(a\))?|schrieb)\s*[^:]*:\s*$/iu
  @attribution_start ~r/^(?:(?:on|dne|dňa|am)(?:\s|$)|\d{1,2}[.\/])/iu
  @header ~r/^\s*(from|od|sent|date|datum|odesláno|odeslané|to|komu|an|cc|kopie|subject|předmět|predmet|betreff):\s*\S/iu

  def sections(nil), do: []

  def sections(text) when is_binary(text) do
    text
    |> String.split(~r/(?<=\n)|(?<=\r)(?!\n)/u, trim: true)
    |> classify([])
    |> Enum.reverse()
    |> Enum.map(fn {quoted?, pieces} ->
      %{quoted?: quoted?, text: pieces |> Enum.reverse() |> IO.iodata_to_binary()}
    end)
  end

  defp classify([], result), do: result

  defp classify([line | rest] = lines, result) do
    cond do
      quoted?(line) or (String.trim(line) == "" and match?([{true, _} | _], result)) ->
        classify(rest, add(result, true, line))

      match = Regex.run(@separator, line, return: :index) ->
        [{offset, _}] = match

        result
        |> add(false, binary_part(line, 0, offset))
        |> add(true, [binary_part(line, offset, byte_size(line) - offset) | rest])

      Regex.match?(@forwarded, line) or header_block?(lines) ->
        add(result, true, lines)

      Regex.match?(~r/^\s*[-_]{5,}\s*$/, line) and header_block?(nonempty(rest)) ->
        add(result, true, lines)

      count = attribution_lines(lines) ->
        remaining = Enum.drop(lines, count)

        # Keep answers below or between >-quoted lines. An unmarked history
        # after an attribution cannot be distinguished from its old message.
        if quoted?(List.first(nonempty(remaining)) || ""),
          do: classify(remaining, add(result, true, Enum.take(lines, count))),
          else: add(result, true, lines)

      true ->
        classify(rest, add(result, false, line))
    end
  end

  defp add(result, _quoted?, ""), do: result
  defp add([{quoted?, pieces} | rest], quoted?, text), do: [{quoted?, [text | pieces]} | rest]
  defp add(result, quoted?, text), do: [{quoted?, [text]} | result]

  defp quoted?(line), do: Regex.match?(~r/^\s*>/, line)
  defp nonempty(lines), do: Enum.drop_while(lines, &(String.trim(&1) == ""))

  defp attribution_lines([first | _] = lines) do
    if Regex.match?(@attribution_start, String.trim(first)) do
      lines
      |> Enum.take(6)
      |> Enum.with_index(1)
      |> Enum.reduce_while({[], nil}, fn {line, count}, {parts, _} ->
        parts = [String.trim(line) | parts]
        label = parts |> Enum.reverse() |> Enum.join(" ")

        cond do
          byte_size(label) > 600 ->
            {:halt, {parts, nil}}

          Regex.match?(@attribution, label) and Regex.match?(~r/[\d@]/u, label) ->
            {:halt, {parts, count}}

          true ->
            {:cont, {parts, nil}}
        end
      end)
      |> elem(1)
    end
  end

  # A lone "From:" or a date in the new text is not enough to hide content.
  # Require a clustered sender, date and another recognized mail header.
  defp header_block?([line | rest]) do
    if Regex.match?(@header, line) do
      headers =
        [line | rest]
        |> Enum.take(12)
        |> Enum.reject(&(String.trim(&1) == ""))
        |> Enum.take_while(&Regex.match?(@header, &1))
        |> Enum.map(fn value ->
          [_, key] = Regex.run(@header, value)

          case String.downcase(key) do
            key when key in ~w(from od) -> :sender
            key when key in ~w(sent date datum odesláno odeslané) -> :date
            key when key in ~w(to komu an) -> :to
            key when key in ~w(subject předmět predmet betreff) -> :subject
            _ -> :cc
          end
        end)
        |> Enum.uniq()

      :sender in headers and :date in headers and length(headers) >= 3
    else
      false
    end
  end

  defp header_block?([]), do: false
end
