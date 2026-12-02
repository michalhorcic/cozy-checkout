defmodule CozyCheckout.Correspondence.Sync do
  @moduledoc "Atomic bounded import, occurrence idempotence and durable per-folder progress."
  require Logger
  import Ecto.Query
  alias CozyCheckout.Repo
  alias CozyCheckout.Correspondence.{Config, Mailbox, Message, MIME, Occurrence}

  def enqueue do
    case Config.get() do
      {:ok, opts} ->
        Enum.each(Config.folders(opts), fn {folder, _} ->
          CozyCheckout.Workers.MailboxSyncWorker.new(%{account: opts[:account], folder: folder})
          |> Oban.insert!()
        end)

        :ok

      :disabled ->
        :disabled
    end
  end

  def run(opts, folder, direction, retry_id \\ nil) do
    mailbox = ensure_mailbox(opts, folder)

    result =
      Repo.transact(
        fn ->
          # A database lock, rather than queue concurrency, also serializes workers on other nodes.
          %{rows: [[locked]]} =
            Repo.query!("SELECT pg_try_advisory_xact_lock(hashtextextended($1, 0))", [
              "mailbox:" <> mailbox.id
            ])

          if locked do
            mailbox = Repo.get!(Mailbox, mailbox.id)

            with {:ok, client} <- Config.adapter().open(opts, folder) do
              try do
                if retry_id,
                  do: retry_occurrence(client, mailbox, retry_id, opts, direction),
                  else: import_batch(client, mailbox, opts, direction)
              after
                Config.adapter().close(client)
              end
            end
          else
            {:ok, :busy}
          end
        end,
        timeout: 120_000
      )

    case result do
      {:error, _} ->
        record_error(mailbox)
        {:error, :mailbox_sync_failed}

      other ->
        other
    end
  rescue
    _ ->
      # Exceptions (including parser/driver details) must never be serialized into Oban errors.
      record_folder_error(opts, folder)
      {:error, :mailbox_sync_failed}
  catch
    :exit, _ ->
      record_folder_error(opts, folder)
      {:error, :mailbox_sync_failed}
  end

  defp ensure_mailbox(opts, folder) do
    now = DateTime.utc_now()

    Repo.insert_all(
      Mailbox,
      [
        %{
          id: Ecto.UUID.generate(),
          account: opts[:account],
          folder: folder,
          import_since: opts[:since],
          last_uid: 0,
          caught_up: false,
          inserted_at: now,
          updated_at: now
        }
      ],
      on_conflict: :nothing,
      conflict_target: [:account, :folder]
    )

    Repo.get_by!(Mailbox, account: opts[:account], folder: folder)
  end

  defp import_batch(client, mailbox, opts, direction) do
    # Moving the start date earlier intentionally rescans the configured range, with deduplication.
    reset = mailbox.uid_validity != client.uid_validity or mailbox.import_since != opts[:since]
    last_uid = if reset, do: 0, else: mailbox.last_uid

    with {:ok, batch} <-
           Config.adapter().fetch_batch(
             client,
             last_uid,
             opts[:since],
             opts[:batch_size],
             opts[:max_bytes]
           ) do
      Enum.each(batch.entries, &persist_entry!(&1, mailbox, client.uid_validity, direction))

      mailbox
      |> Ecto.Changeset.change(
        uid_validity: client.uid_validity,
        last_uid: batch.through,
        import_since: opts[:since],
        last_success_at: DateTime.utc_now(),
        last_error: nil,
        caught_up: not batch.more
      )
      |> Repo.update!()

      Logger.info("Mailbox batch stored",
        mailbox_id: mailbox.id,
        count: length(batch.entries),
        cursor: batch.through
      )

      {:ok, if(batch.more, do: :more, else: :done)}
    end
  end

  defp persist_entry!(%{uid: uid} = entry, mailbox, validity, direction) do
    previous = Repo.get_by(Occurrence, mailbox_id: mailbox.id, uid_validity: validity, uid: uid)
    occurrence = previous || %Occurrence{mailbox_id: mailbox.id, uid_validity: validity, uid: uid}

    # Once successfully imported, an occurrence is immutable, including after a manual reassignment.
    if is_nil(previous) or is_nil(previous.message_id) do
      attrs =
        case entry do
          %{error: error} when error in ["message_too_large", "message_unavailable"] ->
            %{error: error, message_id: nil}

          %{raw: raw, internal_date: date} ->
            case MIME.decode(raw, direction, date) do
              {:ok, attrs} -> %{message_id: persist_message!(attrs), error: nil}
              {:error, _} -> %{message_id: nil, error: "invalid_mime"}
            end
        end

      occurrence |> Ecto.Changeset.change(attrs) |> Repo.insert_or_update!(log: false)
    end

    :ok
  end

  defp persist_message!(attrs) do
    cs = Message.changeset(%Message{}, attrs)
    if not cs.valid?, do: raise(ArgumentError, "invalid decoded message")
    message = Ecto.Changeset.apply_changes(cs)
    now = DateTime.utc_now()

    row =
      message
      |> Map.from_struct()
      |> Map.drop([:__meta__])
      |> Map.merge(%{
        id: Ecto.UUID.generate(),
        inserted_at: now,
        updated_at: now,
        message_id_header: attrs.message_id_header,
        content_fingerprint: attrs.content_fingerprint
      })

    Repo.insert_all(Message, [row],
      on_conflict: :nothing,
      conflict_target: [:content_fingerprint],
      log: false
    )

    Repo.one!(
      from m in Message, where: m.content_fingerprint == ^attrs.content_fingerprint, select: m.id
    )
  end

  defp retry_occurrence(client, mailbox, id, opts, direction) do
    occurrence = Repo.get_by!(Occurrence, id: id, mailbox_id: mailbox.id)

    if occurrence.uid_validity != client.uid_validity do
      {:error, :uid_validity_changed}
    else
      with {:ok, entry} <- Config.adapter().fetch(client, occurrence.uid, opts[:max_bytes]) do
        persist_entry!(entry, mailbox, client.uid_validity, direction)
        {:ok, :done}
      end
    end
  end

  def retry(id) do
    with {:ok, opts} <- Config.get(),
         %Occurrence{message_id: nil} = occurrence <- Repo.get(Occurrence, id),
         %Mailbox{} = mailbox <- Repo.get(Mailbox, occurrence.mailbox_id),
         true <-
           mailbox.account == opts[:account] and
             Enum.any?(Config.folders(opts), &(elem(&1, 0) == mailbox.folder)) do
      CozyCheckout.Workers.MailboxSyncWorker.new(%{
        account: opts[:account],
        folder: mailbox.folder,
        retry_id: id
      })
      |> Oban.insert()
    else
      _ -> {:error, :unavailable}
    end
  end

  def status do
    case Config.get() do
      :disabled ->
        %{enabled: false, since: nil, mailboxes: [], errors: []}

      {:ok, opts} ->
        folders = Enum.map(Config.folders(opts), &elem(&1, 0))

        boxes =
          Repo.all(
            from m in Mailbox,
              where: m.account == ^opts[:account] and m.folder in ^folders,
              order_by: m.folder
          )

        ids = Enum.map(boxes, & &1.id)

        errors =
          Repo.all(
            from o in Occurrence,
              join: m in Mailbox,
              on: o.mailbox_id == m.id,
              where: o.mailbox_id in ^ids and not is_nil(o.error),
              order_by: [desc: o.updated_at, desc: o.id],
              limit: 30,
              select: %{id: o.id, folder: m.folder, uid: o.uid, category: o.error}
          )

        %{enabled: true, since: opts[:since], mailboxes: boxes, errors: errors}
    end
  end

  defp record_error(mailbox) do
    Logger.warning("Mailbox synchronization failed",
      mailbox_id: mailbox.id,
      category: :sync_failed
    )

    mailbox |> Ecto.Changeset.change(last_error: "sync_failed") |> Repo.update()
  end

  defp record_folder_error(opts, folder) do
    if mailbox = Repo.get_by(Mailbox, account: opts[:account], folder: folder),
      do: record_error(mailbox)
  rescue
    _ -> :ok
  end
end
