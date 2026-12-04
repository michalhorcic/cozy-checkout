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

  # Explicit, keyset-paginated backfill. Scheduling is batched, not one SQL read per error.
  def enqueue_large_message_backfill(after_id \\ nil) do
    with {:ok, opts} <- Config.get() do
      folders = Enum.map(Config.folders(opts), &elem(&1, 0))

      query =
        from o in Occurrence,
          join: box in Mailbox,
          on: box.id == o.mailbox_id,
          where:
            o.error == "message_too_large" and not o.error_hidden and
              box.account == ^opts[:account] and box.folder in ^folders,
          order_by: o.id,
          limit: 100,
          select: %{id: o.id, folder: box.folder}

      query = if after_id, do: where(query, [o], o.id > ^after_id), else: query
      candidates = Repo.all(query)

      jobs =
        Enum.map(candidates, fn candidate ->
          CozyCheckout.Workers.MailboxSyncWorker.new(%{
            account: opts[:account],
            folder: candidate.folder,
            retry_id: candidate.id
          })
        end)

      Oban.insert_all(jobs)

      {:ok,
       %{
         scheduled: length(candidates),
         next_after_id: if(length(candidates) == 100, do: List.last(candidates).id)
       }}
    end
  end

  def enqueue_header_backfill do
    case Config.get() do
      {:ok, opts} ->
        Enum.each(Config.folders(opts), fn {folder, _} ->
          CozyCheckout.Workers.MailboxSyncWorker.new(%{
            account: opts[:account],
            folder: folder,
            backfill_headers: true
          })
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
                case retry_id do
                  :backfill_headers -> backfill_headers(client, mailbox, opts, direction)
                  nil -> import_batch(client, mailbox, opts, direction)
                  id -> retry_occurrence(client, mailbox, id, opts, direction)
                end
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
      {:error, reason} ->
        record_error(mailbox, reason)
        {:error, :mailbox_sync_failed}

      other ->
        other
    end
  rescue
    error ->
      # Exception messages and stack arguments can contain mail content or credentials.
      record_folder_error(opts, folder, :sync_exception,
        exception: inspect(error.__struct__),
        location: safe_location(__STACKTRACE__)
      )

      {:error, :mailbox_sync_failed}
  catch
    :exit, _ ->
      record_folder_error(opts, folder, :sync_exit)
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
      persist_entries!(batch.entries, mailbox, client.uid_validity, direction, opts)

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

      Logger.info(
        "Mailbox batch stored mailbox_id=#{mailbox.id} found=#{length(batch.entries)} cursor=#{batch.through} more=#{batch.more}"
      )

      {:ok, if(batch.more, do: :more, else: :done)}
    end
  end

  defp persist_entry!(entry, mailbox, validity, direction, opts),
    do: persist_entries!([entry], mailbox, validity, direction, opts)

  defp persist_entries!(entries, mailbox, validity, direction, opts) do
    CozyCheckout.Correspondence.Threading.lock!()

    decoded =
      Enum.map(entries, fn entry ->
        result =
          case entry do
            %{raw: raw, internal_date: date} -> MIME.decode(raw, direction, date)
            _ -> nil
          end

        {entry, result}
      end)

    fingerprints = for {_, {:ok, attrs}} <- decoded, do: attrs.content_fingerprint
    deleted = CozyCheckout.Correspondence.Deletions.suppressed(fingerprints)

    Enum.each(decoded, fn {entry, result} ->
      persist_decoded_entry!(entry, result, deleted, mailbox, validity, opts)
    end)
  end

  defp persist_decoded_entry!(%{uid: uid} = entry, decoded, deleted, mailbox, validity, opts) do
    previous = Repo.get_by(Occurrence, mailbox_id: mailbox.id, uid_validity: validity, uid: uid)
    occurrence = previous || %Occurrence{mailbox_id: mailbox.id, uid_validity: validity, uid: uid}

    # Once successfully imported, an occurrence is immutable, including after a manual reassignment.
    if is_nil(previous) or is_nil(previous.message_id) do
      attrs =
        case entry do
          %{error: error} when error in ["message_too_large", "message_unavailable"] ->
            %{error: error, message_id: nil}
            |> Map.merge(Map.take(entry, [:error_sender, :error_subject]))

          %{raw: raw, internal_date: date} ->
            case decoded do
              {:ok, attrs} ->
                if deletion = deleted[attrs.content_fingerprint] do
                  CozyCheckout.Correspondence.Deletions.track_import!(
                    deletion,
                    mailbox,
                    validity,
                    uid
                  )

                  %{
                    message_id: nil,
                    error: "deleted_locally",
                    error_hidden: true,
                    error_sender: nil,
                    error_subject: nil
                  }
                else
                  %{
                    message_id: persist_message!(Map.put(attrs, :mailbox_received_at, date)),
                    error: nil,
                    error_sender: nil,
                    error_subject: nil
                  }
                end

              {:error, category} ->
                %{message_id: nil, error: category} |> Map.merge(MIME.error_headers(raw))
            end
        end

      if attrs[:error] == "deleted_locally" do
        if previous, do: Repo.delete!(previous)
      else
        attrs =
          if attrs[:error] != occurrence.error or is_nil(attrs[:error]),
            do: Map.put(attrs, :error_hidden, false),
            else: attrs

        saved = occurrence |> Ecto.Changeset.change(attrs) |> Repo.insert_or_update!(log: false)

        case decoded do
          {:ok, manifest_attrs} when not is_nil(saved.message_id) ->
            CozyCheckout.Correspondence.Attachments.persist_manifest!(
              saved,
              manifest_attrs.attachments,
              CozyCheckout.Correspondence.ManagedObjects.identity(opts)
            )

          _ ->
            :ok
        end
      end
    end

    :ok
  end

  @doc false
  def persist_message!(attrs, import_source \\ :imap) do
    CozyCheckout.Correspondence.Threading.lock!()
    outgoing = CozyCheckout.Correspondence.Outbox.matching_import(attrs)
    cs = Message.changeset(%Message{}, attrs)
    if not cs.valid?, do: raise(ArgumentError, "invalid decoded message")
    message = Ecto.Changeset.apply_changes(cs)
    now = DateTime.utc_now()

    row =
      message
      |> Map.from_struct()
      |> Map.take(Message.__schema__(:fields))
      |> Map.merge(%{
        id: Ecto.UUID.generate(),
        inserted_at: now,
        updated_at: now,
        message_id_header: attrs.message_id_header,
        content_fingerprint: attrs.content_fingerprint,
        html_body: if(outgoing, do: outgoing.html_body)
      })

    row =
      if outgoing && outgoing.source_message_id do
        conversation_id =
          Repo.one!(
            from m in Message,
              where: m.id == ^outgoing.source_message_id,
              select: m.conversation_id
          )

        Map.put(row, :conversation_id, conversation_id)
      else
        row
      end

    # Only the exact Message-ID + MIME fingerprint match may supply trusted HTML.
    # Update it in the existing upsert; an unverified import must never erase it.
    on_conflict = if outgoing && outgoing.html_body, do: {:replace, [:html_body]}, else: :nothing

    Repo.insert_all(Message, [row],
      on_conflict: on_conflict,
      conflict_target: [:content_fingerprint],
      log: false
    )

    id =
      Repo.one!(
        from m in Message,
          where: m.content_fingerprint == ^attrs.content_fingerprint,
          select: m.id
      )

    CozyCheckout.Correspondence.Threading.attach!(id, attrs)
    if outgoing, do: CozyCheckout.Correspondence.Outbox.link_message!(outgoing, id, import_source)
    id
  end

  defp backfill_headers(client, mailbox, opts, direction) do
    # Only current UIDVALIDITY occurrences can be fetched safely. Never rescan
    # arbitrary old UIDs, and never replace content or manual decisions.
    candidates =
      Repo.all(
        from o in Occurrence,
          join: m in Message,
          on: m.id == o.message_id,
          where:
            o.mailbox_id == ^mailbox.id and o.uid_validity == ^client.uid_validity and
              (not m.thread_headers_loaded or is_nil(m.reply_to)) and
              is_nil(m.thread_headers_error),
          group_by: [m.id, m.content_fingerprint],
          order_by: [asc: m.id],
          limit: 20,
          select: %{id: m.id, fingerprint: m.content_fingerprint, uid: min(o.uid)}
      )

    results =
      Enum.map(candidates, fn candidate ->
        result =
          with {:ok, %{raw: raw, internal_date: date}} <-
                 Config.adapter().fetch(client, candidate.uid, opts[:max_bytes]),
               {:ok, attrs} <- MIME.decode(raw, direction, date),
               true <- attrs.content_fingerprint == candidate.fingerprint do
            {:ok,
             Map.take(attrs, [
               :reply_to,
               :to_recipients,
               :cc_recipients,
               :normalized_message_id,
               :in_reply_to,
               :reference_ids,
               :thread_headers_loaded
             ])}
          else
            false -> "content_changed"
            _ -> "message_unavailable_or_invalid"
          end

        {candidate, result}
      end)

    # Fetch first, then take the graph lock before touching any message rows.
    # This keeps lock ordering identical to normal import and manual repairs.
    CozyCheckout.Correspondence.Threading.lock!()

    Enum.each(results, fn
      {candidate, {:ok, attrs}} ->
        CozyCheckout.Correspondence.Threading.attach!(candidate.id, attrs)

      {candidate, error} ->
        Repo.update_all(
          from(m in Message,
            where: m.id == ^candidate.id and (not m.thread_headers_loaded or is_nil(m.reply_to))
          ),
          set: [thread_headers_error: error, updated_at: DateTime.utc_now()]
        )
    end)

    {:ok, :done}
  end

  def retry_header_backfill do
    Repo.update_all(from(m in Message, where: not m.thread_headers_loaded or is_nil(m.reply_to)),
      set: [thread_headers_error: nil]
    )

    enqueue_header_backfill()
  end

  defp retry_occurrence(client, mailbox, id, opts, direction) do
    occurrence = Repo.get_by!(Occurrence, id: id, mailbox_id: mailbox.id)

    if occurrence.uid_validity != client.uid_validity do
      {:error, :uid_validity_changed}
    else
      with {:ok, entry} <- Config.adapter().fetch(client, occurrence.uid, opts[:max_bytes]) do
        persist_entry!(entry, mailbox, client.uid_validity, direction, opts)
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
      occurrence |> Ecto.Changeset.change(error_hidden: false) |> Repo.update!()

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

  def set_errors_hidden(ids, hidden) when is_boolean(hidden) do
    with {:ok, opts} <- Config.get() do
      folders = Enum.map(Config.folders(opts), &elem(&1, 0))

      query =
        from o in Occurrence,
          join: m in Mailbox,
          on: o.mailbox_id == m.id,
          where: m.account == ^opts[:account] and m.folder in ^folders and not is_nil(o.error)

      query = if ids == :all, do: query, else: from(o in query, where: o.id in ^ids)
      {count, _} = Repo.update_all(query, set: [error_hidden: hidden])
      {:ok, count}
    end
  end

  def status(show_hidden \\ false) do
    case Config.get() do
      :disabled ->
        %{enabled: false, since: nil, mailboxes: [], errors: [], hidden_error_count: 0}

      {:ok, opts} ->
        folders = Enum.map(Config.folders(opts), &elem(&1, 0))

        counts =
          from o in Occurrence,
            join: m in Mailbox,
            on: o.mailbox_id == m.id,
            where: m.account == ^opts[:account] and m.folder in ^folders,
            group_by: o.mailbox_id,
            select: %{
              mailbox_id: o.mailbox_id,
              imported: count(o.message_id, :distinct),
              errors: filter(count(o.id), not is_nil(o.error)),
              hidden_errors: filter(count(o.id), not is_nil(o.error) and o.error_hidden)
            }

        jobs =
          from j in Oban.Job,
            where:
              j.queue == "mailbox_sync" and
                j.state in [
                  "available",
                  "scheduled",
                  "executing",
                  "retryable",
                  "discarded",
                  "cancelled"
                ] and
                j.worker == "CozyCheckout.Workers.MailboxSyncWorker" and
                fragment("?->>'account'", j.args) == ^opts[:account] and
                fragment("?->>'folder'", j.args) in ^folders,
            group_by: fragment("?->>'folder'", j.args),
            select: %{
              folder: fragment("?->>'folder'", j.args),
              running: filter(count(j.id), j.state == "executing"),
              queued: filter(count(j.id), j.state in ["available", "scheduled"]),
              retrying: filter(count(j.id), j.state == "retryable"),
              next_at:
                filter(min(j.scheduled_at), j.state in ["available", "scheduled", "retryable"]),
              failed_at: filter(max(j.attempted_at), j.state in ["discarded", "cancelled"])
            }

        # All folder counts and job states are joined at once, never fetched per row.
        boxes =
          Repo.all(
            from m in Mailbox,
              left_join: c in subquery(counts),
              on: c.mailbox_id == m.id,
              where: m.account == ^opts[:account] and m.folder in ^folders,
              select_merge: %{
                imported_count: coalesce(c.imported, 0),
                error_count: coalesce(c.errors, 0),
                hidden_error_count: coalesce(c.hidden_errors, 0)
              }
          )

        # Jobs may already be queued before the worker creates the local mailbox row.
        job_states = Repo.all(jobs) |> Map.new(&{&1.folder, &1})

        boxes =
          Enum.map(Config.folders(opts), fn {folder, _} ->
            mailbox = Enum.find(boxes, &(&1.folder == folder)) || %Mailbox{folder: folder}
            mailbox = with_job_state(mailbox, job_states[folder])
            %{mailbox | activity: activity(mailbox, opts[:since])}
          end)

        ids = Enum.map(boxes, & &1.id) |> Enum.reject(&is_nil/1)

        errors =
          Repo.all(
            from o in Occurrence,
              join: m in Mailbox,
              on: o.mailbox_id == m.id,
              where:
                o.mailbox_id in ^ids and not is_nil(o.error) and o.error_hidden == ^show_hidden,
              order_by: [desc: o.updated_at, desc: o.id],
              limit: 30,
              select: %{
                id: o.id,
                folder: m.folder,
                uid: o.uid,
                category: o.error,
                sender: o.error_sender,
                subject: o.error_subject
              }
          )

        %{
          enabled: true,
          since: opts[:since],
          mailboxes: boxes,
          errors: errors,
          hidden_error_count: Enum.sum(Enum.map(boxes, & &1.hidden_error_count))
        }
    end
  end

  defp with_job_state(mailbox, nil), do: mailbox

  defp with_job_state(mailbox, jobs) do
    %{
      mailbox
      | running_count: jobs.running,
        queued_count: jobs.queued,
        retry_count: jobs.retrying,
        next_attempt_at: jobs.next_at,
        last_failed_at: jobs.failed_at
    }
  end

  defp activity(mailbox, since) do
    cond do
      mailbox.running_count > 0 ->
        :running

      mailbox.retry_count > 0 ->
        :retrying

      mailbox.queued_count > 0 ->
        :queued

      mailbox.last_error != nil ->
        :failed

      mailbox.last_failed_at != nil and
          (mailbox.last_success_at == nil or
             DateTime.compare(mailbox.last_failed_at, mailbox.last_success_at) == :gt) ->
        :failed

      mailbox.caught_up and mailbox.import_since == since ->
        :complete

      mailbox.id == nil ->
        :not_started

      true ->
        :waiting
    end
  end

  @error_categories ~w(imap_dns_failed imap_connection_refused imap_connect_timeout imap_tls_failed imap_connect_failed imap_greeting_failed imap_login_failed imap_examine_failed imap_invalid_mailbox imap_open_failed imap_command_failed imap_io_failed imap_response_too_large imap_literal_too_large imap_invalid_search uid_validity_changed sync_exception sync_exit)a

  defp record_error(mailbox, reason, details \\ []) do
    category = if reason in @error_categories, do: Atom.to_string(reason), else: "sync_failed"
    # Put safe diagnostics in the message: production console formats may omit metadata.
    suffix = Enum.map_join(details, " ", fn {key, value} -> "#{key}=#{value}" end)

    Logger.warning(
      "Mailbox synchronization failed category=#{category} mailbox_id=#{mailbox.id} #{suffix}"
    )

    mailbox |> Ecto.Changeset.change(last_error: category) |> Repo.update()
  end

  defp record_folder_error(opts, folder, category, details \\ []) do
    if mailbox = Repo.get_by(Mailbox, account: opts[:account], folder: folder),
      do: record_error(mailbox, category, details)
  rescue
    _ -> :ok
  end

  defp safe_location(stacktrace) do
    case Enum.find(stacktrace, fn {module, _, _, _} ->
           module |> Atom.to_string() |> String.starts_with?("Elixir.CozyCheckout.")
         end) do
      {module, function, args_or_arity, info} ->
        arity = if is_list(args_or_arity), do: length(args_or_arity), else: args_or_arity
        "#{inspect(module)}.#{function}/#{arity}:#{Keyword.get(info, :line, 0)}"

      _ ->
        "external"
    end
  end
end
