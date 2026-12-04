defmodule CozyCheckoutWeb.ProductCardController do
  use CozyCheckoutWeb, :controller
  alias CozyCheckout.ProductImages
  alias CozyCheckout.ProductImages.Cards

  def show(conn, params) do
    ids =
      if params["id"],
        do: [params["id"]],
        else: String.split(params["ids"] || "", ",", trim: true)

    format = params["format"] || "pdf"

    per_page =
      case params["per_page"] do
        "2" -> 2
        "6" -> 6
        _ -> 4
      end

    with true <- Enum.all?(ids, &match?({:ok, _}, Ecto.UUID.cast(&1))),
         {:ok, snapshots} <- ProductImages.export_snapshots(ids),
         {:ok, bytes, mime} <- render_card(snapshots, format, per_page) do
      if format in ["svg", "pdf"], do: ProductImages.record_export(snapshots)

      conn
      |> put_resp_content_type(mime)
      |> put_resp_header("cache-control", "private, no-store")
      |> put_resp_header("x-content-type-options", "nosniff")
      |> put_resp_header(
        "content-security-policy",
        "default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src data:"
      )
      |> put_resp_header(
        "content-disposition",
        if(format == "preview",
          do: "inline",
          else: ~s(attachment; filename="produktove-karticky.#{format}")
        )
      )
      |> send_resp(200, bytes)
    else
      {:error, message} -> conn |> put_resp_content_type("text/plain") |> send_resp(422, message)
      _ -> send_resp(conn, 422, "Neplatný výběr produktů.")
    end
  end

  defp render_card([snapshot], "svg", _), do: {:ok, Cards.svg(snapshot), "image/svg+xml"}

  defp render_card(snapshots, "preview", per_page) do
    warning =
      if Enum.any?(snapshots, &is_nil(&1.bytes)),
        do: "Některé produkty nemají obrázek; používá se zástupný motiv. ",
        else: ""

    html =
      Cards.html(snapshots, per_page)
      |> String.replace(
        "<body>",
        "<body><p class=\"notice\" style=\"margin:12px\">#{warning}Tiskněte v měřítku 100 % / skutečná velikost. Export nepotvrzuje fyzický tisk.</p>"
      )

    {:ok, html, "text/html"}
  end

  defp render_card(snapshots, "pdf", per_page) do
    case Cards.pdf(snapshots, per_page) do
      {:ok, bytes} -> {:ok, bytes, "application/pdf"}
      error -> error
    end
  end

  defp render_card(_, _, _), do: {:error, "Nepodporovaný formát nebo více produktů pro SVG."}
end
