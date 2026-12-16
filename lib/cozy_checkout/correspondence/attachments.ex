defmodule CozyCheckout.Correspondence.Attachments do
  @moduledoc "Metadata-only attachments, reading-text backfill and scoped, verified IMAP downloads."
  import Ecto.Query
  alias CozyCheckout.Repo

  alias CozyCheckout.Correspondence.{
    Attachment,
    AttachmentMIME,
    Draft,
    Drafts,
    ManagedObjects,
    IMAPObject,
    Occurrence,
    Mailbox,
    Message,
    MIME,
    Config,
    Outbox,
    Threading
  }

  def persist_manifest!(occurrence, manifest, identity) do
    now = DateTime.utc_now()

    rows =
      Enum.map(manifest, fn meta ->
        Map.merge(meta, %{
          id: Ecto.UUID.generate(),
          occurrence_id: occurrence.id,
          message_id: occurrence.message_id,
          account_identity: identity,
          inserted_at: now,
          updated_at: now
        })
      end)

    Repo.insert_all(Attachment, rows,
      on_conflict: :nothing,
      conflict_target: [:occurrence_id, :part],
      log: false
    )

    occurrence |> Ecto.Changeset.change(attachments_loaded: true) |> Repo.update!()
    # The canonical message identity was verified by import/backfill. Replace
    # provisional snapshot download sources only after an IMAP manifest exists.
    Repo.delete_all(
      from a in Attachment,
        where: a.message_id == ^occurrence.message_id and not is_nil(a.imap_object_id)
    )

    release_snapshots!(occurrence.message_id)
  end

  defp release_snapshots!(message_id) do
    query =
      from object in IMAPObject,
        join: outgoing in CozyCheckout.Correspondence.Outgoing,
        on: outgoing.imap_object_id == object.id,
        where:
          outgoing.sent_message_id == ^message_id and outgoing.state == "accepted" and
            outgoing.sent_copy_state == "stored" and not is_nil(outgoing.copy_seen_at) and
            is_nil(object.retired_at)

    now = DateTime.utc_now()
    Repo.update_all(query, set: [retired_at: now, delete_after: now])

    # Frozen draft files are no longer needed once the Sent manifest supplies
    # downloads. Batch retirement; never fetch one object per attachment.
    draft_files =
      from a in Attachment,
        join: object in IMAPObject,
        on: object.id == a.imap_object_id,
        join: outgoing in CozyCheckout.Correspondence.Outgoing,
        on: outgoing.draft_id == a.draft_id,
        where:
          outgoing.sent_message_id == ^message_id and outgoing.state == "accepted" and
            outgoing.sent_copy_state == "stored" and not is_nil(outgoing.copy_seen_at) and
            object.storage == "local"

    object_ids = Repo.all(from [a, object, outgoing] in draft_files, select: object.id)

    Repo.update_all(from(o in IMAPObject, where: o.id in ^object_ids),
      set: [retired_at: now, delete_after: now]
    )

    Repo.delete_all(draft_files)
  end

  def materialize!(message_id, object_id) do
    object = Repo.get!(IMAPObject, object_id)

    if not Repo.exists?(from a in Attachment, where: a.message_id == ^message_id) do
      now = DateTime.utc_now()

      rows =
        Enum.map(object.manifest, fn metadata ->
          fields = ~w(part filename content_type size encoding sha256)a
          meta = Map.new(fields, &{&1, Map.get(metadata, Atom.to_string(&1), metadata[&1])})

          Map.merge(meta, %{
            id: Ecto.UUID.generate(),
            message_id: message_id,
            imap_object_id: object.id,
            account_identity: object.account_identity,
            inserted_at: now,
            updated_at: now
          })
        end)

      Repo.insert_all(Attachment, rows, log: false)
    end
  end

  def list_draft(id),
    do:
      Repo.all(
        from a in Attachment,
          where: a.draft_id == ^id,
          order_by: [a.inserted_at, a.id],
          preload: [:imap_object]
      )

  def load(message_id, scope) do
    if Repo.exists?(Drafts.source_query(message_id, scope)) do
      backfill(message_id)

      Repo.all(
        from a in Attachment,
          where: a.message_id == ^message_id,
          distinct: [a.part, a.filename, a.sha256],
          order_by: [a.part, a.filename, a.sha256]
      )
    else
      []
    end
  end

  # Only an explicitly opened message can trigger network work, never overview rows.
  defp backfill(message_id) do
    with {:ok, opts} <- Config.get() do
      folders = Enum.map(Config.folders(opts), &elem(&1, 0))

      candidates =
        Repo.all(
          from o in Occurrence,
            join: box in Mailbox,
            on: o.mailbox_id == box.id,
            join: m in Message,
            on: m.id == o.message_id,
            where:
              o.message_id == ^message_id and
                (not o.attachments_loaded or is_nil(m.display_text)) and
                box.account == ^opts[:account] and box.folder in ^folders,
            select: {o, box.folder, m.content_fingerprint, m.direction},
            limit: 3
        )

      Enum.reduce_while(candidates, :unavailable, fn {occurrence, folder, fingerprint, direction},
                                                     _ ->
        result =
          with {:ok, client} <- Config.adapter().open(opts, folder) do
            try do
              with true <- client.uid_validity == occurrence.uid_validity,
                   {:ok, %{raw: raw, internal_date: date}} <-
                     Config.adapter().fetch(client, occurrence.uid, AttachmentMIME.max_raw()),
                   {:ok, attrs} <- MIME.decode(raw, direction, date),
                   true <- attrs.content_fingerprint == fingerprint do
                Repo.transact(fn ->
                  current = Repo.get(Occurrence, occurrence.id)

                  if current && current.message_id == message_id do
                    if not current.attachments_loaded,
                      do:
                        persist_manifest!(
                          current,
                          attrs.attachments,
                          ManagedObjects.identity(opts)
                        )

                    Repo.update_all(
                      from(m in Message,
                        where: m.id == ^message_id and is_nil(m.display_text)
                      ),
                      set: [display_text: attrs.display_text]
                    )

                    {:ok, :done}
                  else
                    {:error, :unavailable}
                  end
                end)
              end
            after
              Config.adapter().close(client)
            end
          end

        if result == {:ok, :done}, do: {:halt, :done}, else: {:cont, :unavailable}
      end)
    end
  rescue
    _ -> :unavailable
  catch
    _, _ -> :unavailable
  end

  def download(id, scope) do
    with {:ok, _} <- Ecto.UUID.cast(id),
         %Attachment{} = attachment <- Repo.get(Attachment, id),
         true <- accessible?(attachment, scope),
         {:ok, bytes} <- read(attachment),
         true <-
           byte_size(bytes) == attachment.size and AttachmentMIME.hash(bytes) == attachment.sha256 do
      {:ok, attachment, bytes}
    else
      _ -> {:error, :attachment_unavailable}
    end
  rescue
    _ -> {:error, :attachment_unavailable}
  catch
    _, _ -> {:error, :attachment_unavailable}
  end

  defp accessible?(%{draft_id: id}, scope) when not is_nil(id) do
    case Repo.get(Draft, id) do
      nil -> false
      draft -> Drafts.accessible?(draft, scope)
    end
  end

  defp accessible?(%{message_id: id}, scope) when not is_nil(id),
    do: Repo.exists?(Drafts.source_query(id, scope))

  defp accessible?(_, _), do: false

  def read(%Attachment{imap_object_id: id} = a) when not is_nil(id) do
    object =
      if Ecto.assoc_loaded?(a.imap_object), do: a.imap_object, else: Repo.get(IMAPObject, id)

    with {:ok, raw} <- ManagedObjects.read(object) do
      AttachmentMIME.extract(raw, a.part)
    end
  end

  def read(%Attachment{} = attachment) do
    with {:ok, opts} <- Config.get(),
         true <- attachment.account_identity == ManagedObjects.identity(opts) do
      # Alternate sources must already have their own verified manifest.
      sources =
        Repo.all(
          from a in Attachment,
            join: o in Occurrence,
            on: o.id == a.occurrence_id,
            join: box in Mailbox,
            on: box.id == o.mailbox_id,
            where:
              a.message_id == ^attachment.message_id and a.sha256 == ^attachment.sha256 and
                a.size == ^attachment.size and
                a.account_identity == ^attachment.account_identity and
                box.account == ^opts[:account] and
                box.folder in ^Enum.map(Config.folders(opts), &elem(&1, 0)),
            select: {a, o, box.folder},
            limit: 5
        )

      Enum.reduce_while(sources, {:error, :attachment_unavailable}, fn {a, o, folder}, _ ->
        result =
          with {:ok, client} <- Config.adapter().open(opts, folder) do
            try do
              with true <- client.uid_validity == o.uid_validity,
                   {:ok, encoded} <-
                     Config.adapter().fetch_part(client, o.uid, a.part, AttachmentMIME.max_raw()),
                   {:ok, bytes} <- AttachmentMIME.decode(encoded, a.encoding),
                   true <- byte_size(bytes) == a.size and AttachmentMIME.hash(bytes) == a.sha256 do
                {:ok, bytes}
              else
                _ -> {:error, :attachment_unavailable}
              end
            after
              Config.adapter().close(client)
            end
          end

        if match?({:ok, _}, result),
          do: {:halt, result},
          else: {:cont, {:error, :attachment_unavailable}}
      end)
    else
      _ -> {:error, :attachment_unavailable}
    end
  end

  def upload(%Draft{} = expected, scope, filename, bytes) when is_binary(bytes) do
    with true <- ManagedObjects.enabled?() || {:error, :attachments_not_configured},
         {:ok, opts} <- ManagedObjects.config(),
         true <-
           (Drafts.accessible?(expected, scope) and not Outbox.frozen?(expected.id)) ||
             {:error, :stale_draft},
         existing <- list_draft(expected.id),
         true <-
           length(existing) < AttachmentMIME.max_count() and
             Enum.sum(Enum.map(existing, & &1.size)) + byte_size(bytes) <=
               AttachmentMIME.max_bytes(),
         {:ok, raw} <- upload_mime(filename, bytes),
         {:ok, object} <- ManagedObjects.store(raw, "draft"),
         {:ok, [meta]} <- AttachmentMIME.manifest(raw) do
      Repo.transact(fn ->
        Threading.lock!()
        draft = Repo.one(from d in Draft, where: d.id == ^expected.id, lock: "FOR UPDATE")
        object = Repo.one!(from o in IMAPObject, where: o.id == ^object.id, lock: "FOR UPDATE")
        current = list_draft(expected.id)

        cond do
          is_nil(draft) or draft.lock_version != expected.lock_version or
            not Drafts.accessible?(draft, scope) or Outbox.frozen?(draft.id) ->
            {:error, :stale_draft}

          object.state != "ready" ->
            {:error, :attachment_unavailable}

          length(current) >= AttachmentMIME.max_count() or
              Enum.sum(Enum.map(current, & &1.size)) + byte_size(bytes) >
                AttachmentMIME.max_bytes() ->
            {:error, :attachment_limit}

          true ->
            Repo.insert!(
              struct!(
                Attachment,
                Map.merge(meta, %{
                  draft_id: draft.id,
                  imap_object_id: object.id,
                  account_identity: ManagedObjects.identity(opts)
                })
              ),
              log: false
            )

            ManagedObjects.retain!(object)

            draft
            |> Ecto.Changeset.change()
            |> Ecto.Changeset.optimistic_lock(:lock_version)
            |> Repo.update(force: true)
        end
      end)
    else
      false -> {:error, :attachment_limit}
      {:error, _} = error -> error
      _ -> ManagedObjects.report_failure(:upload, :attachment_store_failed)
    end
  rescue
    _ -> ManagedObjects.report_failure(:upload, :attachment_store_failed)
  catch
    _, _ -> ManagedObjects.report_failure(:upload, :attachment_store_failed)
  end

  defp upload_mime(filename, bytes) do
    id = Ecto.UUID.generate()
    # Complete RFC 2045 lines before hashing/APPEND. Servers must not need to
    # repair a bare final line, which would invalidate the exact-byte receipt.
    encoded = Mail.Encoders.Base64.encode(bytes)
    encoded = if String.ends_with?(encoded, "\r\n"), do: encoded, else: encoded <> "\r\n"
    # Filename is encoded as an RFC 2231 parameter, never interpolated into a header.
    raw =
      "From: attachment@cozy.invalid\r\nTo: attachment@cozy.invalid\r\nDate: " <>
        Calendar.strftime(DateTime.utc_now(), "%a, %d %b %Y %H:%M:%S +0000") <>
        "\r\nMessage-ID: <#{id}@cozy.invalid>\r\nMIME-Version: 1.0\r\nContent-Type: application/octet-stream\r\nContent-Disposition: attachment; filename*=UTF-8''" <>
        URI.encode(AttachmentMIME.filename(filename), &URI.char_unreserved?/1) <>
        "\r\nContent-Transfer-Encoding: base64\r\n\r\n" <> encoded

    {:ok, raw}
  end

  def remove(expected, scope, id) do
    Repo.transact(fn ->
      Threading.lock!()
      draft = Repo.one(from d in Draft, where: d.id == ^expected.id, lock: "FOR UPDATE")
      attachment = Repo.get_by(Attachment, id: id, draft_id: expected.id)

      if draft && attachment && draft.lock_version == expected.lock_version &&
           Drafts.accessible?(draft, scope) && not Outbox.frozen?(draft.id) do
        Repo.delete!(attachment)
        retire!(attachment.imap_object_id)

        draft
        |> Ecto.Changeset.change()
        |> Ecto.Changeset.optimistic_lock(:lock_version)
        |> Repo.update(force: true)
      else
        {:error, :stale_draft}
      end
    end)
  end

  @error_labels %{
    attachments_not_configured:
      "Přikládání souborů není zapnuté nebo chybí konfigurace úložiště příloh.",
    attachment_spool_unavailable:
      "Dočasné úložiště příloh není dostupné nebo chybí soubor. Ověřte disk a připojený volume; zpráva se bez přílohy neodešle.",
    attachment_limit: "Přílohy mohou mít dohromady nejvýše 15 MB a 20 souborů.",
    imap_examine_failed:
      "Spravovanou složku nelze otevřít. Ověřte její přesný IMAP název a přístup účtu.",
    managed_folder_uidplus_required:
      "IMAP server nepodporuje bezpečný cílený úklid (UIDPLUS/IMAP4rev2). Přílohy nelze ukládat.",
    managed_folder_read_only:
      "Spravovaná IMAP složka je pouze pro čtení. Účet potřebuje právo zápisu.",
    managed_folder_select_failed:
      "IMAP server odmítl otevřít spravovanou složku pro zápis. Ověřte práva účtu.",
    managed_folder_unsupported: "IMAP server nepotvrdil bezpečný zápis do spravované složky.",
    imap_login_failed: "IMAP odmítl přihlášení. Ověřte přihlašovací údaje účtu.",
    imap_tls_failed: "Nepodařilo se ověřit zabezpečené spojení s IMAP serverem.",
    sent_copy_append_rejected:
      "IMAP server odmítl uložit přílohu. Ověřte práva zápisu, kvótu a limit serveru.",
    attachment_verification_failed:
      "Uložení přílohy na IMAPu se nepodařilo ověřit. Zápis se automaticky neopakuje; ověřte schránku a zkuste to později.",
    attachment_identity_changed:
      "Obsah nebo identita IMAP objektu se změnily. Příloha nebyla potvrzena jako uložená.",
    uid_validity_changed:
      "Změnila se generace spravované IMAP složky. Příloha nebyla potvrzena jako uložená.",
    attachment_unavailable: "Zdroj přílohy na IMAPu není dostupný. Zkuste to později.",
    attachment_store_failed:
      "Přílohu se nepodařilo uložit v aplikaci. Správce najde bezpečnou kategorii chyby v logu."
  }

  def error_label(reason)
      when reason in [
             :imap_dns_failed,
             :imap_connection_refused,
             :imap_connect_timeout,
             :imap_connect_failed,
             :imap_greeting_failed,
             :imap_open_failed,
             :imap_command_failed,
             :imap_io_failed,
             :imap_invalid_mailbox
           ],
      do:
        "IMAP spojení nebo odpověď serveru selhaly. Ověřte dostupnost serveru a zkuste to později."

  def error_label(reason), do: @error_labels[reason]

  def retire!(id), do: retire_objects!([id])

  def retire_objects!(ids) do
    ids = ids |> Enum.reject(&is_nil/1) |> Enum.uniq()

    Repo.update_all(from(o in IMAPObject, where: o.id in ^ids),
      set: [
        retired_at: DateTime.utc_now(),
        delete_after: DateTime.add(DateTime.utc_now(), 7 * 86400, :second)
      ]
    )
  end
end
