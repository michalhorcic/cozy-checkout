defmodule CozyCheckout.CorrespondenceMIMETest do
  use ExUnit.Case, async: true
  alias CozyCheckout.Correspondence.MIME

  test "reading text prefers HTML structure without changing plain MIME content or identity" do
    raw =
      message(
        "Content-Type: multipart/alternative; boundary=reading\r\n",
        "--reading\r\nContent-Type: text/plain; charset=UTF-8\r\n\r\n" <>
          "S pozdravemBc. Host\r\n" <>
          "--reading\r\nContent-Type: text/html; charset=UTF-8\r\n\r\n" <>
          "<div>S pozdravem</div><div>Bc. Host</div>\r\n--reading--"
      )

    assert {:ok, attrs} = MIME.decode(raw, "incoming", nil)
    assert String.trim(attrs.text_body) == "S pozdravemBc. Host"
    assert attrs.display_text == "S pozdravem\nBc. Host"
    assert {:ok, copy} = MIME.decode("Received: by copy\r\n" <> raw, "incoming", nil)
    assert copy.content_fingerprint == attrs.content_fingerprint
  end

  test "plain-only and empty HTML alternatives use the original text for reading" do
    assert {:ok, attrs} = MIME.decode(message("", "First\r\n\r\nSecond"), "incoming", nil)
    assert attrs.display_text == attrs.text_body

    raw =
      message(
        "Content-Type: multipart/alternative; boundary=reading\r\n",
        "--reading\r\nContent-Type: text/plain\r\n\r\nOriginal text\r\n" <>
          "--reading\r\nContent-Type: text/html\r\n\r\n<p><br></p>\r\n--reading--"
      )

    assert {:ok, attrs} = MIME.decode(raw, "incoming", nil)
    assert attrs.display_text == attrs.text_body
  end

  test "diagnostic headers survive broken MIME without persisting body or controls" do
    raw =
      "From: =?UTF-8?B?xaBrb2xh?= <school@example.com>\r\nSubject: =?UTF-8?B?RG90YXo=?=\r\n na pobyt\r\nContent-Type: text/plain; charset=unknown\r\n\r\nPrivate body\r\nSubject: body injection"

    assert %{error_sender: "Škola <school@example.com>", error_subject: "Dotaz na pobyt"} =
             MIME.error_headers(raw)

    assert %{error_sender: nil, error_subject: nil} =
             MIME.error_headers("broken\nSubject: not a header")

    assert %{error_subject: "Safetitle"} =
             MIME.error_headers("Subject: Safe\0title\r\n\r\nPrivate")

    preview =
      MIME.error_headers(
        "From: sender@example.com\nSubject: " <> String.duplicate("x", 1000) <> "\n\nPrivate"
      )

    assert String.length(preview.error_subject) == 512
    assert preview.error_sender == "sender@example.com"
    combined = MIME.error_headers("Subject: " <> String.duplicate("a\u0301", 1000) <> "\r\n\r\n")
    assert length(String.codepoints(combined.error_subject)) == 512
  end

  test "accepts common charset aliases and preserves Central European text" do
    for charset <- ["CP1250", "windows-1250", "x-cp1250"] do
      encoded =
        CozyCheckout.Correspondence.Encodings.from_string!("Příjezd školy", :windows_1250)
        |> Base.encode64()

      raw =
        message(
          "Content-Type: text/plain; charset=#{charset}\r\nContent-Transfer-Encoding: base64\r\n",
          encoded
        )

      assert {:ok, attrs} = MIME.decode(raw, "incoming", nil)
      assert attrs.text_body == "Příjezd školy"
    end
  end

  test "invalid Date uses the server internal date without inventing a date" do
    raw =
      message("", "Čitelný text")
      |> String.replace("Wed, 02 Dec 2026 12:00:00 +0000", "invalid date")

    assert {:ok, attrs} = MIME.decode(raw, "incoming", ~U[2026-12-01 09:00:00Z])
    assert attrs.sent_at == ~U[2026-12-01 09:00:00Z]
    assert attrs.text_body == "Čitelný text"
    assert {:error, "invalid_headers"} = MIME.decode(raw, "incoming", nil)
  end

  test "separates unsupported charset, invalid encoding and missing headers without leaking values" do
    assert {:error, "unsupported_charset"} =
             MIME.decode(
               message("Content-Type: text/plain; charset=secret-unknown\r\n", "body"),
               "incoming",
               nil
             )

    assert {:ok, repaired} =
             MIME.decode(
               message(
                 "Content-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n",
                 "/w=="
               ),
               "incoming",
               nil
             )

    assert repaired.encoding_repaired
    assert repaired.text_body == "�"
    assert {:error, "invalid_headers"} = MIME.decode("\r\nbroken", "incoming", nil)
  end

  test "Bcc mail without visible recipients is valid and does not invent an address" do
    raw = message("", "Skrytá kopie") |> String.replace("To: house@example.com\r\n", "")
    assert {:ok, attrs} = MIME.decode(raw, "incoming", nil)
    assert attrs.recipients == []

    assert CozyCheckout.Correspondence.Message.changeset(
             %CozyCheckout.Correspondence.Message{},
             attrs
           ).valid?
  end

  test "repair preserves valid UTF-8 around invalid and incomplete sequences" do
    raw =
      message(
        "Content-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n",
        Base.encode64("Příjezd " <> <<255>> <> " školy " <> <<197>>)
      )

    assert {:ok, attrs} = MIME.decode(raw, "incoming", nil)
    assert attrs.encoding_repaired
    assert attrs.text_body == "Příjezd � školy �"
    assert String.valid?(attrs.text_body)
    assert {:ok, valid} = MIME.decode(message("", "Český text �"), "incoming", nil)
    refute valid.encoding_repaired
    assert valid.text_body == "Český text �"
  end

  test "replacement does not collapse distinct corrupt content or duplicate transport copies" do
    headers =
      "Content-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\nMessage-ID: <collision@example.com>\r\n"

    raw = message(headers, Base.encode64("Text " <> <<255>>))
    other = message(headers, Base.encode64("Text " <> <<254>>))
    assert {:ok, first} = MIME.decode(raw, "incoming", nil)
    assert {:ok, second} = MIME.decode(other, "incoming", nil)
    assert first.text_body == second.text_body
    refute first.content_fingerprint == second.content_fingerprint
    assert {:ok, copy} = MIME.decode("Received: by another server\r\n" <> raw, "incoming", nil)
    assert first.content_fingerprint == copy.content_fingerprint
  end

  test "invalid HTML text is repaired before conversion and remains inert" do
    html =
      "<p>Příjezd " <> <<255>> <> "</p><script>evil()</script><img src=https://tracker.invalid>"

    raw =
      message(
        "Content-Type: text/html; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n",
        Base.encode64(html)
      )

    assert {:ok, attrs} = MIME.decode(raw, "incoming", nil)
    assert attrs.encoding_repaired
    assert attrs.text_body =~ "Příjezd �"
    refute attrs.text_body =~ "evil"
    refute attrs.text_body =~ "tracker"
  end

  defp message(headers, body) do
    "From: School <school@example.com>\r\nTo: house@example.com\r\nDate: Wed, 02 Dec 2026 12:00:00 +0000\r\nSubject: Pobyt\r\n#{headers}\r\n#{body}\r\n"
  end
end
