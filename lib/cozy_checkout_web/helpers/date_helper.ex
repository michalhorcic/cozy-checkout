defmodule CozyCheckoutWeb.DateHelper do
  @moduledoc "Shared Czech display formats; machine-readable values stay in ISO format."

  def czech_date(nil), do: "—"
  def czech_date(""), do: "—"
  def czech_date(value) when is_binary(value), do: value |> Date.from_iso8601!() |> czech_date()
  def czech_date(value), do: Calendar.strftime(value, "%d.%m. %Y")

  def czech_datetime(nil), do: "—"
  def czech_datetime(""), do: "—"

  def czech_datetime(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, datetime, _offset} -> czech_datetime(datetime)
      {:error, _} -> value |> NaiveDateTime.from_iso8601!() |> czech_datetime()
    end
  end

  def czech_datetime(value), do: Calendar.strftime(value, "%d.%m. %Y %H:%M:%S")
end
