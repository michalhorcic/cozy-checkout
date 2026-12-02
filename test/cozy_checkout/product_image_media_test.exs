defmodule CozyCheckout.ProductImageMediaTest do
  use ExUnit.Case, async: true
  alias CozyCheckout.ProductImages.Media

  test "validates real raster data and rejects active documents, truncated input and byte overflow" do
    assert {:ok, image} = Media.prepare(File.read!("test/fixtures/product_images/sample.png"))
    assert image.mime == "image/jpeg"
    assert <<255, 216, _::binary>> = image.original
    assert image.width == 64

    for bytes <- [
          "<svg onload='alert(1)'/>",
          "<html>bad</html>",
          <<137, 80, 78, 71, 13, 10, 26, 10>>,
          <<255, 216, 255>>
        ] do
      assert {:error, _} = Media.prepare(bytes)
    end

    assert {:error, _} = Media.prepare(:binary.copy("a", Media.max_bytes() + 1))
  end

  test "pixel limits reject a large raster before canonical media is stored" do
    # Header with an excessive IHDR; no need to allocate a giant decoded fixture.
    png = File.read!("test/fixtures/product_images/sample.png")
    <<prefix::binary-size(16), _w::32, _h::32, rest::binary>> = png
    assert {:error, _} = Media.prepare(<<prefix::binary, 100_000::32, 100_000::32, rest::binary>>)
  end
end
