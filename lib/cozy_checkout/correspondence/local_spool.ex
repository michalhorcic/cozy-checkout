defmodule CozyCheckout.Correspondence.LocalSpool do
  @moduledoc "Private, bounded, immutable files for drafts and outgoing MIME; no payloads in the DB."
  import Ecto.Query
  require Logger
  alias CozyCheckout.Repo

  alias CozyCheckout.Correspondence.{
    AttachmentMIME,
    Attachment,
    IMAPObject,
    ManagedObjects,
    MIME,
    Outgoing
  }

  @grace 7 * 86400

  def config(opts) do
    root =
      opts[:attachments_spool_dir] || Path.join(System.tmp_dir!(), "cozy-checkout-mail-spool")

    if is_binary(opts[:account]) and opts[:account] != "" and is_binary(root) and
         String.trim(root) != "" and Path.type(root) == :absolute do
      {:ok, Keyword.put(opts, :attachments_spool_dir, Path.expand(root))}
    else
      {:error, :attachments_not_configured}
    end
  end

  def store(raw, role, opts) do
    with {:ok, decoded} <- MIME.decode(raw, "outgoing", DateTime.utc_now()),
         {:ok, _} <-
           Repo.insert(
             %IMAPObject{
               storage: "local",
               folder: opts[:attachments_spool_dir],
               role: role,
               account_identity: ManagedObjects.identity(opts),
               message_id_header: decoded.message_id_header,
               content_fingerprint: decoded.content_fingerprint,
               sha256: AttachmentMIME.hash(raw),
               manifest: decoded.attachments,
               mime_date:
                 DateTime.from_unix!(
                   DateTime.to_unix(decoded.sent_at, :microsecond),
                   :microsecond
                 ),
               retired_at: DateTime.utc_now(),
               delete_after: DateTime.add(DateTime.utc_now(), @grace, :second)
             },
             on_conflict: :nothing,
             conflict_target: [:message_id_header],
             log: false
           ),
         object <- Repo.get_by!(IMAPObject, message_id_header: decoded.message_id_header),
         true <-
           object.storage == "local" and object.folder == opts[:attachments_spool_dir] and
             object.account_identity == ManagedObjects.identity(opts) and
             object.sha256 == AttachmentMIME.hash(raw) and
             object.state in ["reserved", "ready"],
         :ok <- publish(object, raw),
         {:ok, _} <- read_file(object) do
      ready(object)
    else
      _ -> failure()
    end
  rescue
    _ -> failure()
  catch
    _, _ -> failure()
  end

  # Only generated UUIDs enter paths. Original filenames are metadata only.
  defp path(object), do: Path.join(object.folder, Ecto.UUID.cast!(object.id) <> ".eml")

  defp publish(object, raw) do
    root = object.folder

    with :ok <- File.mkdir_p(root), :ok <- File.chmod(root, 0o700) do
      case File.lstat(path(object)) do
        {:ok, %{type: :regular}} -> :ok
        {:error, :enoent} -> write_new(object, raw)
        _ -> {:error, :unsafe_file}
      end
    end
  end

  defp write_new(object, raw) do
    temporary = path(object) <> "." <> Ecto.UUID.generate() <> ".tmp"

    try do
      with {:ok, file} <- File.open(temporary, [:write, :binary, :exclusive]) do
        result =
          try do
            with :ok <- File.chmod(temporary, 0o600),
                 :ok <- IO.binwrite(file, raw),
                 :ok <- :file.sync(file),
                 # A hard link publishes atomically without overwriting an existing file.
                 result <- File.ln(temporary, path(object)) do
              if result == {:error, :eexist}, do: :ok, else: result
            end
          after
            File.close(file)
          end

        result
      end
    after
      File.rm(temporary)
    end
  end

  defp ready(object) do
    {count, _} =
      Repo.update_all(
        from(o in IMAPObject, where: o.id == ^object.id and o.state in ["reserved", "ready"]),
        set: [state: "ready", updated_at: DateTime.utc_now()]
      )

    if count == 1, do: {:ok, Repo.get!(IMAPObject, object.id)}, else: failure()
  end

  def read(%IMAPObject{storage: "local", state: "ready"} = object) do
    opts = Application.get_env(:cozy_checkout, :mailbox_sync, [])

    with {:ok, config} <- config(opts),
         true <-
           object.folder == config[:attachments_spool_dir] and
             object.account_identity == ManagedObjects.identity(opts) do
      read_file(object)
    else
      _ -> {:error, :attachment_spool_unavailable}
    end
  rescue
    _ -> {:error, :attachment_spool_unavailable}
  end

  def read(_), do: {:error, :attachment_spool_unavailable}

  defp read_file(object) do
    with {:ok, %{type: :regular, size: size}} <- File.lstat(path(object)),
         true <- size <= AttachmentMIME.max_raw(),
         {:ok, raw} <- File.read(path(object)),
         true <- AttachmentMIME.hash(raw) == object.sha256 do
      {:ok, raw}
    else
      _ -> {:error, :attachment_spool_unavailable}
    end
  end

  def reconcile do
    opts = Application.get_env(:cozy_checkout, :mailbox_sync, [])

    with {:ok, opts} <- config(opts) do
      root = opts[:attachments_spool_dir]
      identity = ManagedObjects.identity(opts)
      # Repair a crash after atomic publication but before marking the reservation ready.
      Repo.all(
        from o in IMAPObject,
          where:
            o.storage == "local" and o.state == "reserved" and
              o.folder == ^root and o.account_identity == ^identity,
          order_by: o.inserted_at,
          limit: 5
      )
      |> Enum.each(fn object ->
        if match?({:ok, _}, read_file(object)), do: ready(object)
      end)

      cleanup(root, identity)
      cleanup_temporary(root)
      :ok
    end
  rescue
    _ -> failure()
  catch
    _, _ -> failure()
  end

  defp pinned?(id) do
    Repo.exists?(
      from a in Attachment,
        where:
          a.imap_object_id == ^id and
            (not is_nil(a.draft_id) or not is_nil(a.message_id))
    ) or
      Repo.exists?(
        from o in Outgoing,
          where:
            o.imap_object_id == ^id and
              (o.state != "accepted" or o.sent_copy_state != "stored" or is_nil(o.copy_seen_at))
      )
  end

  defp cleanup(root, identity) do
    now = DateTime.utc_now()

    Repo.all(
      from o in IMAPObject,
        as: :object,
        where:
          o.storage == "local" and o.folder == ^root and o.account_identity == ^identity and
            o.state in ["reserved", "ready", "deleting"] and o.delete_after <= ^now and
            not is_nil(o.retired_at) and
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
        order_by: o.delete_after,
        limit: 10
    )
    |> Enum.each(fn candidate ->
      claimed =
        Repo.transact(fn ->
          object =
            Repo.one!(from o in IMAPObject, where: o.id == ^candidate.id, lock: "FOR UPDATE")

          if ((object.state in ["reserved", "ready", "deleting"] and object.retired_at) &&
                object.delete_after && DateTime.compare(object.delete_after, now) != :gt) and
               not pinned?(object.id) do
            {:ok, object |> Ecto.Changeset.change(state: "deleting") |> Repo.update!()}
          else
            {:ok, :skip}
          end
        end)

      case claimed do
        {:ok, %IMAPObject{} = object} ->
          # No recursive directory deletion; never follow a symbolic link.
          result =
            case File.lstat(path(object)) do
              {:error, :enoent} ->
                :ok

              {:ok, %{type: :regular}} ->
                with {:ok, _} <- read_file(object), do: File.rm(path(object))

              _ ->
                {:error, :unsafe_file}
            end

          if result == :ok,
            do: object |> Ecto.Changeset.change(state: "deleted") |> Repo.update!()

        _ ->
          :ok
      end
    end)
  end

  defp cleanup_temporary(root) do
    cutoff = System.os_time(:second) - @grace

    case File.ls(root) do
      {:ok, names} ->
        names
        |> Enum.filter(&Regex.match?(~r/\A[0-9a-f-]{36}\.eml\.[0-9a-f-]{36}\.tmp\z/, &1))
        |> Enum.take(100)
        |> Enum.each(fn name ->
          file = Path.join(root, name)

          case File.lstat(file, time: :posix) do
            {:ok, %{type: :regular, mtime: time}} when time < cutoff -> File.rm(file)
            _ -> :ok
          end
        end)

      _ ->
        :ok
    end
  end

  defp failure do
    Logger.warning("Mail attachment spool operation failed category=attachment_spool_unavailable")
    {:error, :attachment_spool_unavailable}
  end
end
