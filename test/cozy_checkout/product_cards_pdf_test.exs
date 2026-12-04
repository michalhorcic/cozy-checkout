defmodule CozyCheckout.ProductCardsPdfTest do
  use ExUnit.Case, async: false
  alias CozyCheckout.ProductImages.Cards

  @tag timeout: 60_000
  test "real Chromium produces multi-page A4 PDF independently of billing browser" do
    state = :sys.get_state(CozyCheckout.ProductImages.PdfBrowser)
    billing = :sys.get_state(CozyCheckout.Billing.PdfBrowser)
    assert state.profile != billing.profile
    assert state.chrome_module == CozyCheckout.ProductImages.Chrome
    assert state.config[:offline]
    assert state.config[:disable_scripts]

    {:ok, image} =
      CozyCheckout.ProductImages.Media.prepare(
        File.read!("test/fixtures/product_images/sample.png")
      )

    snapshots =
      for n <- 1..5, do: %{name: "Česká limonáda #{n}", bytes: image.original, mime: image.mime}

    assert {:ok, pdf} = Cards.pdf(snapshots)
    assert pdf =~ "%PDF-"
    assert length(Regex.scan(~r{/Type /Page\b}, pdf)) == 2
    assert pdf =~ "/Subtype /Image"
    [_, width, height] = Regex.run(~r{/MediaBox\s*\[0 0 ([\d.]+) ([\d.]+)\]}, pdf)
    assert_in_delta String.to_float(width), 210 / 25.4 * 72, 1
    assert_in_delta String.to_float(height), 297 / 25.4 * 72, 1
    assert {:ok, two} = Cards.pdf(snapshots, 2)
    assert length(Regex.scan(~r{/Type /Page\b}, two)) == 3
    assert {:ok, six} = Cards.pdf(snapshots ++ snapshots, 6)
    assert length(Regex.scan(~r{/Type /Page\b}, six)) == 2
    [_, width, height] = Regex.run(~r{/MediaBox\s*\[0 0 ([\d.]+) ([\d.]+)\]}, six)
    assert_in_delta String.to_float(width), 297 / 25.4 * 72, 1
    assert_in_delta String.to_float(height), 210 / 25.4 * 72, 1
  end
end
