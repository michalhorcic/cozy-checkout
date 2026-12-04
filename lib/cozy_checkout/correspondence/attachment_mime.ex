defmodule CozyCheckout.Correspondence.AttachmentMIME do
  @moduledoc "Bounded MIME manifest and strict transfer decoding. Returned manifests contain metadata only."
  @max_raw 23_000_000
  @max_bytes 15_000_000
  @max_count 20
  def max_raw, do: @max_raw
  def max_bytes, do: @max_bytes
  def max_count, do: @max_count
  def hash(bytes), do: :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)

  def filename(value) do
    value = if is_binary(value) and String.valid?(value), do: value, else: "priloha"

    value =
      value
      |> String.replace(~r/[\x00-\x1f\x7f\/\\]/u, "_")
      |> String.trim()
      |> String.slice(0, 180)

    if value in ["", ".", ".."], do: "priloha", else: value
  end

  def manifest(raw) do
    with {:ok, parts} <- parts(raw) do
      {:ok, Enum.map(parts, fn {meta, _bytes} -> meta end)}
    end
  end

  def extract(raw, locator) do
    with {:ok, parts} <- parts(raw),
         {_meta, bytes} <- Enum.find(parts, fn {meta, _} -> meta.part == locator end) do
      {:ok, bytes}
    else
      _ -> {:error, :attachment_unavailable}
    end
  end

  defp parts(raw) when is_binary(raw) and byte_size(raw) <= @max_raw do
    {parts, _count} = walk(raw, "", 0, 0)

    if length(parts) > @max_count or
         Enum.sum(Enum.map(parts, fn {m, _} -> m.size end)) > @max_bytes,
       do: throw(:attachment_limit)

    {:ok, parts}
  rescue
    _ -> {:error, :invalid_attachment_mime}
  catch
    reason -> {:error, reason}
  end

  defp parts(_), do: {:error, :message_too_large}

  defp walk(_raw, _path, depth, count) when depth > 12 or count >= 100,
    do: throw(:mime_structure_limit)

  defp walk(raw, path, depth, count) do
    [header, body] =
      case :binary.split(raw, "\r\n\r\n") do
        [header] -> [header, ""]
        pair -> pair
      end

    if byte_size(header) > 65_536, do: throw(:mime_headers_limit)

    mail =
      Mail.Parsers.RFC2822.parse(content_headers(header) ++ ["", ""],
        charset_handler: &CozyCheckout.Correspondence.MIME.header_charset/2
      )

    type = List.wrap(mail.headers["content-type"] || "text/plain")
    disposition = List.wrap(mail.headers["content-disposition"])
    mime = type |> hd() |> String.downcase()
    name = param(disposition, "filename") || param(type, "name")

    attachment =
      String.downcase(hd(disposition ++ [""])) == "attachment" or name != nil or
        not String.starts_with?(mime, ["text/", "multipart/"])

    cond do
      String.starts_with?(mime, "multipart/") ->
        boundary = param(type, "boundary")

        if not is_binary(boundary) or byte_size(boundary) > 200 or boundary == "",
          do: throw(:invalid_boundary)

        # Match complete boundary lines, retaining exact octets inside each child.
        regex =
          Regex.compile!(
            "(?:\\A|\\r\\n)--" <> Regex.escape(boundary) <> "(--)?[ \\t]*(?:\\r\\n|\\z)"
          )

        matches = Regex.scan(regex, body, return: :index)
        if length(matches) < 2 or length(matches) > 101, do: throw(:mime_structure_limit)
        if not closing_boundary?(List.last(matches)), do: throw(:invalid_boundary)
        if Enum.any?(Enum.drop(matches, -1), &closing_boundary?/1), do: throw(:invalid_boundary)

        {parts, count} =
          matches
          |> Enum.chunk_every(2, 1, :discard)
          |> Enum.with_index(1)
          |> Enum.reduce({[], count + 1}, fn {[current, next], index}, {acc, n} ->
            [{start, len} | _] = current
            [{stop, _} | _] = next
            child = binary_part(body, start + len, stop - start - len)
            locator = if path == "", do: to_string(index), else: path <> "." <> to_string(index)
            {found, n} = walk(child, locator, depth + 1, n)
            {acc ++ found, n}
          end)

        # An attached multipart is offered once, while its internals still
        # count toward the bounds of the canonical parser that follows.
        if attachment do
          {file_part(mail, body, path, name, mime), count}
        else
          {parts, count}
        end

      attachment ->
        {file_part(mail, body, path, name, mime), count + 1}

      true ->
        encoding = String.downcase(mail.headers["content-transfer-encoding"] || "7bit")
        {:ok, text} = decode(body, encoding)
        if byte_size(text) > 500_000, do: throw(:text_limit)
        {[], count + 1}
    end
  end

  defp file_part(mail, body, path, name, mime) do
    encoding = String.downcase(mail.headers["content-transfer-encoding"] || "7bit")
    {:ok, bytes} = decode(body, encoding)

    meta = %{
      part: if(path == "", do: "1", else: path),
      filename: filename(name),
      content_type: mime,
      size: byte_size(bytes),
      encoding: encoding,
      sha256: hash(bytes)
    }

    [{meta, bytes}]
  end

  # MIME metadata must not depend on malformed address, date or subject headers.
  defp content_headers(header) do
    {_, lines} =
      header
      |> :binary.split("\r\n", [:global])
      |> Enum.reduce({false, []}, fn line, {selected, acc} ->
        if String.starts_with?(line, [" ", "\t"]) do
          {selected, if(selected, do: [line | acc], else: acc)}
        else
          key = line |> :binary.split(":") |> hd() |> String.downcase()
          selected = key in ["content-type", "content-disposition", "content-transfer-encoding"]
          {selected, if(selected, do: [line | acc], else: acc)}
        end
      end)

    Enum.reverse(lines)
  end

  defp closing_boundary?(match), do: match?({_, 2}, Enum.at(match, 1))

  defp param(list, key) do
    # mail 0.5.2 joins numbered RFC 2231 continuations but leaves a single
    # extended parameter as {{name, ""}, encoded_value}.
    Enum.find_value(list, fn
      {{^key, ""}, value} -> extended_param(value)
      _ -> nil
    end) ||
      Enum.find_value(list, fn
        {^key, value} -> value
        _ -> nil
      end)
  end

  defp extended_param(value) do
    case String.split(value, "'", parts: 3) do
      [charset, _language, encoded] ->
        decoded = URI.decode(encoded)

        if charset == "",
          do: decoded,
          else: CozyCheckout.Correspondence.MIME.header_charset(charset, decoded)

      _ ->
        nil
    end
  end

  def decode(body, "base64") do
    case Base.decode64(body |> String.replace(~r/[\r\n\t ]/, "")) do
      {:ok, bytes} -> {:ok, bytes}
      :error -> {:error, :invalid_encoding}
    end
  end

  def decode(body, "quoted-printable") do
    if Regex.match?(~r/=(?![A-Fa-f0-9]{2}|\r\n)/, body),
      do: {:error, :invalid_encoding},
      else: {:ok, :mimemail.decode_quoted_printable(body)}
  end

  def decode(body, encoding) when encoding in ["7bit", "8bit", "binary"], do: {:ok, body}
  def decode(_, _), do: {:error, :invalid_encoding}
end
