defmodule CozyCheckout.CorrespondenceMessageContentTest do
  use ExUnit.Case, async: true
  alias CozyCheckout.Correspondence.{MessageContent, QuotedText, RichText}

  test "plain sections retain every original byte, line ending and long quoted tail" do
    text =
      "Příjezd potvrzuji.\r\n\r\n------- Původní zpráva -------\r\n" <>
        "Od: Earlier <earlier@example.org>\r\nDatum: 10.12. 2026\r\n" <>
        String.duplicate("Starší zpráva.\r\n", 2000)

    assert [current, quote] = MessageContent.sections(text, nil)
    refute current.quoted?
    assert quote.quoted?
    assert current.text == "Příjezd potvrzuji.\r\n\r\n"
    assert quote.text =~ "Od: Earlier"
    assert String.ends_with?(quote.text, "Starší zpráva.\r\n")
    assert current.text <> quote.text == text
    assert is_nil(current.html)
    assert is_nil(quote.html)
  end

  test "inline and bottom replies stay between their original quote sections" do
    text =
      "On Dec 16, 2026 Earlier <earlier@example.org> wrote:\n" <>
        "> First question\n\nFirst answer\n> Second question\n\nSecond answer\n"

    assert [first_quote, first_answer, second_quote, second_answer] = QuotedText.sections(text)
    assert first_quote.quoted?
    refute first_answer.quoted?
    assert second_quote.quoted?
    refute second_answer.quoted?
    assert first_answer.text == "First answer\n"
    assert second_answer.text == "Second answer\n"
    assert Enum.map_join(QuotedText.sections(text), & &1.text) == text
  end

  test "quote-only and ordinary messages do not invent or lose content" do
    for text <- ["> Old message\r> Older message", "-----Original Message-----\nOld body"] do
      assert [%{quoted?: true, text: ^text}] = QuotedText.sections(text)
    end

    text = "Datum: 16.12. 2026\nOd: pondělí\nNový text a podpis."
    assert [%{quoted?: false, text: ^text}] = QuotedText.sections(text)
    assert QuotedText.sections(nil) == []
    assert QuotedText.sections("") == []
  end

  test "HTML sections retain formatting, lists, link destinations and escaped entities" do
    html =
      "<p><strong>Příjezd &amp; pobyt</strong></p>" <>
        "<p>-----Original Message-----</p>" <>
        "<p>From: <a href='mailto:earlier@example.org'>Earlier</a></p>" <>
        "<ul><li><em>Old message</em></li></ul><script>removed()</script>"

    assert [current, quote] = MessageContent.sections("Unused fallback", html)
    refute current.quoted?
    assert quote.quoted?
    assert current.html == "<p><strong>Příjezd &amp; pobyt</strong></p>"
    assert quote.html =~ ~s(href="mailto:earlier@example.org")
    assert quote.html =~ "<ul><li><em>Old message</em></li></ul>"

    for part <- [current, quote] do
      refute part.html =~ "removed()"
      refute part.html =~ "<script>"
      assert {:ok, _} = RichText.normalize(part.html, :message)
    end
  end

  test "a quote boundary inside an inline tag yields balanced formatted fragments" do
    html = "<p><strong>Příjezd.-----Original Message-----Starší zpráva.</strong></p>"
    assert [current, quote] = MessageContent.sections("", html)
    assert current.html == "<p><strong>Příjezd.</strong></p>"
    assert quote.html == "<p><strong>-----Original Message-----Starší zpráva.</strong></p>"
    assert quote.quoted?
  end

  test "formatted answers between quotes keep their inline markup" do
    html = "<p><em>&gt; Question<br>Answer<br>&gt; Other question<br>Second answer</em></p>"
    assert [quote, answer, other_quote, second_answer] = MessageContent.sections("", html)
    assert quote.quoted? and other_quote.quoted?
    refute answer.quoted?
    refute second_answer.quoted?
    assert answer.html =~ "<em>Answer<br"
    assert second_answer.html =~ "<em>Second answer</em>"
  end

  test "ordinary HTML keeps its sanitized formatting and empty paragraphs" do
    html = "<p><strong>First</strong></p><p></p><p>Second<br>Third</p>"
    assert [%{quoted?: false, html: clean}] = MessageContent.sections("Fallback", html)
    assert {:ok, value} = RichText.normalize(html, :message)
    assert clean == value.html

    assert [%{quoted?: false, text: "Fallback", html: nil}] =
             MessageContent.sections("Fallback", "<script>removed()</script>")
  end

  test "highly fragmented HTML keeps every quote and answer without unbounded tree slicing" do
    html = Enum.map_join(1..40, &"<p>&gt; Quote #{&1}</p><p>Answer #{&1}</p>")
    parts = MessageContent.sections("", html)
    assert length(parts) > 64
    assert Enum.all?(parts, &is_nil(&1.html))
    assert Enum.any?(parts, &(&1.quoted? and String.contains?(&1.text, "Quote 40")))
    assert Enum.any?(parts, &(!&1.quoted? and String.contains?(&1.text, "Answer 40")))
  end
end
