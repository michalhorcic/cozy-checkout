defmodule CozyCheckoutWeb.RecipePrintController do
  use CozyCheckoutWeb, :controller
  alias CozyCheckout.Recipes.Print

  def show(conn, %{"id" => id} = params) do
    conn =
      conn
      |> put_resp_header("cache-control", "private, no-store")
      |> put_resp_header("x-content-type-options", "nosniff")

    with {:ok, selection} <- Print.selection(id, params),
         {:ok, bytes} <- selection |> CozyCheckoutWeb.RecipePrintHTML.document() |> Print.pdf() do
      conn
      |> put_resp_content_type("application/pdf")
      |> put_resp_header("content-disposition", "inline; filename=\"recept.pdf\"")
      |> send_resp(200, bytes)
    else
      {:error, :invalid_portions} ->
        send_resp(conn, 400, "Neplatný počet porcí. Vraťte se na recept a upravte počty.")

      {:error, :pdf_unavailable} ->
        send_resp(conn, 503, "PDF se nepodařilo připravit. Zkuste tisk znovu za chvíli.")
    end
  end
end
