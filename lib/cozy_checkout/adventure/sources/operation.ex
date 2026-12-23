defmodule CozyCheckout.Adventure.Sources.Operation do
  @moduledoc "Ephemeral, PII-free projection of the shared operational dashboard."
  alias CozyCheckout.{Adventure, Dashboard}

  def today(now \\ DateTime.utc_now()), do: CozyCheckout.LocalClock.today(now)

  def load do
    if Adventure.enabled?() do
      now = DateTime.utc_now()
      {:ok, Dashboard.overview(today(now)) |> project(now)}
    else
      {:error, :disabled}
    end
  rescue
    _error in [Postgrex.Error, DBConnection.ConnectionError] -> {:error, :unavailable}
  end

  def project(overview, now) do
    %{
      today: overview.today,
      through: overview.last_date,
      loaded_at: now,
      arrivals: overview.arrivals,
      departures: overview.departures,
      occupancy: overview.occupancy,
      capacity: overview.capacity,
      portions: Map.take(overview.portions, ["breakfast", "lunch", "dinner"]),
      incomplete: length(overview.portions.incomplete_bookings),
      issues:
        Enum.map(overview.issues, fn issue ->
          %{
            booking_id: issue.booking.id,
            on: issue.booking.check_in_date,
            kind: issue.kind,
            reason: issue.reason
          }
        end)
    }
  end

  @doc "Compares work with the entire retained projection; absence is never proof of resolution."
  def duty_source_status(quest, snapshot, state, now \\ DateTime.utc_now()) do
    cond do
      is_nil(snapshot) or state != :ready ->
        :unavailable

      stale?(snapshot, now) ->
        :stale

      true ->
        key = {quest.source_ref, quest.source_type}
        issue = Enum.find(snapshot.issues, &(CozyCheckout.Adventure.Tasks.duty_key(&1) == key))

        cond do
          is_nil(issue) ->
            :absent

          quest.source_context["reason"] != issue.reason or
              quest.source_context["on"] != (issue.on && Date.to_iso8601(issue.on)) ->
            :changed

          true ->
            :present
        end
    end
  end

  def stale?(snapshot, now \\ DateTime.utc_now()) do
    snapshot.today != today(now) or DateTime.diff(now, snapshot.loaded_at) >= 900
  end
end
