defmodule CozyCheckout.Correspondence.ReplyContent do
  @moduledoc "Validates the exact user-confirmed text and builds one immutable MIME message."
  alias CozyCheckout.Correspondence.{Draft, MIME, ReplyConfig, RichText}

  def missing_subject?(value),
    do: Regex.match?(~r/\A(?:(?:re|fw|fwd)\s*:\s*)*\z/iu, String.trim(value || ""))

  def build(draft, attrs, source, from) do
    cs = Draft.changeset(draft, attrs)
    data = Ecto.Changeset.apply_changes(cs)
    to = addresses(data.to)

    cc =
      addresses(data.cc)
      |> Enum.reject(fn address ->
        Enum.any?(to, &(String.downcase(&1) == String.downcase(address)))
      end)

    body = Enum.reject([data.body, data.signature], &(&1 in [nil, ""])) |> Enum.join("\n\n")

    html_body =
      Enum.map_join(
        [{data.body_html, data.body}, {data.signature_html, data.signature}],
        fn {html, text} ->
          RichText.editor_value(html, text)
        end
      )

    cond do
      not cs.valid? ->
        {:error, cs}

      to == [] or length(to ++ cc) > 50 or not Enum.all?(to ++ cc, &ReplyConfig.valid_address?/1) ->
        {:error, :invalid_recipients}

      missing_subject?(data.subject) ->
        {:error, :missing_subject}

      String.trim(data.body || "") == "" ->
        {:error, :empty_reply}

      String.contains?(body, <<0>>) ->
        {:error, :invalid_body}

      Regex.match?(~r/\{\{[^}]+\}\}/, body <> data.subject) ->
        {:error, :missing_values}

      true ->
        now = DateTime.utc_now()
        id = Ecto.UUID.generate()
        domain = String.split(from, "@") |> List.last()
        message_id = "<#{id}@#{domain}>"
        parent = valid_id(source && source.normalized_message_id)

        references =
          (if(source, do: source.reference_ids, else: []) ++ List.wrap(parent))
          |> Enum.filter(&(valid_id(&1) != nil))
          |> Enum.uniq()
          |> Enum.take(-10)

        references =
          Enum.reduce(Enum.reverse(references), [], fn ref, acc ->
            if byte_size(Enum.join([ref | acc], " ")) < 850, do: [ref | acc], else: acc
          end)

        headers = [
          {"From", from},
          {"To", Enum.join(to, ", ")},
          {"Subject", data.subject},
          {"Date", Calendar.strftime(now, "%a, %d %b %Y %H:%M:%S +0000")},
          {"Message-ID", message_id},
          {"MIME-Version", "1.0"}
        ]

        headers = if cc == [], do: headers, else: headers ++ [{"Cc", Enum.join(cc, ", ")}]
        headers = if parent, do: headers ++ [{"In-Reply-To", "<#{parent}>"}], else: headers

        headers =
          if references == [],
            do: headers,
            else: headers ++ [{"References", Enum.map_join(references, " ", &"<#{&1}>")}]

        with {:ok, raw} <- encode(headers, body, html_body),
             {:ok, decoded} <- MIME.decode(raw, "outgoing", now) do
          {:ok,
           %{
             id: id,
             from_address: from,
             to_addresses: to,
             cc_addresses: cc -- to,
             subject: data.subject,
             body: body,
             html_body: html_body,
             raw: raw,
             message_id_header: message_id,
             content_fingerprint: decoded.content_fingerprint,
             inserted_at: now,
             updated_at: now
           }}
        else
          _ -> {:error, :invalid_body}
        end
    end
  end

  defp encode(headers, body, html_body) do
    html =
      "<!doctype html><html><body style='font-family: sans-serif; line-height: 1.5'>" <>
        html_body <> "</body></html>"

    parts = [
      {"text", "plain",
       [{"Content-Type", "text/plain; charset=utf-8"}, {"Content-Transfer-Encoding", "base64"}],
       %{}, body},
      {"text", "html",
       [{"Content-Type", "text/html; charset=utf-8"}, {"Content-Transfer-Encoding", "base64"}],
       %{}, html}
    ]

    {:ok, :mimemail.encode({"multipart", "alternative", headers, %{}, parts})}
  rescue
    _ -> {:error, :invalid_recipients}
  end

  defp addresses(value),
    do:
      String.split(value || "", [",", ";"], trim: true)
      |> Enum.map(&String.trim/1)
      |> Enum.uniq_by(&String.downcase/1)

  defp valid_id(id) when is_binary(id) and byte_size(id) <= 200 do
    if Regex.match?(~r/\A[^<>\s@]+@[^<>\s@]+\z/, id), do: id
  end

  defp valid_id(_), do: nil
end
