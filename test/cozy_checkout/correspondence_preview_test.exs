defmodule CozyCheckout.CorrespondencePreviewTest do
  use ExUnit.Case, async: true
  alias CozyCheckout.Correspondence.{Preview, ReadingText}

  test "original and forwarded message separators exclude the old body and its headers" do
    for separator <- [
          "------- Původní zpráva -------",
          "-----Original Message-----",
          "---------- Forwarded message ---------",
          "----- Přeposlaná zpráva -----",
          "Begin forwarded message:",
          "Začátek přeposílané zprávy:"
        ] do
      text =
        "Ano, pobyt potvrzuji.\n\n#{separator}\n" <>
          "Od: Earlier Sender <earlier@example.org>\nDatum: 10.12. 2026 16:10\n" <>
          "Komu: house@example.org\nPředmět: Re: Pobyt\nStará zpráva."

      assert Preview.snippet(text) == "Ano, pobyt potvrzuji."
    end

    # Older plain-text imports can lack a break before the separator and headers.
    assert Preview.snippet("Potvrzeno.------ Původní zpráva ------Od: earlier@example.org") ==
             "Potvrzeno."
  end

  test "reply attributions remove the old sender and date, including wrapped headers" do
    for attribution <- [
          "On Wed, Dec 16, 2026 at 10:00 Earlier Sender <earlier@example.org> wrote:",
          "On Wed, Dec 16, 2026 at 10:00\nEarlier Sender <earlier@example.org> wrote:",
          "Dne 16.12.2026 v 10:00 Earlier Sender <earlier@example.org> napsal:",
          "Dne 16.12.2026 uživatel Earlier Sender <earlier@example.org> napsal(a):",
          "16.12.2026 v 10:00 Earlier Sender napsala:",
          "Dňa 16.12.2026 Earlier Sender napísal:",
          "Am 16.12.2026 schrieb Earlier Sender <earlier@example.org>:"
        ] do
      assert Preview.snippet("Díky!\n\n#{attribution}\n> Stará zpráva.\n> Druhý řádek.") ==
               "Díky!"

      assert Preview.snippet("Díky!\n\n#{attribution}\nStará zpráva bez značek.") == "Díky!"
    end
  end

  test "Outlook header blocks are hidden together, including the first sender and sent date" do
    for headers <- [
          "From: Earlier Sender <earlier@example.org>\nSent: Wednesday, December 16, 2026 10:00\nTo: house@example.org\nSubject: Re: Stay",
          "Od: Earlier Sender\nOdesláno: 16.12. 2026 10:00\nKomu: house@example.org\nPředmět: Re: Pobyt",
          "Datum: 16.12. 2026 10:00\nOd: Earlier Sender\nPředmět: Re: Pobyt"
        ],
        separator <- ["", "________________________\n"] do
      assert Preview.snippet("Potvrzuji.\n\n#{separator}#{headers}\n\nDřívější zpráva.") ==
               "Potvrzuji."
    end
  end

  test "answers below and between marked quotes remain visible" do
    text = """
    On Wed, Dec 16, 2026 Earlier Sender <earlier@example.org> wrote:
    > Jaký je příjezd?
    Přijedeme ve dvě.
    >> Další starší zpráva.
    > Kolik osob?
    Budeme čtyři.
    """

    assert Preview.snippet(text) == "Přijedeme ve dvě. Budeme čtyři."
  end

  test "quote-only messages have an empty preview rather than falling back to history" do
    assert Preview.snippet(
             "On Wed, Dec 16, 2026 Earlier Sender <earlier@example.org> wrote:\n> Old body"
           ) == ""

    assert Preview.snippet("-----Original Message-----\nFrom: earlier@example.org\nOld body") ==
             ""

    assert Preview.snippet("> Old body\n>> Older body") == ""
    assert Preview.snippet(nil) == ""
  end

  test "ordinary text, isolated header labels, signatures and literal HTML remain intact" do
    for text <- [
          "Datum: 16.12. 2026\nPřijedeme ve dvě.",
          "From: somebody@example.org\nTohle je kontakt pro příjezd.",
          "Od: pondělí\nKomu: recepci\nPředmět: domluva",
          "On our website we wrote:\nHere is the current description.",
          "Potřebujeme > 10 míst.\nDíky!\n--\nPodpis",
          "První část\n----------\nDruhá část",
          "<script>doslovný text</script> & text"
        ] do
      assert Preview.snippet(text) == String.replace(text, "\n", " ")
    end
  end

  test "HTML-derived blockquotes and their attribution disappear only from the snippet" do
    html =
      "<p>Potvrzuji příjezd.</p><div>On Dec 16, 2026 Earlier Sender wrote:</div>" <>
        "<blockquote><p>From: earlier@example.org</p><p>Old body</p></blockquote>"

    assert {:ok, full} = ReadingText.from_html(html)
    assert Preview.snippet(full) == "Potvrzuji příjezd."
    assert full =~ "earlier@example.org"
    assert full =~ "Old body"
  end

  test "whitespace and limits apply after removing history with a bounded input prefix" do
    current = " \r\n\tDobrý den\n\n  " <> String.duplicate("ž", 600)
    assert Preview.snippet(current, 180) == "Dobrý den " <> String.duplicate("ž", 170)
    assert Preview.snippet(current) == "Dobrý den " <> String.duplicate("ž", 390)
    assert Preview.snippet(" \u00a0Díky\r\n\r\n> old\r\n") == "Díky"
    assert Preview.snippet(String.duplicate("> quoted\n", 300) <> "Beyond the input bound") == ""
  end
end
