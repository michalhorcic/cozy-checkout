defmodule CozyCheckout.Correspondence.ManagedObjects do
  @moduledoc "Metadata-only references to private local spools or legacy managed IMAP objects."
  require Logger
  import Ecto.Query
  alias CozyCheckout.Repo
  alias CozyCheckout.Correspondence.{AttachmentMIME, IMAPObject, MIME, Attachment, Outgoing}

  def adapter,
    do:
      Application.get_env(
        :cozy_checkout,
        :attachment_imap_adapter,
        CozyCheckout.Correspondence.IMAP
      )

  # Include endpoint and login, not the password (credential rotation is safe).
  def identity(opts),
    do:
      AttachmentMIME.hash(
        :erlang.term_to_binary({opts[:account], opts[:host], opts[:port], opts[:username]})
      )

  def config do
    opts = Application.get_env(:cozy_checkout, :mailbox_sync, [])

    case Keyword.get(opts, :attachments_storage, "local") do
      "local" -> CozyCheckout.Correspondence.LocalSpool.config(opts)
      "imap" -> imap_config()
      _ -> {:error, :attachments_not_configured}
    end
  end

  defp imap_config do
    opts = Application.get_env(:cozy_checkout, :mailbox_sync, [])
    folder = opts[:attachments_folder]

    if is_binary(folder) and String.trim(folder) != "" and
         String.downcase(folder) not in Enum.map(
           [opts[:inbox], opts[:sent]],
           &String.downcase(&1 || "")
         ) and
         Enum.all?(
           [:host, :username, :password, :account],
           &(is_binary(opts[&1]) and opts[&1] != "")
         ) and
         is_integer(opts[:port]) and opts[:port] in 1..65535 do
      {:ok, opts}
    else
      {:error, :attachments_not_configured}
    end
  end

  def enabled?,
    do:
      Application.get_env(:cozy_checkout, :mailbox_sync, [])[:attachments_enabled] == true and
        match?({:ok, _}, config())

  # Select storage only for new work. Existing rows always retain their own backend.
  def store(raw, role) do
    with {:ok, opts} <- config() do
      if opts[:attachments_storage] == "imap",
        do: store_imap(raw, role, opts),
        else: CozyCheckout.Correspondence.LocalSpool.store(raw, role, opts)
    end
  end

  defp store_imap(raw, role, opts) do
    with {:ok, decoded} <- MIME.decode(raw, "outgoing", DateTime.utc_now()),
         {:ok, _reserved} <-
           Repo.insert(
             %IMAPObject{
               account_identity: identity(opts),
               folder: opts[:attachments_folder],
               role: role,
               message_id_header: decoded.message_id_header,
               content_fingerprint: decoded.content_fingerprint,
               manifest: decoded.attachments,
               mime_date:
                 DateTime.from_unix!(
                   DateTime.to_unix(decoded.sent_at, :microsecond),
                   :microsecond
                 ),
               sha256: AttachmentMIME.hash(raw),
               retired_at: DateTime.utc_now()
             },
             log: false,
             on_conflict: :nothing,
             conflict_target: [:message_id_header]
           ) do
      object = Repo.get_by!(IMAPObject, message_id_header: decoded.message_id_header)

      result =
        cond do
          object.sha256 != AttachmentMIME.hash(raw) or object.account_identity != identity(opts) or
              object.folder != opts[:attachments_folder] ->
            {:error, :attachment_identity_changed}

          object.state == "ready" ->
            case read(object) do
              {:ok, _} -> {:ok, object}
              error -> error
            end

          true ->
            append(object, raw, opts)
        end

      case result do
        {:ok, object} -> {:ok, object}
        {:error, reason} -> report_failure(:store, reason)
        _ -> report_failure(:store, :attachment_store_failed)
      end
    else
      {:error, reason} -> report_failure(:store, reason)
      _ -> report_failure(:store, :attachment_store_failed)
    end
  rescue
    _ -> report_failure(:store, :attachment_store_failed)
  catch
    _, _ -> report_failure(:store, :attachment_store_failed)
  end

  defp append(object, raw, opts) do
    with {:ok, client} <- adapter().open_managed(opts, object.folder) do
      try do
        # Durable claim before the first byte can cause a remote side effect.
        {claimed, _} =
          Repo.update_all(
            from(o in IMAPObject, where: o.id == ^object.id and o.state == "reserved"),
            set: [state: "appending", updated_at: DateTime.utc_now()]
          )

        if claimed == 1 do
          case adapter().append_sent(client, object.folder, raw, DateTime.utc_now()) do
            result when elem(result, 0) in [:ok, :unknown] ->
              verify(object, client)

            {:error, :sent_copy_append_rejected} ->
              Repo.update_all(
                from(o in IMAPObject, where: o.id == ^object.id and o.state == "appending"),
                set: [state: "reserved", updated_at: DateTime.utc_now()]
              )

              {:error, :sent_copy_append_rejected}

            _ ->
              {:error, :attachment_verification_failed}
          end
        else
          verify(object, client)
        end
      after
        adapter().close(client)
      end
    end
  end

  defp verify(object, client) do
    case adapter().find_sent_copy(client, object) do
      {:found, entry} ->
        if AttachmentMIME.hash(entry.raw) == object.sha256 do
          {updated, _} =
            Repo.update_all(
              from(o in IMAPObject,
                where: o.id == ^object.id and o.state in ["appending", "ready"]
              ),
              set: [
                state: "ready",
                uid_validity: client.uid_validity,
                uid: entry.uid,
                updated_at: DateTime.utc_now()
              ]
            )

          if updated == 1,
            do: {:ok, Repo.get!(IMAPObject, object.id)},
            else: {:error, :attachment_unavailable}
        else
          {:error, :attachment_identity_changed}
        end

      _ ->
        {:error, :attachment_verification_failed}
    end
  end

  @safe_errors ~w(attachments_not_configured attachment_store_failed attachment_identity_changed attachment_unavailable attachment_verification_failed sent_copy_append_rejected imap_dns_failed imap_connection_refused imap_connect_timeout imap_tls_failed imap_connect_failed imap_greeting_failed imap_login_failed imap_examine_failed imap_invalid_mailbox imap_open_failed imap_command_failed imap_io_failed managed_folder_unsupported managed_folder_uidplus_required managed_folder_select_failed managed_folder_read_only uid_validity_changed)a

  @doc false
  def report_failure(stage, reason) when stage in [:store, :upload] do
    category = if reason in @safe_errors, do: reason, else: :attachment_store_failed
    # No exception messages, remote responses, credentials, names or MIME bytes.
    Logger.warning("Attachment IMAP operation failed stage=#{stage} category=#{category}")
    {:error, category}
  end

  def read(%IMAPObject{storage: "local"} = object),
    do: CozyCheckout.Correspondence.LocalSpool.read(object)

  def read(%IMAPObject{storage: "imap", state: "ready"} = object) do
    with {:ok, opts} <- imap_config(),
         true <-
           object.account_identity == identity(opts) and
             object.folder == opts[:attachments_folder],
         {:ok, client} <- adapter().open(opts, object.folder) do
      try do
        with true <- client.uid_validity == object.uid_validity,
             {:ok, %{raw: raw}} <- adapter().fetch(client, object.uid, AttachmentMIME.max_raw()),
             true <- AttachmentMIME.hash(raw) == object.sha256 do
          {:ok, raw}
        else
          _ -> {:error, :attachment_unavailable}
        end
      after
        adapter().close(client)
      end
    else
      _ -> {:error, :attachment_unavailable}
    end
  rescue
    _ -> {:error, :attachment_unavailable}
  catch
    _, _ -> {:error, :attachment_unavailable}
  end

  def read(_), do: {:error, :attachment_unavailable}

  def retain!(object),
    do: object |> Ecto.Changeset.change(retired_at: nil, delete_after: nil) |> Repo.update!()

  # Bound work per run. Uncertain writes are searched, never appended again.
  def reconcile do
    CozyCheckout.Correspondence.LocalSpool.reconcile()

    with {:ok, opts} <- imap_config() do
      Repo.all(
        from o in IMAPObject,
          where:
            o.storage == "imap" and o.state == "appending" and
              o.account_identity == ^identity(opts) and
              o.folder == ^opts[:attachments_folder],
          limit: 5
      )
      |> Enum.each(fn object ->
        with {:ok, client} <- adapter().open(opts, object.folder) do
          try do
            verify(object, client)
          after
            adapter().close(client)
          end
        end
      end)

      cleanup(opts)
    else
      {:error, _} -> :ok
    end
  rescue
    _ -> {:error, :attachment_cleanup_failed}
  catch
    _, _ -> {:error, :attachment_cleanup_failed}
  end

  defp cleanup(opts) do
    cutoff = DateTime.add(DateTime.utc_now(), -7 * 86400, :second)
    # References, including unresolved outbox attempts, always pin an object.
    candidates =
      Repo.all(
        from o in IMAPObject,
          as: :object,
          where:
            o.storage == "imap" and o.state in ["ready", "deleting"] and o.retired_at < ^cutoff and
              o.account_identity == ^identity(opts) and o.folder == ^opts[:attachments_folder] and
              not exists(
                from a in Attachment,
                  where:
                    a.imap_object_id == parent_as(:object).id and
                      (not is_nil(a.draft_id) or not is_nil(a.message_id))
              ) and
              not exists(
                from out in Outgoing,
                  where:
                    out.imap_object_id == parent_as(:object).id and
                      (out.state != "accepted" or out.sent_copy_state != "stored" or
                         is_nil(out.copy_seen_at))
              ),
          limit: 5
      )

    Enum.each(candidates, fn candidate ->
      # Lock only the short DB claim, never the network operation. Upload/freeze
      # must lock this same row and can attach only a ready object.
      claimed =
        Repo.transact(fn ->
          object =
            Repo.one!(from o in IMAPObject, where: o.id == ^candidate.id, lock: "FOR UPDATE")

          pinned =
            Repo.exists?(
              from a in Attachment,
                where:
                  a.imap_object_id == ^object.id and
                    (not is_nil(a.draft_id) or not is_nil(a.message_id))
            ) or
              Repo.exists?(
                from o in Outgoing,
                  where:
                    o.imap_object_id == ^object.id and
                      (o.state != "accepted" or o.sent_copy_state != "stored" or
                         is_nil(o.copy_seen_at))
              )

          if ((not pinned and object.retired_at) &&
                DateTime.compare(object.retired_at, cutoff) == :lt) and
               object.state in ["ready", "deleting"] do
            {:ok, object |> Ecto.Changeset.change(state: "deleting") |> Repo.update!()}
          else
            {:ok, :skip}
          end
        end)

      case claimed do
        {:ok, %IMAPObject{} = object} ->
          target = %{
            "folder" => object.folder,
            "uid_validity" => object.uid_validity,
            "uid" => object.uid
          }

          # Deletion independently verifies UIDVALIDITY and MIME fingerprint,
          # and accepts an already absent UID after an interrupted cleanup.
          with :ok <- adapter().delete_message(opts, target, object.content_fingerprint) do
            object |> Ecto.Changeset.change(state: "deleted") |> Repo.update!()
          end

        _ ->
          :ok
      end
    end)

    :ok
  end
end
