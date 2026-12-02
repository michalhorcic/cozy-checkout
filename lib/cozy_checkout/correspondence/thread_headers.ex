defmodule CozyCheckout.Correspondence.ThreadHeaders do
  @moduledoc "Conservative RFC message identifiers. The case-sensitive identifier is preserved."
  def ids(value) when is_binary(value) and byte_size(value) <= 8192 do
    if String.valid?(value) do
      Regex.scan(~r/<([^<>\s@]+@[^<>\s@]+)>/, value, capture: :all_but_first)
      |> List.flatten()
      |> Enum.uniq()
      |> Enum.take(100)
    else
      []
    end
  end

  def ids(_), do: []

  def message_id(value) do
    case ids(value) do
      [id] -> id
      _ -> nil
    end
  end

  def attrs(headers) do
    %{
      normalized_message_id: message_id(headers["message-id"]),
      in_reply_to: ids(headers["in-reply-to"]),
      reference_ids: ids(headers["references"]),
      thread_headers_loaded: true
    }
  end
end
