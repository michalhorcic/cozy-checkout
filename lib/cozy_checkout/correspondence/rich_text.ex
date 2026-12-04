defmodule CozyCheckout.Correspondence.RichText do
  @moduledoc "Restricted mailbox HTML. Text is always derived from the sanitized HTML."
  alias HtmlSanitizeEx.{Parser, Traverser}

  defmodule Policy do
    use HtmlSanitizeEx

    for tag <- ~w(p br strong em ul li a) do
      allow_tag_with_these_attributes(tag, [])
    end

    def scrub({tag, _attrs, children}) when tag in ["b", "i"],
      do: {if(tag == "b", do: "strong", else: "em"), [], children}

    def scrub({tag, _, _}) when tag in ~w(script style svg math iframe object template), do: ""

    def scrub_attribute("a", {"href", value}) do
      # The HTML parser has already decoded character references. Reject even
      # embedded whitespace/control characters rather than repairing the URL.
      if Regex.match?(~r/\A(?:https?:\/\/[^\s]+|mailto:[^\s]+)\z/iu, value) and
           not Regex.match?(~r/[\p{Cc}\p{Cf}\s]/u, value),
         do: {"href", value}
    end
  end

  def normalize(html, kind \\ :body)

  def normalize(html, kind) when is_binary(html) do
    limit =
      case kind do
        :signature -> 32_000
        :message -> 432_000
        _ -> 400_000
      end

    if byte_size(html) > limit or not String.valid?(html) or String.contains?(html, <<0>>) do
      {:error, "HTML je příliš dlouhé nebo neplatné"}
    else
      tree = Parser.parse(html)
      bounded!(List.wrap(tree), 0, 0, if(kind == :message, do: 40_000, else: 20_000))
      sanitized = Traverser.traverse(tree, Policy)
      clean = Parser.to_html(sanitized)
      text = sanitized |> text() |> String.replace("\u00a0", " ") |> String.trim()

      max_text =
        case kind do
          :signature -> 4000
          :message -> 104_002
          _ -> 100_000
        end

      if String.length(text) <= max_text,
        do: {:ok, %{html: clean, text: text}},
        else: {:error, "Text je příliš dlouhý"}
    end
  rescue
    _ -> {:error, "HTML je neplatné nebo příliš složité"}
  end

  def normalize(_, _), do: {:error, "Neplatné HTML"}

  def from_text(text) do
    text = text || ""
    escaped = text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
    "<p>" <> String.replace(escaped, "\n", "<br>") <> "</p>"
  end

  def editor_value(nil, text), do: from_text(text)
  def editor_value(html, _text), do: html

  def safe(html) do
    case normalize(html, :message) do
      {:ok, value} -> Phoenix.HTML.raw(value.html)
      _ -> nil
    end
  end

  # Iterative siblings, bounded nesting and total nodes, before recursive scrubbing.
  defp bounded!(_, depth, _, _) when depth > 64, do: raise(ArgumentError)
  defp bounded!(_, _, count, max) when count > max, do: raise(ArgumentError)
  defp bounded!([], _depth, count, _max), do: count

  defp bounded!([{_, _, children} | rest], depth, count, max) do
    count = bounded!(children, depth + 1, count + 1, max)
    bounded!(rest, depth, count, max)
  end

  defp bounded!([_ | rest], depth, count, max), do: bounded!(rest, depth, count + 1, max)

  defp text(nodes) when is_list(nodes), do: Enum.map_join(nodes, &text/1)
  defp text(value) when is_binary(value), do: value
  defp text({"br", _, _}), do: "\n"

  defp text({"a", attrs, children}) do
    label = text(children)

    case List.keyfind(attrs, "href", 0) do
      {_, href} when href != label -> label <> " (" <> href <> ")"
      _ -> label
    end
  end

  defp text({"li", _, children}), do: "• " <> String.trim(text(children)) <> "\n"
  defp text({tag, _, children}) when tag in ["p", "ul"], do: text(children) <> "\n\n"
  defp text({_, _, children}), do: text(children)
  defp text(_), do: ""

  @doc "Normalize both representations together, including legacy plain-text writers."
  def changeset(cs, attrs, pairs) do
    Enum.reduce(pairs, cs, fn {plain, html, kind}, cs ->
      cond do
        Map.has_key?(attrs, html) or Map.has_key?(attrs, to_string(html)) ->
          value = Map.get(attrs, html, Map.get(attrs, to_string(html)))
          put_content(cs, plain, html, value, kind)

        Map.has_key?(attrs, plain) or Map.has_key?(attrs, to_string(plain)) ->
          value = Map.get(attrs, plain, Map.get(attrs, to_string(plain)))
          put_content(cs, plain, html, from_text(value), kind)

        not is_nil(Ecto.Changeset.get_field(cs, html)) ->
          put_content(cs, plain, html, Ecto.Changeset.get_field(cs, html), kind)

        true ->
          cs
      end
    end)
  end

  defp put_content(cs, plain, html, value, kind) do
    case normalize(value, kind) do
      {:ok, value} ->
        cs
        |> Ecto.Changeset.put_change(html, value.html)
        |> Ecto.Changeset.put_change(plain, value.text)

      {:error, reason} ->
        Ecto.Changeset.add_error(cs, html, reason)
    end
  end
end
