defmodule CozyCheckout.Correspondence.Preview do
  @moduledoc "Bounded list snippets containing the current message, without quoted history."

  @separator ~r/[-_]{2,}\s*(?:p[ůu]vodn[íi]\s+zpr[áa]va|original\s+message|forwarded\s+message|přeposlan[áa]\s+zpr[áa]va)\s*[-_]{2,}/iu
  @forwarded ~r/^\s*(?:begin forwarded message|začátek přeposílané zprávy|přeposlaná zpráva):\s*$/iu
  @attribution ~r/^(?:on\s+|dne\s+|dňa\s+|am\s+|\d{1,2}[.\/]\s*).+\b(?:wrote|napsal(?:a|\(a\))?|napísal(?:a|\(a\))?|schrieb)\s*[^:]*:\s*$/iu
  @attribution_start ~r/^(?:(?:on|dne|dňa|am)(?:\s|$)|\d{1,2}[.\/])/iu
  @header ~r/^\s*(from|od|sent|date|datum|odesláno|odeslané|to|komu|an|cc|kopie|subject|předmět|predmet|betreff):\s*\S/iu

  def snippet(text, limit \\ 400)
  def snippet(nil, _limit), do: ""

  def snippet(text, limit) when is_binary(text) and limit in 1..400 do
    text
    |> String.slice(0, 2000)
    |> String.replace("\r\n", "\n")
    |> String.replace("\r", "\n")
    |> String.replace("\u00a0", " ")
    |> String.split("\n")
    |> current([])
    |> Enum.reverse()
    |> Enum.join("\n")
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
    |> String.slice(0, limit)
  end

  defp current([], result), do: result

  defp current([line | rest] = lines, result) do
    cond do
      quoted?(line) ->
        current(rest, result)

      match = Regex.run(@separator, line, return: :index) ->
        [{offset, _}] = match
        [binary_part(line, 0, offset) | result]

      Regex.match?(@forwarded, line) or header_block?(lines) ->
        result

      Regex.match?(~r/^\s*[-_]{5,}\s*$/, line) and header_block?(nonempty(rest)) ->
        result

      count = attribution_lines(lines) ->
        remaining = Enum.drop(lines, count)

        # Keep answers below or between >-quoted lines. An unmarked history
        # after an attribution cannot be distinguished from its old message.
        if quoted?(List.first(nonempty(remaining)) || ""),
          do: current(remaining, result),
          else: result

      true ->
        current(rest, [line | result])
    end
  end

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
