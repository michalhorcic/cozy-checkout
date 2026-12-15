defmodule CozyCheckout.Correspondence.Outbox do
  @moduledoc "Immutable replies and a single durable gate before every SMTP attempt."
  import Ecto.Query
  alias CozyCheckout.Repo

  alias CozyCheckout.Correspondence.{
    Assignment,
    Draft,
    Drafts,
    Message,
    MIME,
    Outgoing,
    ReplyConfig,
    ReplyContent,
    Threading,
    SentCopies
  }

  alias CozyCheckout.Workers.ReplySendWorker

  def enqueue(%Draft{} = expected, scope, attrs) do
    current = Repo.get(Draft, expected.id)
    existing = Repo.get_by(Outgoing, draft_id: expected.id)

    cond do
      is_nil(current) or not Drafts.accessible?(current, scope) ->
        {:error, :unavailable}

      existing ->
        {:ok, existing}

      current.lock_version != expected.lock_version ->
        {:error, :stale_draft}

      CozyCheckout.Correspondence.Attachments.list_draft(expected.id) == [] ->
        enqueue_text(expected, scope, attrs)

      true ->
        enqueue_attachments(expected, scope, attrs)
    end
  end

  defp enqueue_attachments(expected, scope, attrs) do
    alias CozyCheckout.Correspondence.{Attachments, AttachmentMIME, ManagedObjects, IMAPObject}
    # All payload I/O happens before acquiring any database transaction/graph lock.
    source = if expected.message_id, do: Repo.one(Drafts.source_query(expected.message_id, scope))

    with true <- Drafts.accessible?(expected, scope),
         {:ok, config} <- configured(),
         {:ok, opts} <- ManagedObjects.config(),
         true <- config[:account] == opts[:account],
         attachments <- Attachments.list_draft(expected.id),
         true <-
           length(attachments) <= AttachmentMIME.max_count() and
             Enum.sum(Enum.map(attachments, & &1.size)) <= AttachmentMIME.max_bytes(),
         {:ok, files} <- read_files(attachments),
         {:ok, content} <- build_snapshot(expected, attrs, source, config[:from], files, opts),
         {:ok, object} <- ManagedObjects.store(content.raw, "outgoing") do
      Repo.transact(fn ->
        Threading.lock!()
        lock_source(expected.message_id)
        draft = Repo.one(from d in Draft, where: d.id == ^expected.id, lock: "FOR UPDATE")
        object = Repo.one!(from o in IMAPObject, where: o.id == ^object.id, lock: "FOR UPDATE")
        existing = Repo.get_by(Outgoing, draft_id: expected.id)

        cond do
          is_nil(draft) or not Drafts.accessible?(draft, scope) ->
            {:error, :unavailable}

          existing ->
            {:ok, existing}

          object.state != "ready" ->
            {:error, :attachment_unavailable}

          draft.lock_version != expected.lock_version ->
            {:error, :stale_draft}

          true ->
            with {:ok, _} <-
                   draft
                   |> Draft.changeset(attrs)
                   |> Ecto.Changeset.optimistic_lock(:lock_version)
                   |> Repo.update() do
              ManagedObjects.retain!(object)

              insert_outgoing!(
                draft,
                source,
                config,
                Map.merge(content, %{raw: nil, imap_object_id: object.id})
              )
            end
        end
      end)
    else
      false -> {:error, :attachment_limit}
      error -> error
    end
  end

  defp build_snapshot(draft, attrs, source, from, files, opts) do
    namespace =
      if opts[:attachments_storage] == "imap",
        do: nil,
        else: {:local, opts[:attachments_spool_dir]}

    with {:ok, content} <-
           ReplyContent.build(draft, attrs, source, from, files, DateTime.utc_now(), namespace) do
      # An interrupted preparation keeps its original Date and deterministic boundaries.
      case Repo.get_by(CozyCheckout.Correspondence.IMAPObject,
             message_id_header: content.message_id_header
           ) do
        nil ->
          {:ok, content}

        object ->
          ReplyContent.build(draft, attrs, source, from, files, object.mime_date, namespace)
      end
    end
  end

  defp read_files(attachments) do
    Enum.reduce_while(attachments, {:ok, []}, fn attachment, {:ok, acc} ->
      case CozyCheckout.Correspondence.Attachments.read(attachment) do
        {:ok, bytes} ->
          if byte_size(bytes) == attachment.size and
               CozyCheckout.Correspondence.AttachmentMIME.hash(bytes) == attachment.sha256,
             do:
               {:cont,
                {:ok,
                 acc ++
                   [%{filename: attachment.filename, sha256: attachment.sha256, bytes: bytes}]}},
             else: {:halt, {:error, :attachment_unavailable}}

        _ ->
          {:halt, {:error, :attachment_unavailable}}
      end
    end)
  end

  defp enqueue_text(%Draft{} = expected, scope, attrs) do
    Repo.transact(fn ->
      Threading.lock!()
      lock_source(expected.message_id)

      source =
        if expected.message_id, do: Repo.one(Drafts.source_query(expected.message_id, scope))

      draft = Repo.one(from d in Draft, where: d.id == ^expected.id, lock: "FOR UPDATE")
      existing = if draft, do: Repo.get_by(Outgoing, draft_id: draft.id)

      cond do
        is_nil(draft) or not Drafts.accessible?(draft, scope) -> {:error, :unavailable}
        existing -> {:ok, existing}
        draft.lock_version != expected.lock_version -> {:error, :stale_draft}
        true -> freeze(draft, attrs, source)
      end
    end)
  end

  defp freeze(draft, attrs, source) do
    with {:ok, config} <- configured(),
         {:ok, content} <- ReplyContent.build(draft, attrs, source, config[:from]),
         {:ok, _draft} <-
           draft
           |> Draft.changeset(attrs)
           |> Ecto.Changeset.optimistic_lock(:lock_version)
           |> Repo.update() do
      insert_outgoing!(draft, source, config, content)
    else
      :disabled -> {:error, :not_configured}
      error -> error
    end
  end

  defp insert_outgoing!(draft, source, config, content) do
    booking_id =
      if source,
        do:
          Repo.one(from a in Assignment, where: a.message_id == ^source.id, select: a.booking_id),
        else: draft.booking_id

    outgoing =
      struct!(
        Outgoing,
        Map.merge(Map.merge(content, SentCopies.attributes()), %{
          draft_id: draft.id,
          source_message_id: source && source.id,
          booking_id: booking_id,
          account: config[:account]
        })
      )
      |> Outgoing.persistence_changeset()
      |> Repo.insert!(log: false)

    %{outbox_id: outgoing.id, attempt: outgoing.attempt}
    |> ReplySendWorker.new()
    |> Oban.insert!()

    {:ok, outgoing}
  end

  defp configured do
    case ReplyConfig.get() do
      {:ok, _} = config -> config
      :disabled -> {:error, :not_configured}
    end
  end

  defp lock_source(nil), do: nil

  defp lock_source(id),
    do: Repo.one(from m in Message, where: m.id == ^id, select: m.id, lock: "FOR UPDATE")

  def frozen?(id), do: Repo.exists?(from o in Outgoing, where: o.draft_id == ^id)

  def pending?(id),
    do:
      Repo.exists?(
        from o in Outgoing,
          where: o.draft_id == ^id and o.state in ["queued", "sending", "unknown"]
      )

  def visible?(%Outgoing{deleted_source_message_id: id, sent_message_id: sent}, scope)
      when not is_nil(id),
      do: not is_nil(sent) and Repo.exists?(Drafts.source_query(sent, scope))

  def visible?(%Outgoing{source_message_id: nil, booking_id: id}, scope),
    do:
      (scope == :all or id == Drafts.compose_scope(scope)) and
        Drafts.compose_available?(if(scope == :all, do: id, else: scope))

  def visible?(outgoing, scope),
    do: Repo.exists?(Drafts.source_query(outgoing.source_message_id, scope))

  def history("new", scope) do
    query =
      from o in Outgoing,
        where: is_nil(o.source_message_id) and is_nil(o.deleted_source_message_id)

    query =
      case Drafts.compose_scope(scope) do
        nil -> where(query, [o], is_nil(o.booking_id))
        id -> where(query, [o], o.booking_id == ^id)
      end

    if Drafts.compose_available?(scope), do: history_rows(query), else: []
  end

  def history(message_id, scope) do
    visible = Drafts.source_query(message_id, scope) |> exclude(:select) |> select([m], m.id)

    history_rows(
      from o in Outgoing,
        where: o.source_message_id in subquery(visible) or o.sent_message_id in subquery(visible)
    )
  end

  defp history_rows(query) do
    Repo.all(
      from o in query,
        order_by: [desc: o.inserted_at, desc: o.id],
        limit: 20,
        select:
          struct(o, [
            :id,
            :draft_id,
            :source_message_id,
            :deleted_source_message_id,
            :deleted_sent_message_id,
            :state,
            :attempt,
            :from_address,
            :to_addresses,
            :cc_addresses,
            :subject,
            :body,
            :html_body,
            :error_category,
            :copy_seen_at,
            :sent_copy_state,
            :sent_copy_mode,
            :sent_copy_error,
            :sent_copy_uncertain,
            :sent_copy_append_at,
            :sent_copy_saved_at,
            :result_source,
            :inserted_at,
            :started_at,
            :finished_at
          ]),
        select_merge: %{
          local_time: fragment("timezone('Europe/Prague', ? AT TIME ZONE 'UTC')", o.inserted_at)
        }
    )
  end

  def retry(id, scope) do
    Repo.transact(fn ->
      Threading.lock!()
      outgoing = Repo.one(from o in Outgoing, where: o.id == ^id, lock: "FOR UPDATE")
      if outgoing, do: lock_source(outgoing.source_message_id)

      cond do
        is_nil(outgoing) ->
          {:error, :unavailable}

        not visible?(outgoing, scope) ->
          {:error, :unavailable}

        outgoing.deleted_source_message_id || outgoing.deleted_sent_message_id ->
          {:error, :message_deleted}

        outgoing.state != "failed" ->
          {:error, :not_retryable}

        true ->
          with {:ok, config} <- configured(), true <- same_identity?(outgoing, config) do
            outgoing =
              outgoing
              |> Ecto.Changeset.change(
                state: "queued",
                attempt: outgoing.attempt + 1,
                started_at: nil,
                finished_at: nil,
                error_category: nil,
                result_source: nil
              )
              |> Repo.update!()

            %{outbox_id: id, attempt: outgoing.attempt} |> ReplySendWorker.new() |> Oban.insert!()
            CozyCheckout.Mail.DeliveryStatus.sync!(outgoing)
            {:ok, outgoing}
          else
            false -> {:error, :identity_changed}
            error -> error
          end
      end
    end)
  end

  def resolve(id, scope, decision) when decision in [:accepted, :not_sent] do
    Repo.transact(fn ->
      Threading.lock!()
      outgoing = Repo.one(from o in Outgoing, where: o.id == ^id, lock: "FOR UPDATE")
      if outgoing, do: lock_source(outgoing.source_message_id)

      cond do
        is_nil(outgoing) ->
          {:error, :unavailable}

        not visible?(outgoing, scope) ->
          {:error, :unavailable}

        outgoing.state != "unknown" ->
          {:error, :not_uncertain}

        decision == :accepted ->
          outgoing =
            outgoing
            |> Ecto.Changeset.change(
              state: "accepted",
              result_source: "manual_admin_pin",
              finished_at: DateTime.utc_now(),
              error_category: nil
            )
            |> Repo.update!()

          {:ok, outgoing |> materialize!() |> CozyCheckout.Mail.DeliveryStatus.sync!()}

        true ->
          outgoing
          |> Ecto.Changeset.change(
            state: "failed",
            result_source: "manual_admin_pin",
            error_category: "confirmed_not_sent"
          )
          |> Repo.update!()
          |> CozyCheckout.Mail.DeliveryStatus.sync!()
          |> then(&{:ok, &1})
      end
    end)
    |> SentCopies.schedule_after_accept()
  end

  def load_raw(%Outgoing{imap_object_id: nil, raw: raw}) when is_binary(raw), do: {:ok, raw}

  def load_raw(%Outgoing{imap_object_id: id}),
    do:
      CozyCheckout.Correspondence.ManagedObjects.read(
        Repo.get(CozyCheckout.Correspondence.IMAPObject, id)
      )

  def prepare_delivery(id, attempt) do
    case Repo.get(Outgoing, id) do
      %Outgoing{state: "queued", attempt: ^attempt} = outgoing ->
        case load_raw(outgoing) do
          {:ok, raw} ->
            {:ok, raw}

          _ ->
            Repo.update_all(
              from(o in Outgoing,
                where: o.id == ^id and o.state == "queued" and o.attempt == ^attempt
              ),
              set: [error_category: "attachment_unavailable", updated_at: DateTime.utc_now()]
            )

            {:error, :attachment_unavailable}
        end

      _ ->
        {:ok, :skip}
    end
  end

  # Claim is committed before SMTP. A second worker, a rescued job or a restart
  # can never take the network path while this row is already sending/terminal.
  def claim(id, attempt) do
    Repo.transact(fn ->
      outgoing = Repo.one(from o in Outgoing, where: o.id == ^id, lock: "FOR UPDATE")

      if outgoing && outgoing.state == "queued" && outgoing.attempt == attempt do
        case ReplyConfig.get() do
          {:ok, config} ->
            if same_identity?(outgoing, config) do
              outgoing =
                outgoing
                |> Ecto.Changeset.change(
                  state: "sending",
                  started_at: DateTime.utc_now(),
                  error_category: nil
                )
                |> Repo.update!()

              CozyCheckout.Mail.DeliveryStatus.sync!(outgoing)
              {:ok, {outgoing, config}}
            else
              fail_config(outgoing, "identity_changed")
            end

          :disabled ->
            fail_config(outgoing, "not_configured")
        end
      else
        {:ok, :skip}
      end
    end)
  end

  defp same_identity?(outgoing, config),
    do: outgoing.from_address == config[:from] and outgoing.account == config[:account]

  defp fail_config(outgoing, category) do
    outgoing
    |> Ecto.Changeset.change(
      state: "failed",
      error_category: category,
      finished_at: DateTime.utc_now()
    )
    |> Repo.update!()
    |> CozyCheckout.Mail.DeliveryStatus.sync!()

    {:ok, :skip}
  end

  def finish(id, attempt, result) do
    Repo.transact(fn ->
      Threading.lock!()
      outgoing = Repo.one!(from o in Outgoing, where: o.id == ^id, lock: "FOR UPDATE")

      if outgoing.attempt == attempt and outgoing.state in ["sending", "unknown"] do
        {state, category} =
          case result do
            :accepted -> {"accepted", nil}
            {:failed, category} -> {"failed", category}
            {:unknown, category} -> {"unknown", category}
            _ -> {"unknown", "transport_result_unknown"}
          end

        outgoing =
          outgoing
          |> Ecto.Changeset.change(
            state: state,
            error_category: category,
            result_source: "smtp",
            finished_at: DateTime.utc_now()
          )
          |> Repo.update!()

        outgoing = if(state == "accepted", do: materialize!(outgoing), else: outgoing)
        {:ok, CozyCheckout.Mail.DeliveryStatus.sync!(outgoing)}
      else
        {:ok, outgoing}
      end
    end)
    |> SentCopies.schedule_after_accept()
  end

  defp materialize!(outgoing) do
    attrs =
      if outgoing.imap_object_id do
        ReplyContent.restore_metadata(outgoing.decoded_metadata)
      else
        {:ok, attrs} = MIME.decode(outgoing.raw, "outgoing", outgoing.inserted_at)
        attrs
      end

    message_id = CozyCheckout.Correspondence.Sync.persist_message!(attrs, :local_reply)

    if outgoing.imap_object_id,
      do:
        CozyCheckout.Correspondence.Attachments.materialize!(message_id, outgoing.imap_object_id)

    Repo.get!(Outgoing, outgoing.id)
  end

  # Called only by the importer under the shared graph lock. Matching both
  # Message-ID and the original decoded fingerprint preserves collisions.
  @doc false
  def matching_import(%{direction: "outgoing", message_id_header: header} = attrs)
      when is_binary(header) do
    Repo.one(
      from o in Outgoing,
        where:
          o.message_id_header == ^attrs.message_id_header and
            o.content_fingerprint == ^attrs.content_fingerprint and
            (o.state != "queued" or o.attempt > 1),
        lock: "FOR UPDATE"
    )
  end

  def matching_import(_), do: nil

  @doc false
  def link_message!(outgoing, message_id, source) do
    now = DateTime.utc_now()

    changes = [sent_message_id: message_id]

    changes =
      if source == :imap,
        do:
          changes ++
            [
              state: "accepted",
              copy_seen_at: now,
              sent_copy_state: "stored",
              sent_copy_uncertain: false,
              sent_copy_saved_at: outgoing.sent_copy_saved_at || now,
              sent_copy_error: nil,
              finished_at: outgoing.finished_at || now,
              error_category: nil,
              result_source:
                if(outgoing.state == "accepted", do: outgoing.result_source, else: "imap_copy")
            ],
        else: changes

    updated = outgoing |> Ecto.Changeset.change(changes) |> Repo.update!(log: false)
    if source == :imap, do: CozyCheckout.Mail.DeliveryStatus.sync!(updated)

    if outgoing.booking_id do
      # This belongs to the explicit reply action, never a matching heuristic.
      %Assignment{}
      |> Assignment.changeset(%{
        message_id: message_id,
        booking_id: outgoing.booking_id,
        source: "manual",
        reason: "Odeslaná odpověď na ručně přiřazenou zprávu"
      })
      |> Repo.insert!(on_conflict: :nothing, conflict_target: [:message_id])
    end

    :ok
  end

  def reconcile do
    stale = DateTime.add(DateTime.utc_now(), -300, :second)

    Repo.transact(fn ->
      Repo.update_all(from(o in Outgoing, where: o.state == "sending" and o.started_at < ^stale),
        set: [
          state: "unknown",
          error_category: "worker_interrupted",
          finished_at: DateTime.utc_now(),
          updated_at: DateTime.utc_now()
        ]
      )

      CozyCheckout.Mail.DeliveryStatus.reconcile!()

      queued =
        Repo.all(
          from o in Outgoing,
            as: :outgoing,
            where:
              o.state == "queued" and
                not exists(
                  from j in Oban.Job,
                    where:
                      j.worker == "CozyCheckout.Workers.ReplySendWorker" and
                        j.state in ["available", "scheduled", "executing", "retryable"] and
                        fragment("?->>'outbox_id'", j.args) ==
                          fragment("?::text", parent_as(:outgoing).id) and
                        fragment("?->>'attempt'", j.args) ==
                          fragment("?::text", parent_as(:outgoing).attempt)
                ),
            limit: 20,
            select: %{outbox_id: o.id, attempt: o.attempt}
        )

      queued |> Enum.map(&ReplySendWorker.new/1) |> Oban.insert_all()
      SentCopies.reconcile!()
      {:ok, :done}
    end)
  end

  def label("queued"), do: "Ve frontě"
  def label("sending"), do: "Odesílání"
  def label("accepted"), do: "Přijato serverem"
  def label("failed"), do: "Neodesláno"
  def label("unknown"), do: "Nejasný výsledek"
  def label(_), do: "Koncept"

  def error_label("attachment_unavailable"),
    do: "Zdroj příloh není dostupný. Zpráva čeká; SMTP dosud nebylo spuštěno."

  def error_label("not_configured"), do: "SMTP není nakonfigurované."
  def error_label("identity_changed"), do: "Změnila se identita odesílatele."
  def error_label("authentication"), do: "SMTP odmítlo přihlášení."
  def error_label("smtp_rejected"), do: "SMTP zprávu odmítlo."
  def error_label("secure_connection_required"), do: "SMTP vyžaduje bezpečné spojení."
  def error_label("confirmed_not_sent"), do: "Obsluha potvrdila neodeslání."
  def error_label(nil), do: nil
  def error_label(_), do: "Ověřte Odeslanou poštu před dalším pokusem."
end
