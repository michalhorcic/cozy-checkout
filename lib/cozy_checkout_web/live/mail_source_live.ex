defmodule CozyCheckoutWeb.MailSourceLive do
  use CozyCheckoutWeb, :live_view

  @impl true
  def mount(%{"message_id" => id}, _session, socket) do
    source = CozyCheckout.Correspondence.BookingCreations.source(id)

    {:ok,
     assign(socket,
       page_title: "Zdrojová zpráva",
       message: source && source.message,
       attachments:
         if(source, do: CozyCheckout.Correspondence.Attachments.load(id, :all), else: []),
       local_time: source && source.local_time
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="max-w-3xl mx-auto min-w-0">
        <.link navigate={~p"/admin/correspondence?scope=all"} class="btn btn-sm">Pošta</.link>
        <article :if={@message} class="mt-4">
          <h1 class="text-xl font-semibold break-words">{@message.subject}</h1>
          <p class="break-all">{@message.sender["address"]}</p>
          <time>{Calendar.strftime(@local_time, "%d.%m. %Y %H:%M")}</time>
          <div class="mt-4">
            <CozyCheckoutWeb.MailRichText.message
              id={"source-#{@message.id}-content"}
              text={@message.display_text || @message.text_body}
              html={@message.html_body}
            />
          </div>
          <CozyCheckoutWeb.MailAttachments.files
            items={@attachments}
            scope={:all}
            expected={@message.has_attachments}
          />
        </article>
        <p :if={is_nil(@message)}>Zpráva není dostupná.</p>
      </div>
    </Layouts.app>
    """
  end
end
