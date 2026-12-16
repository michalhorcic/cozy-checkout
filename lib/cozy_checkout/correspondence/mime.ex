defmodule CozyCheckout.Correspondence.MIME do
  @moduledoc "Decode MIME into inert plain text. No attachment data or raw source is persisted."
  alias Mail.Parsers.RFC2822

  @doc "Bounded diagnostic headers, independent of body/MIME decoding. Never returns body text."
  def error_headers(raw) when is_binary(raw) do
    prefix = binary_part(raw, 0, min(byte_size(raw), 16_384))
    # Stop at the header boundary before sanitizing or parsing any text.
    headers = prefix |> :binary.split("\r\n\r\n") |> hd() |> :binary.split("\n\n") |> hd()
    headers = clean(headers, :replace) |> String.replace("\r\n", "\n")

    fields =
      headers
      |> String.split("\n")
      |> Enum.reduce_while([], fn line, acc ->
        cond do
          String.starts_with?(line, [" ", "\t"]) and acc != [] ->
            {:cont, [hd(acc) <> " " <> String.trim(line) | tl(acc)]}

          Regex.match?(~r/^[A-Za-z0-9!#$%&'*+.^_`|~-]+:/, line) ->
            {:cont, [line | acc]}

          true ->
            {:halt, acc}
        end
      end)
      |> Enum.reverse()

    %{
      error_sender: diagnostic_header(fields, "from"),
      error_subject: diagnostic_header(fields, "subject")
    }
  rescue
    _ -> %{error_sender: nil, error_subject: nil}
  end

  defp diagnostic_header(fields, name) do
    header =
      Enum.find(fields, &(String.downcase(String.split(&1, ":", parts: 2) |> hd()) == name))

    if header do
      header = String.replace(header, ~r/\n[ \t]+/, " ")
      value = decode_diagnostic_header(header)

      value
      |> clean(:replace)
      |> String.replace(~r/[\x00-\x1f\x7f]+/, " ")
      |> String.trim()
      |> String.codepoints()
      |> Enum.take(512)
      |> Enum.join()
    end
  end

  defp decode_diagnostic_header(header) do
    case RFC2822.parse_header(header, charset_handler: &charset(&1, &2, :replace)) do
      {"from", {name, email}} -> if name in [nil, ""], do: email, else: "#{name} <#{email}>"
      {_, value} when is_binary(value) -> value
      _ -> header |> String.split(":", parts: 2) |> List.last() |> String.trim()
    end
  rescue
    _ -> header |> String.split(":", parts: 2) |> List.last() |> String.trim()
  catch
    _ -> header |> String.split(":", parts: 2) |> List.last() |> String.trim()
  end

  def decode(raw, direction, internal_date) do
    case decode_mode(raw, direction, internal_date, :strict) do
      {:error, "invalid_encoding"} -> decode_mode(raw, direction, internal_date, :replace)
      result -> result
    end
  end

  defp decode_mode(raw, direction, internal_date, mode) do
    manifest =
      case CozyCheckout.Correspondence.AttachmentMIME.manifest(raw) do
        {:ok, manifest} -> manifest
        {:error, category} -> throw(category)
      end

    mail =
      raw |> normalize_date_header() |> RFC2822.parse(charset_handler: &charset(&1, &2, mode))

    sender = address(mail.headers["from"], mode)

    recipients =
      Enum.map(List.wrap(mail.headers["to"]) ++ List.wrap(mail.headers["cc"]), &address(&1, mode))

    date =
      case mail.headers["date"] do
        %DateTime{} = date -> date
        _ -> internal_date
      end

    if not match?(%DateTime{}, date) or is_nil(sender) or
         Enum.any?(recipients, &is_nil/1),
       do: throw(:invalid_headers)

    parts = leaves(mail)
    plain = Enum.filter(parts, &(content_type(&1) == "text/plain" and not attachment?(&1)))
    html = Enum.filter(parts, &(content_type(&1) == "text/html" and not attachment?(&1)))

    body =
      if plain != [],
        do: Enum.map_join(plain, "\n", &(&1.body || "")),
        else: Enum.map_join(html, "\n", &html_text(clean(&1.body || "", mode)))

    if byte_size(body) > 500_000, do: throw(:text_limit)
    body = clean(body, mode)

    display_text =
      html
      |> Enum.map_join("\n", &clean(&1.body || "", mode))
      |> CozyCheckout.Correspondence.ReadingText.from_html()
      |> case do
        {:ok, text} -> text
        _ -> body
      end

    subject = clean(mail.headers["subject"] || "", mode)

    identity =
      {mail.headers["message-id"], mail.headers["date"] || mail.headers["x-cozy-invalid-date"],
       sender, recipients, subject, canonical(mail)}

    # Distinct malformed bytes must not collapse after replacement, even with equal Message-ID.
    identity = if mode == :replace, do: {identity, source_identity(raw)}, else: identity

    fingerprint =
      :crypto.hash(:sha256, :erlang.term_to_binary(identity)) |> Base.encode16(case: :lower)

    {:ok,
     Map.merge(CozyCheckout.Correspondence.ThreadHeaders.attrs(mail.headers), %{
       direction: direction,
       sent_at: date,
       reply_to:
         Enum.map(List.wrap(mail.headers["reply-to"]), &address(&1, mode))
         |> Enum.reject(&is_nil/1),
       to_recipients: Enum.map(List.wrap(mail.headers["to"]), &address(&1, mode)),
       cc_recipients: Enum.map(List.wrap(mail.headers["cc"]), &address(&1, mode)),
       sender: sender,
       recipients: recipients,
       subject: subject,
       text_body: body,
       display_text: display_text,
       encoding_repaired: mode == :replace,
       has_attachments: manifest != [],
       attachments: manifest,
       message_id_header: mail.headers["message-id"],
       content_fingerprint: fingerprint
     })}
  rescue
    _ -> {:error, "invalid_mime"}
  catch
    reason
    when reason in [
           :unsupported_charset,
           :invalid_encoding,
           :invalid_headers,
           :attachment_limit,
           :message_too_large,
           :text_limit,
           :mime_structure_limit,
           :mime_headers_limit
         ] ->
      {:error, Atom.to_string(reason)}

    _ ->
      {:error, "invalid_mime"}
  end

  # Preserve original malformed bytes in the identity, excluding transport-only headers.
  defp source_identity(raw) do
    case :binary.split(raw, "\r\n\r\n") do
      [headers, body] ->
        stable =
          Regex.split(~r/\r\n(?=[^ \t])/, headers)
          |> Enum.filter(fn header ->
            name = header |> :binary.split(":") |> hd() |> String.downcase()

            name in ~w(from to cc date subject message-id content-type content-transfer-encoding mime-version content-disposition)
          end)
          |> Enum.sort()

        :crypto.hash(:sha256, :erlang.term_to_binary({stable, body}))

      _ ->
        :crypto.hash(:sha256, raw)
    end
  end

  # mail 0.5.2 cannot decode the error tuple produced by a malformed Date header.
  # Rename only an invalid top-level Date before MIME parsing; INTERNALDATE is the fallback.
  # Leave every valid source byte unchanged so existing content fingerprints stay stable.
  defp normalize_date_header(raw) do
    case :binary.split(raw, "\r\n\r\n") do
      [headers, body] ->
        headers =
          Regex.replace(~r/^Date:[^\r\n]*(?:\r\n[ \t][^\r\n]*)*/im, headers, fn header ->
            [_, value] = String.split(header, ":", parts: 2)

            case RFC2822.to_datetime(String.trim(value)) do
              %DateTime{} -> header
              _ -> "X-Cozy-Invalid-" <> header
            end
          end)

        headers <> "\r\n\r\n" <> body

      _ ->
        raw
    end
  end

  defp address({name, email}, mode) when is_binary(email),
    do: %{"name" => clean(name, mode), "address" => clean(email, mode)}

  defp address(email, mode) when is_binary(email) and email != "",
    do: %{"address" => clean(email, mode)}

  defp address(_, _mode), do: nil
  defp leaves(%{parts: []} = mail), do: [mail]

  defp leaves(mail),
    do: if(attachment?(mail), do: [mail], else: Enum.flat_map(mail.parts, &leaves/1))

  defp content_type(mail),
    do:
      mail.headers |> Map.get("content-type", ["text/plain"]) |> List.first() |> String.downcase()

  defp attachment?(mail) do
    disposition = List.wrap(mail.headers["content-disposition"])

    String.downcase(List.first(disposition) || "") == "attachment" or
      not String.starts_with?(content_type(mail), ["text/", "multipart/"]) or
      named_parameter?(disposition, "filename") or
      named_parameter?(List.wrap(mail.headers["content-type"]), "name")
  end

  # mail keeps a single RFC 2231 extended parameter under a composite key.
  # Such text parts are files too, and must never become persisted message text.
  defp named_parameter?(params, name) do
    Enum.any?(params, fn
      {^name, _} -> true
      {{^name, _}, _} -> true
      _ -> false
    end)
  end

  defp canonical(mail),
    do:
      {content_type(mail), mail.headers["content-disposition"], mail.body,
       Enum.map(mail.parts, &canonical/1)}

  defp html_text(html) do
    html
    |> String.replace(~r/<(script|style)\b[^>]*>.*?<\/\1\s*>/is, "")
    |> String.replace(~r/<\s*(br|\/p|\/div|\/li|\/tr|\/h[1-6])\b[^>]*>/i, "\n")
    |> String.replace(~r/<[^>]*>/s, "")
    |> HtmlEntities.decode()
  end

  defp clean(nil, _mode), do: ""

  defp clean(text, mode) do
    text =
      cond do
        String.valid?(text) -> text
        mode == :replace -> replace_invalid(text, [])
        true -> throw(:invalid_encoding)
      end

    String.replace(text, <<0>>, "")
  end

  defp replace_invalid(data, acc) do
    case :unicode.characters_to_binary(data, :utf8, :utf8) do
      valid when is_binary(valid) -> IO.iodata_to_binary(Enum.reverse([valid | acc]))
      {:error, valid, <<_invalid, rest::binary>>} -> replace_invalid(rest, ["�", valid | acc])
      {:incomplete, valid, _rest} -> IO.iodata_to_binary(Enum.reverse(["�", valid | acc]))
    end
  end

  @doc false
  def header_charset(label, data) do
    charset(label, data, :replace)
  catch
    _ -> "priloha"
  end

  defp charset(label, data, mode) do
    case label |> String.trim() |> String.downcase() |> String.replace(~r/[-_]/, "") do
      encoding when encoding in ["utf8", "usascii", "ascii"] ->
        clean(data, mode)

      encoding when encoding in ["latin1", "iso88591"] ->
        CozyCheckout.Correspondence.Encodings.to_string!(data, :iso_8859_1)

      encoding when encoding in ["latin2", "iso88592"] ->
        CozyCheckout.Correspondence.Encodings.to_string!(data, :iso_8859_2)

      encoding when encoding in ["windows1250", "cp1250", "xcp1250"] ->
        CozyCheckout.Correspondence.Encodings.to_string!(data, :windows_1250)

      encoding when encoding in ["windows1252", "cp1252", "xcp1252"] ->
        CozyCheckout.Correspondence.Encodings.to_string!(data, :windows_1252)

      _ ->
        throw(:unsupported_charset)
    end
  end
end
