defmodule CozyCheckout.Correspondence.ReadingText do
  @moduledoc "Inert reading text from HTML, separate from the MIME plain-text alternative."

  def from_html(html) when is_binary(html) and byte_size(html) <= 2_000_000 do
    # Reserve two controls for block boundaries; source controls have no visible meaning.
    html = String.replace(html, ~r/[\x00-\x08\x0b\x0c\x0e-\x1f]/, "")
    tree = :mochiweb_html.parse("<mail-reading-root>" <> html <> "</mail-reading-root>")
    bounded!(List.wrap(tree), 0, 0)

    text =
      tree
      |> render(false)
      |> IO.iodata_to_binary()
      |> boundaries()
      |> String.replace("\u00a0", " ")
      |> String.replace("\r\n", "\n")
      |> String.replace(~r/[\t ]+\n/, "\n")
      |> String.replace(~r/\n{3,}/, "\n\n")
      |> String.trim()

    if text != "" and byte_size(text) <= 500_000, do: {:ok, text}, else: :unavailable
  rescue
    _ -> :unavailable
  end

  def from_html(_), do: :unavailable

  # Adjacent blocks share a boundary instead of adding empty lines for every wrapper.
  defp boundaries(text) do
    Regex.replace(~r/[\t ]*[\x01\x02][\t \x01\x02]*/, text, fn marks ->
      if String.contains?(marks, <<2>>), do: "\n\n", else: "\n"
    end)
  end

  defp bounded!(_, depth, _) when depth > 64, do: raise(ArgumentError)
  defp bounded!(_, _, count) when count > 40_000, do: raise(ArgumentError)
  defp bounded!([], _, count), do: count

  defp bounded!([{_, _, children} | rest], depth, count) do
    count = bounded!(children, depth + 1, count + 1)
    bounded!(rest, depth, count)
  end

  defp bounded!([_ | rest], depth, count), do: bounded!(rest, depth, count + 1)

  defp render(nodes, pre?) when is_list(nodes), do: Enum.map(nodes, &render(&1, pre?))
  defp render(text, true) when is_binary(text), do: text
  defp render(text, false) when is_binary(text), do: String.replace(text, ~r/\s+/u, " ")

  defp render({tag, _, _}, _) when tag in ~w(head script style template svg math iframe object),
    do: ""

  defp render({tag, _, _}, _) when tag in ~w(br hr), do: "\n"
  defp render({"pre", _, children}, _), do: [<<2>>, render(children, true), <<2>>]

  defp render({"a", attrs, children}, pre?) do
    label = render(children, pre?) |> IO.iodata_to_binary()
    href = List.keyfind(attrs, "href", 0)

    case href do
      {_, url} ->
        if Regex.match?(~r/\A(?:https?:\/\/[^\s]+|mailto:[^\s]+)\z/iu, url) and
             not Regex.match?(~r/[\p{Cc}\p{Cf}\s]/u, url) and String.trim(label) != url,
           do: [label, " (", url, ")"],
           else: label

      _ ->
        label
    end
  end

  defp render({"blockquote", _, children}, pre?) do
    quote = children |> render(pre?) |> IO.iodata_to_binary() |> boundaries() |> String.trim()
    [<<2>>, "> ", String.replace(quote, "\n", "\n> "), <<2>>]
  end

  defp render({tag, _, children}, pre?) when tag in ~w(p h1 h2 h3 h4 h5 h6),
    do: [<<2>>, render(children, pre?), <<2>>]

  defp render({"ol", attrs, children}, pre?) do
    start =
      with {_, value} <- List.keyfind(attrs, "start", 0),
           true <- byte_size(value) <= 7,
           {number, ""} <- Integer.parse(value),
           do: number,
           else: (_ -> 1)

    {items, _} =
      Enum.map_reduce(children, start, fn
        {"li", _, content}, number ->
          {list_item(content, pre?, "#{number}. "), number + 1}

        node, number ->
          {render(node, pre?), number}
      end)

    [<<1>>, items, <<1>>]
  end

  defp render({tag, _, children}, pre?)
       when tag in ~w(div section article header footer tr ul),
       do: [<<1>>, render(children, pre?), <<1>>]

  defp render({"li", _, children}, pre?), do: list_item(children, pre?, "• ")
  defp render({tag, _, children}, pre?) when tag in ~w(td th), do: [render(children, pre?), "\t"]

  defp render({"img", attrs, _}, _) do
    case List.keyfind(attrs, "alt", 0) do
      {_, alt} when alt != "" -> [" [", alt, "] "]
      _ -> ""
    end
  end

  defp render({_, _, children}, pre?), do: render(children, pre?)
  defp render(_, _), do: ""

  defp list_item(children, pre?, marker) do
    text = children |> render(pre?) |> IO.iodata_to_binary() |> boundaries() |> String.trim()
    [<<1>>, marker, text, <<1>>]
  end
end
