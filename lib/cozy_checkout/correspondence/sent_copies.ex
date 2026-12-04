defmodule CozyCheckout.Correspondence.SentCopies do
  @moduledoc "Independent filing of accepted replies; never sends or retries SMTP."
  import Ecto.Query
  alias CozyCheckout.Repo
  alias CozyCheckout.Correspondence.{Config, Drafts, MIME, Outgoing, Threading}
  alias CozyCheckout.Workers.{ReplySentCopyWorker, MailboxSyncWorker}

  def mode do
    if Keyword.get(Application.get_env(:cozy_checkout, :mailbox_sent_copy, []), :mode, "imap") ==
         "imap", do: "imap", else: "server"
  end

  def attributes do
    opts = Application.get_env(:cozy_checkout, :mailbox_sync, [])
    %{sent_copy_mode: mode(), sent_copy_host: opts[:host], sent_copy_folder: opts[:sent]}
  end

  def adapter,
    do: Application.get_env(:cozy_checkout, :sent_copy_adapter, CozyCheckout.Correspondence.IMAP)

  # Filing does not depend on the import cursor, history cutoff or import being enabled.
  def config do
    opts = Application.get_env(:cozy_checkout, :mailbox_sync, [])

    if Enum.all?(
         [:host, :username, :password, :account, :sent],
         &(is_binary(opts[&1]) and String.trim(opts[&1]) != "")
       ) and
         is_integer(opts[:port]) and opts[:port] in 1..65535 and opts[:sent] != opts[:inbox] do
      {:ok, opts}
    else
      {:error, :sent_copy_not_configured}
    end
  end

  def enqueue!(%Outgoing{} = outgoing) do
    if outgoing.state == "accepted" and is_nil(outgoing.deleted_sent_message_id) and
         outgoing.sent_copy_mode == "imap" and
         is_nil(outgoing.copy_seen_at) and outgoing.sent_copy_state == "pending" do
      job(outgoing) |> Oban.insert!()
    end

    outgoing
  end

  # Called after the SMTP result transaction committed. A queue outage cannot
  # roll back known SMTP acceptance; the reconciler repairs the pending copy job.
  def schedule_after_accept({:ok, %Outgoing{state: "accepted"} = outgoing} = result) do
    try do
      enqueue!(outgoing)
    rescue
      _ -> :deferred
    catch
      _, _ -> :deferred
    end

    result
  end

  def schedule_after_accept(result), do: result

  defp job(outgoing),
    do:
      ReplySentCopyWorker.new(%{outbox_id: outgoing.id, copy_attempt: outgoing.sent_copy_attempt})

  # :verify never clears the uncertainty flag and can never issue APPEND.
  # :save is an explicit write/retry, also available for pre-migration accepted replies.
  def request(id, scope, action) when action in [:save, :verify] do
    Repo.transact(fn ->
      Threading.lock!()
      outgoing = Repo.one(from o in Outgoing, where: o.id == ^id, lock: "FOR UPDATE")

      cond do
        is_nil(outgoing) ->
          {:error, :unavailable}

        not is_nil(outgoing.deleted_sent_message_id) or outgoing.state != "accepted" or
            not visible?(outgoing, scope) ->
          {:error, :unavailable}

        outgoing.copy_seen_at || outgoing.sent_copy_state == "stored" ->
          {:ok, outgoing}

        outgoing.sent_copy_state in ["checking", "appending"] ->
          {:ok, outgoing}

        action == :save and outgoing.sent_copy_uncertain and not settled?(outgoing) ->
          {:error, :sent_copy_settling}

        true ->
          with {:ok, opts} <- config(),
               true <- opts[:account] == outgoing.account,
               true <- not outgoing.sent_copy_uncertain or same_destination?(outgoing, opts) do
            outgoing =
              outgoing
              |> Ecto.Changeset.change(
                sent_copy_mode: "imap",
                sent_copy_state: "pending",
                sent_copy_attempt: outgoing.sent_copy_attempt + 1,
                sent_copy_uncertain:
                  action == :verify or (outgoing.sent_copy_uncertain and action != :save),
                sent_copy_host: opts[:host],
                sent_copy_folder: opts[:sent],
                sent_copy_error: nil,
                sent_copy_started_at: nil,
                sent_copy_append_at:
                  if(action == :save, do: nil, else: outgoing.sent_copy_append_at)
              )
              |> Repo.update!()

            enqueue!(outgoing)
            {:ok, outgoing}
          else
            false -> {:error, :sent_copy_destination_changed}
            error -> error
          end
      end
    end)
  end

  defp visible?(outgoing, scope) do
    CozyCheckout.Correspondence.Outbox.visible?(outgoing, scope) or
      (not is_nil(outgoing.sent_message_id) and
         Repo.exists?(Drafts.source_query(outgoing.sent_message_id, scope)))
  end

  def settled?(outgoing),
    do:
      outgoing.sent_copy_append_at &&
        DateTime.diff(DateTime.utc_now(), outgoing.sent_copy_append_at) >= 300

  def claim(id, attempt) do
    Repo.transact(fn ->
      outgoing = Repo.one(from o in Outgoing, where: o.id == ^id, lock: "FOR UPDATE")

      if outgoing && is_nil(outgoing.deleted_sent_message_id) && outgoing.state == "accepted" &&
           outgoing.sent_copy_mode == "imap" &&
           is_nil(outgoing.copy_seen_at) && outgoing.sent_copy_attempt == attempt &&
           outgoing.sent_copy_state in ["pending", "unknown"] do
        with {:ok, opts} <- config(), true <- same_destination?(outgoing, opts) do
          outgoing =
            outgoing
            |> Ecto.Changeset.change(
              sent_copy_state: "checking",
              sent_copy_started_at: DateTime.utc_now(),
              sent_copy_host: opts[:host],
              sent_copy_folder: opts[:sent]
            )
            |> Repo.update!()

          {:ok, {outgoing, opts}}
        else
          false -> config_failure(outgoing, "sent_copy_destination_changed")
          {:error, category} -> config_failure(outgoing, Atom.to_string(category))
        end
      else
        {:ok, :skip}
      end
    end)
  end

  defp same_destination?(outgoing, opts) do
    outgoing.account == opts[:account] and outgoing.sent_copy_host in [nil, opts[:host]] and
      outgoing.sent_copy_folder in [nil, opts[:sent]]
  end

  defp config_failure(outgoing, category) do
    outgoing
    |> Ecto.Changeset.change(
      sent_copy_state: if(outgoing.sent_copy_uncertain, do: "unknown", else: "failed"),
      sent_copy_error: category,
      sent_copy_checked_at: DateTime.utc_now()
    )
    |> Repo.update!()

    {:ok, :skip}
  end

  # Persist possible remote side effects before any APPEND command is sent.
  def prepare_append(id, attempt) do
    Repo.transact(fn ->
      outgoing = Repo.one!(from o in Outgoing, where: o.id == ^id, lock: "FOR UPDATE")

      if outgoing.state == "accepted" and is_nil(outgoing.deleted_sent_message_id) and
           is_nil(outgoing.copy_seen_at) and
           outgoing.sent_copy_state == "checking" and
           outgoing.sent_copy_attempt == attempt and not outgoing.sent_copy_uncertain do
        outgoing
        |> Ecto.Changeset.change(
          sent_copy_state: "appending",
          sent_copy_uncertain: true,
          sent_copy_append_at: DateTime.utc_now()
        )
        |> Repo.update!()

        {:ok, :ready}
      else
        {:ok, :skip}
      end
    end)
  end

  def finish(id, attempt, result) do
    Repo.transact(fn ->
      Threading.lock!()
      outgoing = Repo.one!(from o in Outgoing, where: o.id == ^id, lock: "FOR UPDATE")

      if is_nil(outgoing.deleted_sent_message_id) and outgoing.sent_copy_attempt == attempt and
           is_nil(outgoing.copy_seen_at) and
           outgoing.sent_copy_state in ["checking", "appending"] do
        now = DateTime.utc_now()

        case result do
          {:found, entry, validity} ->
            {:ok, attrs} = MIME.decode(entry.raw, "outgoing", entry.internal_date)
            # The transport's search is only a hint; revalidate again before recording proof.
            if attrs.message_id_header == outgoing.message_id_header and
                 attrs.content_fingerprint == outgoing.content_fingerprint do
              CozyCheckout.Correspondence.Sync.persist_message!(attrs)
              saved!(Repo.get!(Outgoing, id), %{uid_validity: validity, uid: entry.uid}, now)
            else
              failed!(outgoing, "sent_copy_conflict", now)
            end

          {:ok, receipt} ->
            saved!(outgoing, receipt, now)

          {:error, category} ->
            failed!(outgoing, to_string(category), now)

          {:unknown, category} ->
            outgoing
            |> Ecto.Changeset.change(
              sent_copy_state: "unknown",
              sent_copy_uncertain: true,
              sent_copy_error: to_string(category),
              sent_copy_checked_at: now
            )
            |> Repo.update!()

          :absent ->
            failed!(outgoing, "sent_copy_absent", now)

          _ ->
            failed!(outgoing, "sent_copy_interrupted", now)
        end
      end

      {:ok, :done}
    end)
  end

  defp failed!(outgoing, category, now) do
    # An interrupted APPEND cannot be made safe to repeat by a failed verification.
    uncertain = outgoing.sent_copy_uncertain and outgoing.sent_copy_state != "appending"

    uncertain =
      if category in ["sent_copy_append_rejected"],
        do: false,
        else: uncertain or outgoing.sent_copy_state == "appending"

    outgoing
    |> Ecto.Changeset.change(
      sent_copy_state: if(uncertain, do: "unknown", else: "failed"),
      sent_copy_uncertain: uncertain,
      sent_copy_error: category,
      sent_copy_checked_at: now
    )
    |> Repo.update!()
  end

  defp saved!(outgoing, receipt, now) do
    outgoing =
      outgoing
      |> Ecto.Changeset.change(
        sent_copy_state: "stored",
        sent_copy_uncertain: false,
        sent_copy_saved_at: outgoing.sent_copy_saved_at || now,
        sent_copy_error: nil,
        sent_copy_checked_at: now,
        sent_copy_uid_validity: receipt.uid_validity,
        sent_copy_uid: receipt.uid
      )
      |> Repo.update!()

    # Import remains the existing read-only, cursor-based operation. No direct cursor advance.
    case Config.get() do
      {:ok, opts} ->
        if opts[:account] == outgoing.account and opts[:sent] == outgoing.sent_copy_folder do
          MailboxSyncWorker.new(%{account: outgoing.account, folder: outgoing.sent_copy_folder})
          |> Oban.insert!()
        end

      _ ->
        :ok
    end

    outgoing
  end

  def reconcile! do
    stale = DateTime.add(DateTime.utc_now(), -300, :second)

    Repo.update_all(
      from(o in Outgoing,
        where: o.sent_copy_state in ["checking", "appending"] and o.sent_copy_started_at < ^stale,
        update: [
          set: [
            sent_copy_state:
              fragment("CASE WHEN ? THEN 'unknown' ELSE 'pending' END", o.sent_copy_uncertain),
            sent_copy_error: "sent_copy_interrupted",
            sent_copy_checked_at: ^DateTime.utc_now(),
            updated_at: ^DateTime.utc_now()
          ]
        ]
      ),
      []
    )

    queued =
      Repo.all(
        from o in Outgoing,
          as: :outgoing,
          where:
            o.state == "accepted" and is_nil(o.deleted_sent_message_id) and
              o.sent_copy_mode == "imap" and is_nil(o.copy_seen_at) and
              (o.sent_copy_state == "pending" or
                 (o.sent_copy_state == "unknown" and o.sent_copy_checked_at < ^stale)) and
              not exists(
                from j in Oban.Job,
                  where:
                    j.worker == "CozyCheckout.Workers.ReplySentCopyWorker" and
                      j.state in ["available", "scheduled", "executing", "retryable"] and
                      fragment("?->>'outbox_id'", j.args) ==
                        fragment("?::text", parent_as(:outgoing).id) and
                      fragment("?->>'copy_attempt'", j.args) ==
                        fragment("?::text", parent_as(:outgoing).sent_copy_attempt)
              ),
          order_by: o.inserted_at,
          limit: 20,
          select: %{outbox_id: o.id, copy_attempt: o.sent_copy_attempt}
      )

    queued |> Enum.map(&ReplySentCopyWorker.new/1) |> Oban.insert_all()
    :ok
  end

  def error_label("sent_copy_not_configured"),
    do: "Zkontrolujte IMAP připojení a složku Odeslaná pošta."

  def error_label("sent_copy_destination_changed"), do: "Změnil se účet nebo cílová složka."
  def error_label("sent_copy_append_rejected"), do: "Server zápis kopie odmítl."
  def error_label("sent_copy_conflict"), do: "Na serveru je jiný obsah se stejným Message-ID."
  def error_label("sent_copy_absent"), do: "Kopie zatím nebyla nalezena."
  def error_label(_), do: "Ověřte kopii před dalším uložením."

  def label(%{deleted_sent_message_id: id}) when not is_nil(id), do: "Zpráva smazána z pošty"

  def label(%{copy_seen_at: seen}) when not is_nil(seen), do: "Kopie ověřena"
  def label(%{sent_copy_state: "stored"}), do: "Kopie uložena na server"
  def label(%{sent_copy_state: "failed"}), do: "Kopii se nepodařilo uložit"
  def label(%{sent_copy_state: "unknown"}), do: "Uložení kopie nejasné"
  def label(%{sent_copy_mode: "imap"}), do: "Ukládání kopie"
  def label(_), do: "Čeká na import kopie"
end
