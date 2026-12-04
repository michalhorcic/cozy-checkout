defmodule CozyCheckout.CorrespondenceAttachmentMIMETest do
  use ExUnit.Case, async: true
  alias CozyCheckout.Correspondence.{AttachmentMIME, MIME, ReplyContent, Draft}

  defp message(body) do
    "From: school@example.org\r\nTo: house@example.org\r\nSubject: Files\r\nDate: Fri, 04 Dec 2026 12:00:00 +0000\r\nMessage-ID: <files@example.org>\r\n" <>
      body
  end

  defp file(name, bytes) do
    "Content-Type: application/octet-stream\r\nContent-Disposition: attachment; filename*=UTF-8''" <>
      URI.encode(name, &URI.char_unreserved?/1) <>
      "\r\nContent-Transfer-Encoding: base64\r\n\r\n" <> Base.encode64(bytes)
  end

  defp mixed(parts),
    do:
      "Content-Type: multipart/mixed; boundary=outer\r\n\r\n--outer\r\n" <>
        Enum.join(parts, "\r\n--outer\r\n") <> "\r\n--outer--\r\n"

  test "manifest preserves exact binary octets, Unicode names and nested locators without payload" do
    bytes = <<0, 255, 13, 10, 128, 42>>

    raw =
      message(
        mixed([
          "Content-Type: text/plain; charset=UTF-8\r\n\r\nText",
          "Content-Type: multipart/related; boundary=inner\r\n\r\n--inner\r\n" <>
            file("Žádost.pdf", bytes) <> "\r\n--inner--\r\n"
        ])
      )

    assert {:ok, [meta]} = AttachmentMIME.manifest(raw)
    assert meta.part == "2.1"
    assert meta.filename == "Žádost.pdf"
    assert meta.size == byte_size(bytes)
    assert meta.sha256 == AttachmentMIME.hash(bytes)
    refute Map.has_key?(meta, :body)
    refute Map.has_key?(meta, :bytes)
    assert {:ok, ^bytes} = AttachmentMIME.extract(raw, "2.1")
    assert {:ok, decoded} = MIME.decode(raw, "incoming", nil)
    assert decoded.text_body == "Text"
    assert decoded.has_attachments
  end

  test "RFC 2231 single and continued names preserve charset and literal plus" do
    for disposition <- [
          "attachment; filename=backup.txt; filename*=UTF-8'cs'%C5%BD%C3%A1dost%2B1.pdf",
          "attachment; filename*0*=UTF-8''%C5%BD%C3%A1; filename*1*=dost%2B1.pdf"
        ] do
      raw =
        message(
          "Content-Type: application/octet-stream\r\nContent-Disposition: " <>
            disposition <>
            "\r\nContent-Transfer-Encoding: base64\r\n\r\nYQ=="
        )

      assert {:ok, [%{filename: "Žádost+1.pdf"}]} = AttachmentMIME.manifest(raw)
    end
  end

  test "text files with extended filename or name parameters never become message text" do
    bytes = "PRIVATE TEXT ATTACHMENT"

    for headers <- [
          "Content-Type: text/plain; charset=UTF-8\r\nContent-Disposition: inline; filename*=UTF-8''%C5%BD%C3%A1dost.txt",
          "Content-Type: text/plain; charset=UTF-8; name*=UTF-8''%C5%BD%C3%A1dost.txt"
        ] do
      raw =
        message(
          headers <> "\r\nContent-Transfer-Encoding: base64\r\n\r\n" <> Base.encode64(bytes)
        )

      assert {:ok, attrs} = MIME.decode(raw, "incoming", nil)
      assert attrs.text_body == ""
      assert attrs.has_attachments
      assert [%{filename: "Žádost.txt"}] = attrs.attachments
      refute inspect(ReplyContent.metadata(attrs)) =~ bytes
      assert {:ok, ^bytes} = AttachmentMIME.extract(raw, "1")
    end
  end

  test "inline and attached messages are files, never imported as message body" do
    nested = message("Content-Type: text/plain\r\n\r\nPRIVATE ATTACHED TEXT")

    raw =
      message(
        mixed([
          "Content-Type: text/plain\r\n\r\nPublic body",
          "Content-Type: text/html\r\nContent-Disposition: inline; filename=page.html\r\n\r\n<script>private</script>",
          "Content-Type: message/rfc822\r\nContent-Disposition: attachment; filename=original.eml\r\nContent-Transfer-Encoding: base64\r\n\r\n" <>
            Base.encode64(nested)
        ])
      )

    assert {:ok, files} = AttachmentMIME.manifest(raw)
    assert length(files) == 2
    assert {:ok, ^nested} = AttachmentMIME.extract(raw, "3")
    assert {:ok, attrs} = MIME.decode(raw, "incoming", nil)
    assert attrs.text_body == "Public body"
    refute inspect(ReplyContent.metadata(attrs)) =~ "PRIVATE ATTACHED TEXT"
  end

  test "attachment multipart does not leak its text leaves" do
    raw =
      message(
        mixed([
          "Content-Type: multipart/mixed; boundary=inner\r\nContent-Disposition: attachment; filename=bundle.mime\r\n\r\n--inner\r\nContent-Type: text/plain\r\n\r\nPRIVATE\r\n--inner--"
        ])
      )

    assert {:ok, attrs} = MIME.decode(raw, "incoming", nil)
    assert attrs.text_body == ""
    assert length(attrs.attachments) == 1
  end

  test "inline text without a filename remains the ordinary message body" do
    raw =
      message(
        "Content-Type: text/plain; charset=UTF-8\r\nContent-Disposition: inline\r\nContent-Transfer-Encoding: base64\r\n\r\n" <>
          Base.encode64("Normal text")
      )

    assert {:ok, []} = AttachmentMIME.manifest(raw)
    assert {:ok, attrs} = MIME.decode(raw, "incoming", nil)
    assert attrs.text_body == "Normal text"
    refute attrs.has_attachments
  end

  test "strict transfer encodings, empty files, safe names and malformed boundaries" do
    assert {:ok, "a=b\r\nc"} = AttachmentMIME.decode("a=3Db\r\nc", "quoted-printable")
    assert {:error, _} = AttachmentMIME.decode("a=GG", "quoted-printable")
    assert {:error, _} = AttachmentMIME.decode("????", "base64")
    assert {:error, _} = AttachmentMIME.decode("data", "x-unknown")
    assert {:ok, [meta]} = AttachmentMIME.manifest(message(file("../\r\n\".txt", "")))
    assert meta.size == 0
    refute meta.filename =~ "/"
    refute meta.filename =~ "\r"
    assert {:ok, ""} = AttachmentMIME.extract(message(file("empty", "")), "1")

    assert {:error, _} =
             AttachmentMIME.manifest(
               message(
                 "Content-Type: multipart/mixed; boundary=x\r\n\r\n--x\r\nContent-Type: text/plain\r\n\r\nunclosed"
               )
             )
  end

  test "caps attachment count and recursive structure before canonical MIME parsing" do
    assert {:error, :attachment_limit} =
             AttachmentMIME.manifest(message(mixed(List.duplicate(file("x", "x"), 21))))

    nested =
      Enum.reduce(1..15, file("x", "x"), fn i, body ->
        "Content-Type: multipart/mixed; boundary=b#{i}\r\n\r\n--b#{i}\r\n#{body}\r\n--b#{i}--"
      end)

    assert {:error, :mime_structure_limit} = AttachmentMIME.manifest(message(nested))
  end

  test "15 MB means decoded decimal bytes, including the sum of files" do
    bytes = :binary.copy(<<42>>, 15_000_000)

    assert {:ok, [%{size: 15_000_000}]} =
             AttachmentMIME.manifest(message(file("limit.bin", bytes)))

    assert {:error, :attachment_limit} =
             AttachmentMIME.manifest(
               message(mixed([file("limit.bin", bytes), file("extra", "x")]))
             )
  end

  test "snapshot identity and boundaries are stable; bytes change the canonical fingerprint" do
    draft = %Draft{
      id: Ecto.UUID.generate(),
      lock_version: 4,
      to: "guest@example.org",
      subject: "Files",
      body: "Hello"
    }

    files = [
      %{filename: "žádost.bin", bytes: <<0, 255>>, sha256: AttachmentMIME.hash(<<0, 255>>)}
    ]

    now = ~U[2026-12-04 12:00:00.000000Z]
    assert {:ok, one} = ReplyContent.build(draft, %{}, nil, "house@example.org", files, now)
    assert {:ok, two} = ReplyContent.build(draft, %{}, nil, "house@example.org", files, now)
    assert one.raw == two.raw
    assert one.message_id_header == two.message_id_header
    assert {:ok, <<0, 255>>} = AttachmentMIME.extract(one.raw, "2")
    assert {:ok, attrs} = MIME.decode(one.raw, "outgoing", now)
    refute inspect(ReplyContent.metadata(attrs)) =~ Base.encode64(<<0, 255>>)
    changed = String.replace(one.raw, Base.encode64(<<0, 255>>), Base.encode64(<<0, 254>>))
    assert {:ok, changed_attrs} = MIME.decode(changed, "outgoing", now)
    refute changed_attrs.content_fingerprint == attrs.content_fingerprint
  end
end
