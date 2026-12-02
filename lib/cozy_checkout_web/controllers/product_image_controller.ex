defmodule CozyCheckoutWeb.ProductImageController do
  use CozyCheckoutWeb, :controller
  alias CozyCheckout.ProductImages

  def show(conn, params), do: serve(conn, params, false)
  def admin(conn, params), do: serve(conn, params, true)

  defp serve(conn, %{"id" => id, "version" => version, "kind" => kind}, admin?) do
    with {:ok, _} <- Ecto.UUID.cast(id),
         {:ok, _} <- Ecto.UUID.cast(version),
         %{bytes: bytes, mime: mime} <-
           if(admin?,
             do: ProductImages.admin_media(id, version, kind),
             else: ProductImages.public_media(id, version, kind)
           ) do
      etag = ~s("#{version}-#{kind}")

      conn =
        conn
        |> put_resp_content_type(mime)
        |> put_resp_header("etag", etag)
        |> put_resp_header(
          "cache-control",
          if(admin?, do: "private, no-store", else: "public, max-age=0, must-revalidate")
        )
        |> put_resp_header("x-content-type-options", "nosniff")

      if etag in get_req_header(conn, "if-none-match"),
        do: send_resp(conn, 304, ""),
        else: send_resp(conn, 200, bytes)
    else
      _ -> send_resp(conn, 404, "")
    end
  end
end
