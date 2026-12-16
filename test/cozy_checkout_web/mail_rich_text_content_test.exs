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
end
