defmodule CozyCheckout.Billing.Email do
  @moduledoc "Default billing email content and safe HTML rendering of its editable text."

  alias CozyCheckout.Billing
  alias CozyCheckout.Billing.Presentation

  @signature "Michal a Lucka\nJindřichův dům | Rodinná horský penzion\nPec pod Sněžkou\nTel.: +420 739 655 826\nWeb: www.jindrichuvdum.cz"

  def defaults(document) do
    %{
      "request_id" => Ecto.UUID.generate(),
      "recipient" => document.snapshot["customer"]["email"] || "",
      "subject" =>
        "#{Billing.kind_label(document.kind)} – #{Presentation.date(document.snapshot["check_in"])} – #{Presentation.date(document.snapshot["check_out"])}",
      "body" => "Dobrý den,\n\nv příloze zasíláme doklad k Vašemu pobytu.\n\n#{@signature}",
      "consent" => "false"
    }
  end

  def html_body(body) do
    body
    |> String.split(~r/\r\n|\n|\r/)
    |> Enum.map_join("<br>\n", &html_line/1)
  end

  defp html_line(line) when line in ["Michal a Lucka", "Jindřichův dům | Rodinná horský penzion"],
    do: "<strong>#{escape(line)}</strong>"

  defp html_line("Web: www.jindrichuvdum.cz"),
    do: ~s(Web: <a href="https://www.jindrichuvdum.cz">www.jindrichuvdum.cz</a>)

  defp html_line(line), do: escape(line)

  defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
