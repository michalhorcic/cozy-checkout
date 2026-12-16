defmodule CozyCheckout.CorrespondenceReadingTextTest do
  use ExUnit.Case, async: true
  alias CozyCheckout.Correspondence.ReadingText

  test "separates paragraphs, signature lines and quoted messages without gluing words" do
    html = """
    <html><head><style>private style</style></head><body>
    <div>Díky za info, platba poslaná.</div><div>Hezký zbytek týdne</div>
    <div>S pozdravem<br>Bc. Host</div>
    <p>------- Původní zpráva -------</p>
    <div>Od: Reception &lt;house@example.org&gt;</div>
    <blockquote><p>Dobrý den,</p><p>Pokoje připravíme.<br>Parkování je stejné.</p></blockquote>
    </body></html>
    """

    assert {:ok, text} = ReadingText.from_html(html)
    assert text =~ "Díky za info, platba poslaná.\nHezký zbytek týdne\nS pozdravem\nBc. Host"
    assert text =~ "Od: Reception <house@example.org>"
    assert text =~ "> Dobrý den,\n>\n> Pokoje připravíme.\n> Parkování je stejné."
    refute text =~ "private style"
  end

  test "preserves lists, table cell separators, preformatted text, image labels and link targets" do
    html =
      "<ul><li><p>První</p></li><li>Druhý</li></ul>" <>
        "<ol start='3'><li>Třetí</li><li>Čtvrtý</li></ol>" <>
        "<table><tr><th>Pokoj</th><th>Osob</th></tr><tr><td>A</td><td>4</td></tr></table>" <>
        "<pre>A\n  B</pre><p><a href='https://example.org/?a=1&amp;b=2'>Informace</a>" <>
        "<img alt='Plánek' src='https://tracker.invalid'></p>"

    assert {:ok, text} = ReadingText.from_html(html)
    assert text =~ "• První\n• Druhý"
    assert text =~ "3. Třetí\n4. Čtvrtý"
    assert text =~ "Pokoj\tOsob\nA\t4"
    assert text =~ "A\n  B"
    assert text =~ "Informace (https://example.org/?a=1&b=2) [Plánek]"
    refute text =~ "tracker.invalid"
  end

  test "source indentation is not a displayed line break and entities are decoded only once" do
    assert {:ok, "Hello world & <br>"} =
             ReadingText.from_html("<p>Hello\n  <strong>world</strong> &amp; &lt;br&gt;</p>")
  end

  test "active content and comments disappear while unsafe links stay inert text" do
    assert {:ok, "TextBad"} =
             ReadingText.from_html(
               "<p>Text<script>private()</script><style>private</style><!-- private -->" <>
                 "<a href='javascript:private()' onclick='private()'>Bad</a><iframe>private</iframe></p>"
             )

    assert :unavailable = ReadingText.from_html("<script>private()</script>")
    assert :unavailable = ReadingText.from_html(nil)
    assert :unavailable = ReadingText.from_html(String.duplicate("x", 2_000_001))
    assert :unavailable = ReadingText.from_html(String.duplicate("x", 500_001))

    assert :unavailable =
             ReadingText.from_html(
               String.duplicate("<div>", 70) <> "x" <> String.duplicate("</div>", 70)
             )
  end
end
