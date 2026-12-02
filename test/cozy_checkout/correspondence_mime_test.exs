defmodule CozyCheckout.CorrespondenceMIMETest do
  use ExUnit.Case, async: true
  alias CozyCheckout.Correspondence.MIME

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

    assert {:error, "invalid_encoding"} =
             MIME.decode(
               message(
                 "Content-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n",
                 "/w=="
               ),
               "incoming",
               nil
             )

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

  defp message(headers, body) do
    "From: School <school@example.com>\r\nTo: house@example.com\r\nDate: Wed, 02 Dec 2026 12:00:00 +0000\r\nSubject: Pobyt\r\n#{headers}\r\n#{body}\r\n"
  end
end
