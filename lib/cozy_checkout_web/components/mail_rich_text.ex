defmodule CozyCheckoutWeb.MailRichText do
  use CozyCheckoutWeb, :html
  alias CozyCheckout.Correspondence.RichText

  attr :id, :string, required: true
  attr :field, Phoenix.HTML.FormField, required: true
  attr :text, :string, default: ""
  attr :label, :string, required: true
  attr :revision, :integer, default: 0
  attr :sequence, :string, default: "0"
  attr :recovery, :integer, default: 0
  attr :autofocus, :boolean, default: false

  def editor(assigns) do
    ~H"""
    <div
      id={@id}
      phx-hook="MailRichText"
      data-revision={@revision}
      data-recovery={@recovery}
      data-sequence={@sequence}
      data-editor-autofocus={to_string(@autofocus)}
      class="my-3"
    >
      <label id={@id <> "-label"} class="block text-sm font-semibold mb-1">{@label}</label>
      <textarea id={@id <> "-input"} name={@field.name} class="hidden" aria-hidden="true">{RichText.editor_value(@field.value, @text)}</textarea>
      <input
        type="hidden"
        data-editor-sequence
        name={String.replace(@field.name, "]", "_sequence]")}
        value={@sequence}
      />
      <div id={@id <> "-owned"} phx-update="ignore" class="rounded-lg border border-secondary-200">
        <div
          role="toolbar"
          aria-label={"Formátování: " <> @label}
          class="flex flex-wrap gap-1 border-b border-secondary-200 p-1"
        >
          <button
            :for={
              {action, label} <- [
                {"bold", "Tučně"},
                {"italic", "Kurzíva"},
                {"bulletList", "Odrážky"},
                {"link", "Odkaz"},
                {"clear", "Odstranit formátování"},
                {"undo", "Zpět"},
                {"redo", "Znovu"}
              ]
            }
            type="button"
            class="btn btn-xs btn-ghost"
            data-editor-action={action}
            aria-label={label}
          >{label}</button>
        </div>
        <div data-editor-content class="mail-rich-text p-3"></div>
      </div>
      <p :for={error <- @field.errors} class="text-error text-sm">{translate_error(error)}</p>
    </div>
    """
  end

  attr :text, :string, default: ""
  attr :html, :string, default: nil

  def content(assigns) do
    safe_html =
      case RichText.normalize(assigns.html, :message) do
        {:ok, %{html: html, text: text}} when text != "" -> Phoenix.HTML.raw(html)
        _ -> nil
      end

    assigns = assign(assigns, :safe_html, safe_html)

    ~H"""
    <div :if={!is_nil(@safe_html)} class="mail-rich-text break-words">{@safe_html}</div>
    <div :if={is_nil(@safe_html)} class="whitespace-pre-wrap break-words">{@text}</div>
    """
  end

  attr :id, :string, required: true
  attr :text, :string, default: ""
  attr :html, :string, default: nil

  def message(assigns) do
    assigns =
      assign(
        assigns,
        :parts,
        assigns.text
        |> CozyCheckout.Correspondence.MessageContent.sections(assigns.html)
        |> Enum.with_index()
      )

    ~H"""
    <div id={@id} class="mail-message-text">
      <%= for {part, index} <- @parts do %>
        <div :if={!part.quoted? && String.trim(part.text) != ""} class="mail-current-text">
          <.content text={part.text} html={part.html} />
        </div>
        <details
          :if={part.quoted?}
          id={@id <> "-quote-" <> to_string(index)}
          phx-hook="ReservationDisclosure"
          class="mail-quoted-history"
        >
          <summary
            class="mail-quote-toggle"
            aria-label="Citované zprávy"
            title="Zobrazit nebo skrýt citované zprávy"
          >
            <.icon name="hero-ellipsis-horizontal" class="size-4" />
          </summary>
          <div class="mail-quote-content">
            <.content text={part.text} html={part.html} />
          </div>
        </details>
      <% end %>
    </div>
    """
  end
end
