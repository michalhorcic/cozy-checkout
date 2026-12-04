defmodule CozyCheckoutWeb.MailAttachments do
  use CozyCheckoutWeb, :html

  attr :items, :list, required: true
  attr :scope, :any, required: true
  attr :expected, :boolean, default: false

  def files(assigns) do
    ~H"""
    <div :if={@items != [] || @expected} class="my-2 space-y-1 text-sm" aria-label="Přílohy">
      <p :if={@items == [] && @expected} class="text-warning-dark">
        Příloha již není na mailserveru dostupná nebo se ji nepodařilo načíst. Zkuste zprávu znovu otevřít.
      </p>
      <p :for={item <- @items} class="flex flex-wrap items-center gap-2">
        <.icon name="hero-paper-clip" class="size-4" />
        <span class="break-all">{item.filename}</span>
        <span class="text-xs">{format_size(item.size)}</span>
        <.link href={download_path(item.id, @scope)} class="link" target="_blank">Stáhnout</.link>
      </p>
    </div>
    """
  end

  defp format_size(bytes) when bytes < 1000, do: "#{bytes} B"
  defp format_size(bytes) when bytes < 1_000_000, do: "#{Float.round(bytes / 1000, 1)} kB"
  defp format_size(bytes), do: "#{Float.round(bytes / 1_000_000, 1)} MB"

  def download_path(id, :all), do: ~p"/admin/correspondence/attachments/#{id}"

  def download_path(id, scope),
    do: ~p"/admin/correspondence/attachments/#{id}?#{[booking_id: scope || "unassigned"]}"
end
