defmodule CozyCheckoutWeb.ShoppingPrintController do
  use CozyCheckoutWeb, :controller
  alias CozyCheckout.Kitchen.ShoppingPrint

  def show(conn, params) do
    with {:ok, selection} <- ShoppingPrint.selection(params),
         {:ok, bytes} <- ShoppingPrint.pdf(selection) do
      conn
      |> put_resp_content_type("application/pdf")
      |> put_resp_header("cache-control", "private, no-store")
      |> put_resp_header("x-content-type-options", "nosniff")
      |> put_resp_header("content-disposition", "inline; filename=\"nakup-pro-kuchyn.pdf\"")
      |> send_resp(200, bytes)
    else
      {:error, :pdf_unavailable} ->
        conn
        |> put_resp_content_type("text/plain")
        |> send_resp(503, "PDF se nepodařilo připravit. Zkuste tisk znovu za chvíli.")

      {:error, _} ->
        conn
        |> put_resp_content_type("text/plain")
        |> send_resp(
          400,
          "Neplatné období nebo nedostupná skupina. Vraťte se na nákup a upravte výběr."
        )
    end
  end
end
