defmodule CozyCheckout.CorrespondenceRichTextTest do
  use ExUnit.Case, async: true
  alias CozyCheckout.Correspondence.{Draft, RichText, ReplyContent, MIME}

  test "only the restricted markup survives, with stable normalization" do
    html =
      "<p class='x' style='color:red' onclick='alert(1)'><b>Tučně</b> <i>Kurzíva</i><img src=x onerror=alert(1)><script>alert(1)</script><svg><a href='https://evil.invalid'>SVG</a></svg></p><ul><li>Bod</li></ul>"

    assert {:ok, value} = RichText.normalize(html)
    assert value.html == "<p><strong>Tučně</strong> <em>Kurzíva</em></p><ul><li>Bod</li></ul>"
    assert value.text == "Tučně Kurzíva\n\n• Bod"
    assert {:ok, ^value} = RichText.normalize(value.html)
  end

  test "URLs are checked after entity decoding and never repaired into active links" do
    for href <- [
          "javascript:alert(1)",
          "jav&#x61;script:alert(1)",
          "java&#10;script:x",
          "https://exa&#9;mple.org",
          "data:text/html,x",
          "//example.org",
          "/relative",
          "https://example.org/\u200B"
        ] do
      assert {:ok, value} = RichText.normalize("<p><a href='#{href}' onclick='x'>Odkaz</a></p>")
      refute value.html =~ "href"
      refute value.html =~ "onclick"
    end

    for href <- [
          "https://example.org/?a=1&amp;b=2",
          "http://example.org",
          "mailto:house@example.org"
        ] do
      assert {:ok, value} = RichText.normalize("<a href='#{href}'>Informace</a>")
      assert value.html =~ "href="
      assert value.text =~ "Informace ("
    end
  end

  test "plain legacy text is escaped and line breaks and link destinations survive" do
    text = "<strong>doslova</strong>\n\nDalší řádek & text"
    assert {:ok, value} = text |> RichText.from_text() |> RichText.normalize()
    assert value.text == text
    assert value.html =~ "&lt;strong&gt;"

    assert {:ok, links} =
             RichText.normalize(
               "<p>První<br>Druhý</p><p><a href='https://example.org'>Informace</a></p>"
             )

    assert links.text == "První\nDruhý\n\nInformace (https://example.org)"
  end

  test "limits apply before parsing and bound depth, node count and derived text" do
    assert {:error, _} = RichText.normalize(String.duplicate("x", 400_001))
    assert {:error, _} = RichText.normalize(String.duplicate("x", 32_001), :signature)

    assert {:error, _} =
             RichText.normalize(
               String.duplicate("<strong>", 70) <> "x" <> String.duplicate("</strong>", 70)
             )

    assert {:error, _} = RichText.normalize(String.duplicate("<br>", 20_001))
    assert {:error, _} = RichText.normalize(String.duplicate("x", 100_001))

    assert {:error, _} =
             RichText.normalize("<p>" <> String.duplicate("x", 4001) <> "</p>", :signature)

    assert {:error, _} = RichText.normalize("Hello\0world")
    assert {:ok, %{text: ""}} = RichText.normalize("<p><br></p>")
  end

  test "HTML is authoritative and every plain-text writer replaces previous HTML" do
    draft = %Draft{body: "Old", body_html: "<p><strong>Old</strong></p>"}
    cs = Draft.changeset(draft, %{body_html: "<p><em>New</em></p>", body: "Forged"})
    assert Ecto.Changeset.get_field(cs, :body) == "New"
    cs = Draft.changeset(draft, %{body: "<script>AI or template</script>"})
    assert Ecto.Changeset.get_field(cs, :body_html) =~ "&lt;script&gt;"
    refute Ecto.Changeset.get_field(cs, :body_html) =~ "<strong>Old"
  end

  test "multipart contains plain text first, HTML second, one signature, and matching fingerprint" do
    draft = %Draft{to: "guest@example.org", subject: "Reply"}

    attrs = %{
      body_html: "<p><strong>Hello</strong></p><ul><li>Info</li></ul>",
      signature_html: "<p><em>House</em></p>"
    }

    assert {:ok, content} = ReplyContent.build(draft, attrs, nil, "house@example.org")

    assert {"multipart", "alternative", _, _, [plain, html]} =
             :mimemail.decode(content.raw, encoding: :none)

    assert {"text", "plain", _, _, text} = plain
    assert text == "Hello\n\n• Info\n\nHouse"
    assert {"text", "html", _, _, html} = html
    assert html =~ "<strong>Hello</strong>"
    assert length(String.split(html, "<em>House</em>")) == 2
    assert {:ok, decoded} = MIME.decode(content.raw, "outgoing", DateTime.utc_now())
    assert decoded.content_fingerprint == content.content_fingerprint
    assert decoded.text_body == content.body
  end

  test "empty body and split placeholders cannot be sent even with a signature" do
    draft = %Draft{to: "guest@example.org", subject: "Reply"}

    assert {:error, :empty_reply} =
             ReplyContent.build(
               draft,
               %{body_html: "<p><br></p>", signature_html: "<p>House</p>"},
               nil,
               "house@example.org"
             )

    for attrs <- [
          %{body_html: "<p>{{ar<strong>rival</strong>}}</p>"},
          %{body_html: "<p>Hello</p>", signature_html: "<p>{{na<em>me</em>}}</p>"}
        ] do
      assert {:error, :missing_values} =
               ReplyContent.build(draft, attrs, nil, "house@example.org")
    end
  end
end
