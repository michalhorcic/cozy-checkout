defmodule CozyCheckoutWeb.MailRichTextContentTest do
  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest
  alias CozyCheckoutWeb.MailRichText

  test "plain messages retain line breaks and escape HTML in the reader and reply source" do
    text = "S pozdravem\nBc. Host\n\n<script>literal</script>"
    html = render_component(&MailRichText.content/1, text: text)
    assert html =~ "whitespace-pre-wrap"
    assert html =~ "S pozdravem\nBc. Host\n\n&lt;script&gt;literal&lt;/script&gt;"
    refute html =~ "<script>"
  end

  test "empty, invalid or fully stripped HTML cannot hide the available plain text" do
    for html <- [
          nil,
          "",
          "  ",
          "<p><br></p>",
          "<script>removed()</script>",
          String.duplicate("x", 432_001)
        ] do
      rendered = render_component(&MailRichText.content/1, text: "Original text", html: html)
      assert rendered =~ "Original text"
      assert rendered =~ "whitespace-pre-wrap"
    end
  end

  test "supported HTML formatting and empty paragraphs survive without active content" do
    rendered =
      render_component(&MailRichText.content/1,
        text: "Fallback",
        html: "<p>First</p><p></p><p>Second<br>Third</p><script>removed()</script>"
      )

    assert rendered =~ "<p>First</p><p></p><p>Second<br />Third</p>"
    refute rendered =~ "Fallback"
    refute rendered =~ "removed()"
  end

  test "reader quotes are closed by default behind an accessible ellipsis disclosure" do
    text = "Current message\n\n-----Original Message-----\nFrom: earlier@example.org\nOld body"
    html = render_component(&MailRichText.message/1, id: "reader", text: text)
    doc = LazyHTML.from_fragment(html)
    current = doc |> LazyHTML.query(".mail-current-text") |> LazyHTML.text()
    assert current =~ "Current message"
    refute current =~ "earlier@example.org"
    assert doc |> LazyHTML.query("details.mail-quoted-history") |> LazyHTML.text() =~ "Old body"
    assert Enum.count(LazyHTML.query(doc, "details:not([open])")) == 1
    assert Enum.count(LazyHTML.query(doc, "summary[aria-label='Citované zprávy']")) == 1
    assert html =~ ~s(phx-hook="ReservationDisclosure")
    assert html =~ "hero-ellipsis-horizontal"
  end

  test "quote-only messages expose the disclosure and plain messages have none" do
    quoted = render_component(&MailRichText.message/1, id: "quoted", text: "> Old body")
    doc = LazyHTML.from_fragment(quoted)
    assert Enum.count(LazyHTML.query(doc, ".mail-current-text")) == 0
    assert Enum.count(LazyHTML.query(doc, "details:not([open])")) == 1

    plain = render_component(&MailRichText.message/1, id: "plain", text: "Just current text")
    refute plain =~ "<details"
    assert plain =~ "Just current text"
  end

  test "each inline quote has a stable unique disclosure and escaped content" do
    text = "> <script>literal</script>\nAnswer\n> Second quote\nSecond answer"
    html = render_component(&MailRichText.message/1, id: "inline", text: text)
    doc = LazyHTML.from_fragment(html)
    assert Enum.count(LazyHTML.query(doc, "#inline-quote-0")) == 1
    assert Enum.count(LazyHTML.query(doc, "#inline-quote-2")) == 1
    assert doc |> LazyHTML.query(".mail-current-text") |> LazyHTML.text() =~ "Second answer"
    assert html =~ "&lt;script&gt;literal&lt;/script&gt;"
    refute html =~ "<script>"
  end
end
