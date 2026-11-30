defmodule CozyCheckoutWeb.KitchenPriceImportController do
  use CozyCheckoutWeb, :controller
  alias CozyCheckout.KitchenCosts.PriceImports

  def show(conn, %{"id" => id}) do
    doc = PriceImports.original!(id)
    if is_nil(doc.original), do: raise(Ecto.NoResultsError, queryable: "kitchen price original")

    conn
    |> put_resp_content_type(doc.content_type)
    |> put_resp_header("cache-control", "private, no-store")
    |> put_resp_header(
      "content-disposition",
      "inline; filename=\"nakup#{extension(doc.content_type)}\""
    )
    |> put_resp_header("x-content-type-options", "nosniff")
    |> send_resp(200, doc.original)
  end

  defp extension("application/pdf"), do: ".pdf"
  defp extension("image/png"), do: ".png"
  defp extension(_), do: ".jpg"
end
