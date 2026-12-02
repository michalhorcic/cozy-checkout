defmodule CozyCheckout.Correspondence.MIME do
  @moduledoc "Decode MIME into inert plain text. No attachment data or raw source is persisted."
  alias Mail.Parsers.RFC2822

  def decode(raw, direction, internal_date) do
    mail = RFC2822.parse(raw, charset_handler: &charset/2)
    sender = address(mail.headers["from"])

    recipients =
      Enum.map(List.wrap(mail.headers["to"]) ++ List.wrap(mail.headers["cc"]), &address/1)

    date =
      case mail.headers["date"] do
        %DateTime{} = date -> date
        _ -> internal_date
      end

    if not match?(%DateTime{}, date) or is_nil(sender) or recipients == [] or
         Enum.any?(recipients, &is_nil/1),
       do: throw(:invalid_headers)

    parts = leaves(mail)
    plain = Enum.filter(parts, &(content_type(&1) == "text/plain" and not attachment?(&1)))
    html = Enum.filter(parts, &(content_type(&1) == "text/html" and not attachment?(&1)))

    body =
      if plain != [],
        do: Enum.map_join(plain, "\n", &(&1.body || "")),
        else: Enum.map_join(html, "\n", &html_text(&1.body || ""))

    subject = mail.headers["subject"] || ""

    identity =
      {mail.headers["message-id"], mail.headers["date"], sender, recipients, subject,
       canonical(mail)}

    fingerprint =
      :crypto.hash(:sha256, :erlang.term_to_binary(identity)) |> Base.encode16(case: :lower)

    {:ok,
     %{
       direction: direction,
       sent_at: date,
       sender: sender,
       recipients: recipients,
       subject: subject,
       text_body: clean(body),
       has_attachments: Enum.any?(parts, &attachment?/1),
       message_id_header: mail.headers["message-id"],
       content_fingerprint: fingerprint
     }}
  rescue
    _ -> {:error, "invalid_mime"}
  catch
    _ -> {:error, "invalid_mime"}
  end

  defp address({name, email}) when is_binary(email),
    do: %{"name" => clean(name), "address" => clean(email)}

  defp address(email) when is_binary(email) and email != "", do: %{"address" => clean(email)}
  defp address(_), do: nil
  defp leaves(%{parts: []} = mail), do: [mail]
  defp leaves(mail), do: Enum.flat_map(mail.parts, &leaves/1)

  defp content_type(mail),
    do:
      mail.headers |> Map.get("content-type", ["text/plain"]) |> List.first() |> String.downcase()

  defp attachment?(mail) do
    disposition = List.wrap(mail.headers["content-disposition"])

    List.first(disposition) == "attachment" or
      not String.starts_with?(content_type(mail), "text/") or
      Enum.any?(disposition, &match?({"filename", _}, &1)) or
      Enum.any?(List.wrap(mail.headers["content-type"]), &match?({"name", _}, &1))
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

  defp clean(nil), do: ""

  defp clean(text) do
    if not String.valid?(text), do: throw(:invalid_encoding)
    String.replace(text, <<0>>, "")
  end

  defp charset(label, data) do
    case String.downcase(label) |> String.replace(~r/[-_]/, "") do
      encoding when encoding in ["utf8", "usascii", "ascii"] -> clean(data)
      "iso88591" -> CozyCheckout.Correspondence.Encodings.to_string!(data, :iso_8859_1)
      "iso88592" -> CozyCheckout.Correspondence.Encodings.to_string!(data, :iso_8859_2)
      "windows1250" -> CozyCheckout.Correspondence.Encodings.to_string!(data, :windows_1250)
      "windows1252" -> CozyCheckout.Correspondence.Encodings.to_string!(data, :windows_1252)
      _ -> throw(:unsupported_charset)
    end
  end
end
