defmodule CozyCheckout.AttachmentIMAPTestAdapter do
  @moduledoc false
  alias CozyCheckout.Correspondence.{AttachmentMIME, MIME}
  defp server, do: Application.fetch_env!(:cozy_checkout, :attachment_test_server)
  defp state, do: Agent.get(server(), & &1)

  def open(_opts, folder) do
    if state().offline,
      do: {:error, :offline},
      else: {:ok, %{folder: folder, uid_validity: state().validity}}
  end

  def open_managed(opts, folder) do
    send(state().owner, {:managed_open, CozyCheckout.Repo.in_transaction?()})
    if state().uidplus, do: open(opts, folder), else: {:error, :managed_folder_uidplus_required}
  end

  def close(_), do: :ok

  def append_sent(client, folder, raw, _date) do
    send(state().owner, {:append, folder, raw})

    stored_raw =
      if Map.get(state(), :append_final_crlf, false) and not String.ends_with?(raw, "\r\n"),
        do: raw <> "\r\n",
        else: raw

    Agent.update(server(), fn state ->
      uid = map_size(state.messages) + 1
      %{state | messages: Map.put(state.messages, {folder, uid}, stored_raw)}
    end)

    if callback = Map.get(state(), :after_append) do
      Agent.update(server(), &Map.delete(&1, :after_append))
      callback.()
    end

    if state().uncertain,
      do: {:unknown, :timeout},
      else: {:ok, %{uid_validity: client.uid_validity, uid: map_size(state().messages)}}
  end

  def find_sent_copy(client, outgoing) do
    if state().hide_search do
      :absent
    else
      Enum.find_value(state().messages, :absent, fn {{folder, uid}, raw} ->
        if folder == client.folder do
          case MIME.decode(raw, "outgoing", ~U[2026-12-04 12:00:00Z]) do
            {:ok, attrs}
            when attrs.message_id_header == outgoing.message_id_header and
                   attrs.content_fingerprint == outgoing.content_fingerprint ->
              {:found, %{uid: uid, raw: raw, internal_date: ~U[2026-12-04 12:00:00Z]}}

            _ ->
              nil
          end
        end
      end)
    end
  end

  def fetch(client, uid, _limit) do
    send(state().owner, {:peek_message, client.folder, uid})

    case state().messages[{client.folder, uid}] do
      nil -> {:ok, %{uid: uid, error: "message_unavailable"}}
      raw -> {:ok, %{uid: uid, raw: raw, internal_date: ~U[2026-12-04 12:00:00Z]}}
    end
  end

  def fetch_part(client, uid, locator, _limit) do
    send(state().owner, {:peek_part, client.folder, uid, locator})

    with raw when is_binary(raw) <- state().messages[{client.folder, uid}],
         {:ok, bytes} <- AttachmentMIME.extract(raw, locator) do
      {:ok, Base.encode64(bytes)}
    else
      _ -> {:error, :missing}
    end
  end

  def delete_message(_opts, target, fingerprint) do
    send(state().owner, {:delete, target})

    with true <- state().uidplus,
         true <- target["uid_validity"] == state().validity do
      raw = state().messages[{target["folder"], target["uid"]}]

      if is_nil(raw) do
        :ok
      else
        {:ok, attrs} = MIME.decode(raw, "outgoing", ~U[2026-12-04 12:00:00Z])

        if attrs.content_fingerprint == fingerprint do
          Agent.update(
            server(),
            &%{&1 | messages: Map.delete(&1.messages, {target["folder"], target["uid"]})}
          )

          :ok
        else
          {:error, :content_changed}
        end
      end
    else
      _ -> {:error, :unsafe}
    end
  end

  def fetch_batch(client, cursor, _since, _count, _limit) do
    entries =
      state().messages
      |> Enum.filter(fn {{folder, uid}, _} -> folder == client.folder and uid > cursor end)
      |> Enum.sort()
      |> Enum.take(1)
      |> Enum.map(fn {{_, uid}, raw} ->
        %{uid: uid, raw: raw, internal_date: ~U[2026-12-04 12:00:00Z]}
      end)

    {:ok,
     %{
       entries: entries,
       through: if(entries == [], do: cursor, else: hd(entries).uid),
       more: false
     }}
  end
end
