defmodule CozyCheckout.ProductImages.Media do
  @moduledoc "Bounded raster decoding and canonical JPEGs; client MIME and filenames are untrusted."
  @max_bytes 8_000_000
  def max_bytes, do: @max_bytes

  def prepare(bytes) when is_binary(bytes) and byte_size(bytes) <= @max_bytes do
    with {:ok, coder} <- coder(bytes),
         executable when is_binary(executable) <-
           System.find_executable("magick") || System.find_executable("convert") do
      process(bytes, coder, executable)
    else
      _ -> {:error, "Použijte platný PNG, JPEG nebo WebP. Je potřeba ImageMagick."}
    end
  end

  def prepare(_), do: {:error, "Obrázek překračuje limit 8 MB."}

  defp coder(<<137, 80, 78, 71, 13, 10, 26, 10, _::binary>>), do: {:ok, "png"}
  defp coder(<<255, 216, 255, _::binary>>), do: {:ok, "jpeg"}
  defp coder(<<"RIFF", _::binary-size(4), "WEBP", _::binary>>), do: {:ok, "webp"}
  defp coder(_), do: :error

  defp process(bytes, coder, executable) do
    dir = Path.join(System.tmp_dir!(), "cozy-product-" <> Ecto.UUID.generate())
    File.mkdir!(dir)
    File.chmod!(dir, 0o700)

    try do
      input = Path.join(dir, "input")
      File.write!(input, bytes, [:binary, :exclusive])
      source = coder <> ":" <> input

      limits =
        ~w(-limit thread 1 -limit memory 64MiB -limit map 128MiB -limit disk 128MiB -limit time 15 -limit width 8192 -limit height 8192)

      with {size, 0} <-
             System.cmd(executable, limits ++ ["-ping", source, "-format", "%w %h %n\n", "info:"],
               stderr_to_stdout: true
             ),
           [w, h, "1"] <- String.split(size),
           {width, ""} <- Integer.parse(w),
           {height, ""} <- Integer.parse(h),
           true <- width > 0 and height > 0 and width * height <= 16_000_000,
           {:ok, original} <- resize(executable, limits, source, dir, "original", "1024x1024>"),
           {:ok, thumbnail} <-
             resize(
               executable,
               limits,
               "jpeg:" <> Path.join(dir, "original.jpg"),
               dir,
               "thumbnail",
               "240x240>"
             ),
           true <- byte_size(original) <= 4_000_000 and byte_size(thumbnail) <= 256_000 do
        {dimensions, 0} =
          System.cmd(
            executable,
            limits ++ ["jpeg:" <> Path.join(dir, "original.jpg"), "-format", "%w %h", "info:"],
            stderr_to_stdout: true
          )

        [actual_width, actual_height] =
          dimensions |> String.split() |> Enum.map(&String.to_integer/1)

        {:ok,
         %{
           original: original,
           thumbnail: thumbnail,
           mime: "image/jpeg",
           width: actual_width,
           height: actual_height,
           byte_size: byte_size(original),
           digest: :crypto.hash(:sha256, original) |> Base.encode16(case: :lower)
         }}
      else
        _ ->
          {:error,
           "Obrázek nelze načíst. Limit je 16 megapixelů / 8192 px; animace nejsou podporované."}
      end
    rescue
      _ -> {:error, "Obrázek se nepodařilo bezpečně zpracovat."}
    after
      File.rm_rf(dir)
    end
  end

  defp resize(executable, limits, source, dir, name, geometry) do
    path = Path.join(dir, name <> ".jpg")

    case System.cmd(
           executable,
           limits ++
             [
               source,
               "-auto-orient",
               "-thumbnail",
               geometry,
               "-background",
               "#F6F1E7",
               "-alpha",
               "remove",
               "-alpha",
               "off",
               "-strip",
               "-quality",
               "88",
               "jpeg:" <> path
             ],
           stderr_to_stdout: true
         ) do
      {_, 0} -> File.read(path)
      _ -> {:error, :decode}
    end
  end
end
