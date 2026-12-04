defmodule CozyCheckout.Correspondence.Deletions do
  @moduledoc "Explicit local purge, content-free reimport suppression and targeted remote deletion."
  import Ecto.Query
  alias CozyCheckout.Repo

  alias CozyCheckout.Correspondence.{
    Config,
    Deletion,
    Draft,
    Assignment,
    Mailbox,
    Message,
    Occurrence,
    Outgoing,
    Threading
  }

  alias CozyCheckout.Workers.MailDeleteWorker

  def request(id, scope) do
    Repo.transact(fn ->
      Threading.lock!()
      message = Repo.one(from m in Message, where: m.id == ^id, lock: "FOR UPDATE")

      cond do
        is_nil(message) ->
          {:error, :unavailable}

        not accessible?(id, scope) ->
          {:error, :unavailable}

        true ->
          outgoing =
            Repo.all(
              from o in Outgoing,
                where: o.source_message_id == ^id or o.sent_message_id == ^id,
                order_by: o.id,
                lock: "FOR UPDATE"
            )

          cond do
            Enum.any?(outgoing, &(&1.state in ["queued", "sending", "unknown"])) ->
              {:error, :delivery_pending}

            Enum.any?(
              outgoing,
              &(&1.sent_message_id == id and
                    (&1.sent_copy_state in ["checking", "appending"] or &1.sent_copy_uncertain))
            ) ->
              {:error, :copy_pending}

            true ->
              purge(message, outgoing)
          end
      end
    end)
  end

  defp accessible?(id, scope) do
    query =
      from m in Message, left_join: a in Assignment, on: a.message_id == m.id, where: m.id == ^id

    query =
      case scope do
        :all -> query
        nil -> where(query, [m, a], is_nil(a.booking_id))
        booking_id -> where(query, [m, a], a.booking_id == ^booking_id)
      end

    Repo.exists?(query)
  end

  def irrelevant_page(page) do
    rows =
      Repo.all(
        from m in Message,
          join: a in Assignment,
          on: a.message_id == m.id,
          where: a.irrelevant,
          order_by: [desc: m.sent_at, desc: m.id],
          limit: 21,
          offset: ^((max(page, 1) - 1) * 20),
          select: %{id: m.id, subject: m.subject}
      )

    %{entries: Enum.take(rows, 20), has_more: length(rows) > 20}
  end

  defp purge(message, outgoing) do
    targets =
      Repo.all(
        from o in Occurrence,
          join: b in Mailbox,
          on: b.id == o.mailbox_id,
          where: o.message_id == ^message.id,
          select: %{
            account: b.account,
            folder: b.folder,
            uid_validity: o.uid_validity,
            uid: o.uid
          }
      )
      |> Enum.map(fn target ->
        target |> Map.new(fn {k, v} -> {to_string(k), v} end) |> Map.put("state", "pending")
      end)
      |> Enum.uniq()

    # APPENDUID may already identify a server copy before normal import creates
    # its occurrence. Include it, or keep a discovery marker until sync finds it.
    sent = Enum.filter(outgoing, &(&1.sent_message_id == message.id))

    targets =
      Enum.reduce(sent, targets, fn item, acc ->
        if is_binary(item.sent_copy_folder) and
             (item.sent_copy_saved_at || item.sent_copy_mode == "server") do
          target = %{
            "account" => item.account,
            "folder" => item.sent_copy_folder,
            "uid_validity" => item.sent_copy_uid_validity,
            "uid" => item.sent_copy_uid,
            "state" => "pending"
          }

          known =
            Enum.any?(
              acc,
              &(&1["account"] == item.account and &1["folder"] == item.sent_copy_folder)
            )

          if known, do: acc, else: [target | acc]
        else
          acc
        end
      end)

    now = DateTime.utc_now()

    Repo.update_all(from(o in Outgoing, where: o.source_message_id == ^message.id),
      set: [deleted_source_message_id: message.id, updated_at: now]
    )

    Repo.update_all(from(o in Outgoing, where: o.sent_message_id == ^message.id),
      set: [
        deleted_sent_message_id: message.id,
        sent_copy_state: "failed",
        sent_copy_error: "message_deleted",
        updated_at: now
      ],
      inc: [sent_copy_attempt: 1]
    )

    deletion =
      Repo.insert!(%Deletion{
        id: message.id,
        fingerprint: message.content_fingerprint,
        targets: targets,
        state: if(targets == [], do: "done", else: "pending")
      })

    Repo.delete_all(from d in Draft, where: d.message_id == ^message.id)
    Repo.delete_all(from o in Occurrence, where: o.message_id == ^message.id)
    Repo.delete!(message)
    # Empty conversation workflow metadata is no longer useful for a purged spam message.
    if not Repo.exists?(from m in Message, where: m.conversation_id == ^message.conversation_id),
      do:
        Repo.delete_all(
          from c in CozyCheckout.Correspondence.Conversation,
            where: c.id == ^message.conversation_id
        )

    if targets != [], do: enqueue(deletion.id)

    for target <- targets, is_nil(target["uid"]) or is_nil(target["uid_validity"]) do
      CozyCheckout.Workers.MailboxSyncWorker.new(%{
        account: target["account"],
        folder: target["folder"]
      })
      |> Oban.insert!()
    end

    {:ok, deletion}
  end

  def suppressed(fingerprints) do
    Repo.all(from d in Deletion, where: d.fingerprint in ^fingerprints)
    |> Map.new(&{&1.fingerprint, &1})
  end

  # Called under the import's threading lock. SQL array push preserves another
  # target appended by the same batch, without per-message lookup queries.
  def track_import!(deletion, mailbox, validity, uid) do
    target = %{
      "account" => mailbox.account,
      "folder" => mailbox.folder,
      "uid_validity" => validity,
      "uid" => uid,
      "state" => "pending"
    }

    if not Enum.any?(
         deletion.targets,
         &(Map.take(&1, ["account", "folder", "uid_validity", "uid"]) ==
             Map.drop(target, ["state"]))
       ) do
      # A newly observed UID namespace supersedes targets from that folder's
      # old namespace. Those identifiers can never be used for deletion again.
      query =
        from d in Deletion,
          where: d.id == ^deletion.id,
          update: [
            set: [
              targets:
                fragment(
                  "array_append(ARRAY(SELECT CASE WHEN item->>'account' = ? AND item->>'folder' = ? AND (item->>'uid' IS NULL OR item->>'uid_validity' IS DISTINCT FROM ?) THEN jsonb_set(item, '{state}', to_jsonb('done'::text)) ELSE item END FROM unnest(?) AS item), ?::jsonb)",
                  ^mailbox.account,
                  ^mailbox.folder,
                  ^to_string(validity),
                  d.targets,
                  type(^target, :map)
                ),
              state: "pending",
              error: nil,
              updated_at: ^DateTime.utc_now()
            ]
          ]

      Repo.update_all(query, [])
      enqueue(deletion.id)
    end

    :ok
  end

  def retry(id) do
    with {:ok, id} <- Ecto.UUID.cast(id) do
      retry_valid(id)
    else
      _ -> {:error, :unavailable}
    end
  end

  defp retry_valid(id) do
    case Repo.get(Deletion, id) do
      %Deletion{state: state} when state != "done" -> {:ok, enqueue(id)}
      _ -> {:error, :unavailable}
    end
  end

  defp enqueue(id), do: %{deletion_id: id} |> MailDeleteWorker.new() |> Oban.insert!()

  def outstanding do
    Repo.all(
      from d in Deletion,
        where: d.state != "done",
        order_by: [desc: d.updated_at],
        limit: 10,
        select: %{id: d.id, state: d.state, error: d.error, total: fragment("count(*) OVER ()")}
    )
  end

  def run(id) do
    Repo.transact(
      fn ->
        case Repo.one(from d in Deletion, where: d.id == ^id, lock: "FOR UPDATE") do
          nil -> {:ok, :done}
          %Deletion{state: "done"} -> {:ok, :done}
          deletion -> perform_target(deletion)
        end
      end,
      timeout: 120_000
    )
  end

  defp perform_target(deletion) do
    target =
      Enum.find(deletion.targets, &(&1["state"] == "pending")) ||
        Enum.find(deletion.targets, &(&1["state"] != "done"))

    result = remote(target, deletion.fingerprint)

    targets =
      Enum.map(deletion.targets, fn item ->
        if item == target,
          do: Map.put(item, "state", if(result == :ok, do: "done", else: "failed")),
          else: item
      end)

    state =
      cond do
        Enum.all?(targets, &(&1["state"] == "done")) -> "done"
        result == :ok -> "pending"
        true -> "failed"
      end

    error =
      case result do
        :ok -> nil
        {:error, category} -> to_string(category)
      end

    deletion
    |> Ecto.Changeset.change(targets: targets, state: state, error: error)
    |> Repo.update!()

    if state == "pending", do: enqueue(deletion.id)
    # Commit remote failure state; Oban may safely retry the same verified UID.
    {:ok, result}
  end

  defp remote(%{"uid" => uid, "uid_validity" => validity}, _fingerprint)
       when is_nil(uid) or is_nil(validity), do: {:error, :delete_needs_sync}

  defp remote(target, fingerprint) do
    with {:ok, opts} <- Config.get(),
         true <-
           target["account"] == opts[:account] and
             Enum.any?(Config.folders(opts), &(elem(&1, 0) == target["folder"])),
         true <- is_binary(fingerprint),
         adapter <- Config.adapter(),
         true <- Code.ensure_loaded?(adapter) and function_exported?(adapter, :delete_message, 3) do
      case adapter.delete_message(opts, target, fingerprint) do
        :ok ->
          :ok

        {:error, category}
        when category in [
               :delete_uid_validity_changed,
               :delete_unsupported,
               :delete_content_mismatch,
               :delete_unverified
             ] ->
          {:error, category}

        _ ->
          {:error, :delete_unverified}
      end
    else
      _ -> {:error, :delete_not_configured}
    end
  rescue
    _ -> {:error, :delete_interrupted}
  catch
    _, _ -> {:error, :delete_interrupted}
  end

  def error_label("delete_needs_sync"),
    do: "Čeká na dohledání serverové kopie synchronizací. Potom lze smazání zopakovat."

  def error_label("delete_uid_validity_changed"),
    do: "Změnily se identifikátory složky. Spusťte synchronizaci a znovu ověřte smazání."

  def error_label("delete_unsupported"), do: "Server nepodporuje bezpečné mazání konkrétních UID."

  def error_label("delete_content_mismatch"),
    do: "Obsah na serveru neodpovídá zprávě. Nic dalšího se nesmazalo."

  def error_label("delete_not_configured"), do: "Zkontrolujte IMAP účet a cílovou složku."
  def error_label(_), do: "Smazání na serveru se nepodařilo potvrdit. Lze je bezpečně zopakovat."
end
