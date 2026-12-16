defmodule CozyCheckout.Correspondence.Preview do
  @moduledoc "Bounded list snippets containing the current message, without quoted history."
  alias CozyCheckout.Correspondence.QuotedText

  def snippet(text, limit \\ 400)
  def snippet(nil, _limit), do: ""

  def snippet(text, limit) when is_binary(text) and limit in 1..400 do
    text
    |> String.slice(0, 2000)
    |> String.replace("\u00a0", " ")
    |> QuotedText.sections()
    |> Enum.reject(& &1.quoted?)
    |> Enum.map_join("\n", & &1.text)
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
    |> String.slice(0, limit)
  end
end
