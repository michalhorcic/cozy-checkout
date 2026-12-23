defmodule CozyCheckout.LocalClock do
  @moduledoc "Local wall clock for the Czech POS."
  def today(now \\ DateTime.utc_now()), do: now |> datetime() |> NaiveDateTime.to_date()

  # Europe/Prague follows EU summer time: last Sunday in March/October at 01:00 UTC.
  # Shared with operational projections; no database lookups are needed.
  def datetime(now \\ DateTime.utc_now()) do
    boundary = fn month ->
      last = Date.new!(now.year, month, 1) |> Date.end_of_month()
      sunday = Date.add(last, -rem(Date.day_of_week(last), 7))
      DateTime.new!(sunday, ~T[01:00:00], "Etc/UTC")
    end

    summer =
      DateTime.compare(now, boundary.(3)) != :lt and DateTime.compare(now, boundary.(10)) == :lt

    now |> DateTime.add(if(summer, do: 7200, else: 3600), :second) |> DateTime.to_naive()
  end
end
