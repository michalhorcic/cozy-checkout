defmodule CozyCheckout.Correspondence.MessageContent do
  @moduledoc "Quote sections for reading, retaining sanitized HTML formatting where available."
  alias CozyCheckout.Correspondence.{QuotedText, RichText}
  alias HtmlSanitizeEx.Parser

  def sections(text, html) do
    case RichText.normalize(html, :message) do
      {:ok, %{html: clean, text: plain}} when plain != "" -> html_sections(clean, plain)
      _ -> plain_sections(text)
    end
  end

  defp plain_sections(text) do
    Enum.map(QuotedText.sections(text), &Map.put(&1, :html, nil))
  end

  defp html_sections(clean, fallback) do
    {"mail-content", _, tree} =
      :mochiweb_html.parse("<mail-content>" <> clean <> "</mail-content>")

    sections = tree |> text() |> QuotedText.sections()

    cond do
      not Enum.any?(sections, & &1.quoted?) ->
        [%{text: fallback, html: clean, quoted?: false}]

      length(sections) > 64 ->
        # Bound repeated tree slicing for unusually fragmented inline replies.
        # The complete sanitized text still has every section, with no truncation.
        plain_sections(fallback)

      true ->
        {parts, _} =
          Enum.map_reduce(sections, 0, fn part, offset ->
            next = offset + byte_size(part.text)
            {nodes, _} = slice(tree, offset, next, 0)
            {Map.put(part, :html, Parser.to_html(nodes)), next}
          end)

        parts
    end
  rescue
    _ -> plain_sections(fallback)
  end

  # Positions use decoded UTF-8 bytes, including virtual block breaks. Rebuild
  # balanced fragments from the already-sanitized tree, never raw email HTML.
  defp text(nodes) when is_list(nodes), do: Enum.map_join(nodes, &text/1)
  defp text(value) when is_binary(value), do: value
  defp text({tag, _, children}), do: text(children) <> ending(tag)
  defp text(_), do: ""

  defp ending("br"), do: "\n"
  defp ending("p"), do: "\n\n"
  defp ending(tag) when tag in ["ul", "li"], do: "\n"
  defp ending(_), do: ""

  defp slice(nodes, first, last, offset) when is_list(nodes) do
    {selected, offset} =
      Enum.reduce(nodes, {[], offset}, fn node, {selected, offset} ->
        {part, next} = slice(node, first, last, offset)
        {if(is_nil(part), do: selected, else: [part | selected]), next}
      end)

    {Enum.reverse(selected), offset}
  end

  defp slice(value, first, last, offset) when is_binary(value) do
    next = offset + byte_size(value)
    start = max(first, offset)
    stop = min(last, next)
    part = if stop > start, do: binary_part(value, start - offset, stop - start)
    {part, next}
  end

  defp slice({tag, attrs, children}, first, last, offset) do
    {selected, end_children} = slice(children, first, last, offset)
    next = end_children + byte_size(ending(tag))

    part =
      if selected != [] or (next > end_children and first < next and last > end_children),
        do: {tag, attrs, selected}

    {part, next}
  end

  defp slice(_, _first, _last, offset), do: {nil, offset}
end
