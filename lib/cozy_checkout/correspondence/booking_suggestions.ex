defmodule CozyCheckout.Correspondence.BookingSuggestions do
  @moduledoc "Bounded source snapshots and explicit, stale-safe adoption; no database writes."
  alias CozyCheckout.Correspondence.{BookingAI, BookingCreations}

  def prepare(origin, ids, form_snapshot) when is_list(ids) and length(ids) in 1..8 do
    with true <- BookingAI.enabled?(),
         {:ok, sources} <- BookingCreations.selected_sources(origin, ids) do
      {:ok,
       %{origin: origin, ids: Enum.sort(Enum.uniq(ids)), sources: sources, form: form_snapshot}}
    else
      _ -> {:error, :unavailable}
    end
  end

  def prepare(_, _, _), do: {:error, :unavailable}

  def generate(snapshot) do
    messages =
      Enum.map(snapshot.sources, fn source ->
        source
        |> Map.drop([:updated_at])
        |> Map.update!(:sender, &contact/1)
        |> Map.update!(
          :recipients,
          &(Enum.take(&1, 10) |> Enum.map(fn person -> contact(person) end))
        )
      end)

    with {:ok, result} <- BookingAI.generate(messages) do
      {:ok, Map.put(result, :snapshot, snapshot)}
    end
  end

  def adopt(suggestion, origin, ids, form_snapshot, selected_fields, edits) do
    snapshot = suggestion.snapshot

    with true <- origin == snapshot.origin and form_snapshot == snapshot.form,
         true <- is_list(ids) and Enum.sort(Enum.uniq(ids)) == snapshot.ids,
         {:ok, sources} <- BookingCreations.selected_sources(origin, ids),
         true <- sources == snapshot.sources,
         true <- is_list(selected_fields) and selected_fields != [] and is_map(edits),
         offered <- Map.new(suggestion.fields, &{&1["field"], &1}),
         true <-
           Enum.all?(selected_fields, fn field ->
             match?(%{"uncertain" => false}, offered[field]) and
               BookingAI.valid_value?(field, edits[field])
           end) do
      {:ok, Map.take(edits, selected_fields)}
    else
      _ -> {:error, :stale_or_invalid}
    end
  end

  def current_sources?(%{snapshot: snapshot}) do
    BookingCreations.selected_sources(snapshot.origin, snapshot.ids) == {:ok, snapshot.sources}
  end

  defp contact(person) do
    Map.new(["name", "address"], fn key ->
      {key, person[key] |> to_string() |> String.slice(0, 254)}
    end)
  end
end
