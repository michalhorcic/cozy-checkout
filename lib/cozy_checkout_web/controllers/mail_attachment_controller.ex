defmodule CozyCheckoutWeb.MailAttachmentController do
  use CozyCheckoutWeb, :controller
  alias CozyCheckout.Correspondence.{Attachments, AttachmentMIME}

  def show(conn, %{"id" => id} = params) do
    scope =
      case params["booking_id"] do
        nil -> :all
        "unassigned" -> nil
        value -> value
      end

    case Attachments.download(id, scope) do
      {:ok, attachment, bytes} ->
        name = AttachmentMIME.filename(attachment.filename)

        conn
        |> put_resp_header("cache-control", "no-store")
        |> put_resp_header("x-content-type-options", "nosniff")
        |> put_resp_header("content-security-policy", "default-src 'none'; sandbox")
        |> send_download({:binary, bytes},
          filename: name,
          content_type: "application/octet-stream"
        )

      _ ->
        conn
        |> put_resp_header("cache-control", "no-store")
        |> send_resp(404, "Příloha již není na mailserveru dostupná.")
    end
  end
end
