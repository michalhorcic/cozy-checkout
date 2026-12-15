defmodule CozyCheckout.Correspondence.BookingSuggestions do
  @moduledoc "Bounded mail extraction, stale-safe form filling and automatic guest resolution."
  import Ecto.Query
  alias CozyCheckout.{Guests, Repo}
  alias CozyCheckout.Correspondence.{BookingAI, BookingCreations, Threading}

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

  def fill(suggestion, origin, ids, form_snapshot, selected_guest_id \\ nil) do
    snapshot = suggestion.snapshot

    Repo.transact(fn ->
      Threading.lock!()

      with true <- origin == snapshot.origin and form_snapshot == snapshot.form,
           true <- is_list(ids) and Enum.sort(Enum.uniq(ids)) == snapshot.ids,
           {:ok, sources} <- BookingCreations.selected_sources(origin, ids),
           true <- sources == snapshot.sources,
           values <- certain_values(suggestion),
           {:ok, guest, created, guest_warning} <-
             resolve_guest(suggestion, values, selected_guest_id) do
        {:ok,
         %{
           values: Map.drop(values, ~w(name email phone)),
           guest: guest,
           guest_created: created,
           attention: for(item <- suggestion.fields, item["uncertain"], do: item["field"]),
           warnings: suggestion.warnings ++ List.wrap(guest_warning),
           sources: suggestion.fields
         }}
      else
        false -> {:error, :stale_form}
        {:error, reason} -> {:error, reason}
      end
    end)
  end

  defp certain_values(suggestion) do
    suggestion.fields
    |> Enum.reject(& &1["uncertain"])
    |> Map.new(&{&1["field"], &1["value"]})
  end

  defp resolve_guest(_suggestion, _values, id) when not is_nil(id) do
    case Repo.one(from g in Guests.Guest, where: g.id == ^id and is_nil(g.deleted_at)) do
      nil -> {:ok, nil, false, "Vyberte hosta."}
      guest -> {:ok, guest, false, nil}
    end
  end

  defp resolve_guest(suggestion, values, nil) do
    uncertain_contact =
      Enum.any?(
        suggestion.fields,
        &(&1["uncertain"] and &1["field"] in ~w(name email))
      )

    fallback = fallback_contact(suggestion.snapshot.sources)
    email = String.downcase(String.trim(values["email"] || fallback["address"] || ""))

    if not uncertain_contact and BookingAI.valid_value?("email", email) do
      case BookingCreations.contact_guests(%{"address" => email}) do
        [guest] ->
          {:ok, guest, false, nil}

        [] ->
          fallback_name =
            if String.downcase(String.trim(fallback["address"] || "")) == email,
              do: fallback["name"]

          name = values["name"] || fallback_name
          name = if is_binary(name) and String.trim(name) != "", do: name, else: email

          case Guests.create_guest(%{
                 "name" => name,
                 "email" => email,
                 "phone" => values["phone"]
               }) do
            {:ok, guest} -> {:ok, guest, true, nil}
            {:error, changeset} -> {:error, changeset}
          end

        _ ->
          {:ok, nil, false, "E-mail odpovídá více hostům. Vyberte hosta."}
      end
    else
      {:ok, nil, false, "Kontakt není jednoznačný. Vyberte hosta."}
    end
  end

  defp fallback_contact(sources) do
    people =
      sources
      |> Enum.reverse()
      |> Enum.flat_map(fn source ->
        if source.direction == "incoming", do: [source.sender], else: source.recipients
      end)
      |> Enum.map(&contact/1)
      |> Enum.uniq_by(&String.downcase(String.trim(&1["address"])))

    case people do
      [person] -> person
      _ -> %{}
    end
  end

  defp contact(person) do
    Map.new(["name", "address"], fn key ->
      {key, person[key] |> to_string() |> String.slice(0, 254)}
    end)
  end
end
