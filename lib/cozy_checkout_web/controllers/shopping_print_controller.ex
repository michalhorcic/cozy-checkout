defmodule CozyCheckoutWeb.ShoppingPrintController do
  use CozyCheckoutWeb, :controller
  alias CozyCheckout.Kitchen.ShoppingPrint

  def saved(conn, %{"id" => id} = params) do
    case CozyCheckout.Kitchen.ShoppingLists.get(id) do
      {:ok, list} ->
        selection =
          CozyCheckout.Kitchen.ShoppingLists.print_selection(list, params["all"] == "true")

        respond(conn, {:ok, selection})

      _ ->
        conn
        |> put_resp_header("cache-control", "private, no-store")
        |> send_resp(404, "Seznam není dostupný.")
    end
  end

  def show(conn, params), do: respond(conn, ShoppingPrint.selection(params))

  defp respond(conn, selection) do
    conn = put_resp_header(conn, "cache-control", "private, no-store")

    with {:ok, selection} <- selection,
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
