defmodule CozyCheckout.CorrespondenceAttachmentsTest do
  use CozyCheckout.DataCase, async: false
  import Ecto.Query
  alias CozyCheckout.Repo

  alias CozyCheckout.Correspondence.{
    Attachment,
    AttachmentMIME,
    Attachments,
    Config,
    Drafts,
    IMAPObject,
    ManagedObjects,
    Outbox,
    Outgoing,
    Sync
  }

  alias CozyCheckout.Workers.{ReplySendWorker, ReplySentCopyWorker}
  alias CozyCheckout.AttachmentIMAPTestAdapter, as: IMAP

  defmodule SMTP do
    def deliver(outgoing, _) do
      state = Agent.get(Application.fetch_env!(:cozy_checkout, :attachment_test_server), & &1)
      send(state.owner, {:smtp_payload, outgoing.raw})
      :accepted
    end
  end

  setup do
    keys = [
      :mailbox_sync,
      :mailbox_smtp,
      :attachment_imap_adapter,
      :imap_adapter,
      :sent_copy_adapter,
      :attachment_test_server,
      :reply_transport,
      :mailbox_sent_copy
    ]

    previous = Map.new(keys, &{&1, Application.fetch_env(:cozy_checkout, &1)})

    owner = self()

    {:ok, server} =
      Agent.start_link(fn ->
        %{
          owner: owner,
          messages: %{},
          offline: false,
          uidplus: true,
          uncertain: false,
          hide_search: false,
          validity: 11
        }
      end)

    Application.put_env(:cozy_checkout, :attachment_test_server, server)
    Application.put_env(:cozy_checkout, :attachment_imap_adapter, IMAP)
    Application.put_env(:cozy_checkout, :imap_adapter, IMAP)
    Application.put_env(:cozy_checkout, :sent_copy_adapter, IMAP)
    Application.put_env(:cozy_checkout, :reply_transport, SMTP)
    Application.put_env(:cozy_checkout, :mailbox_sent_copy, mode: "imap")

    Application.put_env(:cozy_checkout, :mailbox_sync,
      enabled: true,
      host: "imap.example.org",
      port: 993,
      username: "house@example.org",
      password: "test-only",
      account: "primary",
      inbox: "INBOX",
      sent: "Sent",
      since: "2020-01-01",
      attachments_enabled: true,
      attachments_storage: "imap",
      attachments_folder: "CozyAttachments"
    )

    Application.put_env(:cozy_checkout, :mailbox_smtp,
      enabled: true,
      host: "smtp.example.org",
      port: 465,
      username: "house@example.org",
      password: "test-only",
      account: "primary",
      from: "house@example.org",
      security: "ssl"
    )

    on_exit(fn ->
      Enum.each(previous, fn {key, value} ->
        case value do
          {:ok, value} -> Application.put_env(:cozy_checkout, key, value)
          :error -> Application.delete_env(:cozy_checkout, key)
        end
      end)
    end)

    {:ok, draft} = Drafts.open("new", :all)

    {:ok, draft} =
      Drafts.save(draft, :all, %{
        to: "guest@example.org",
        subject: "Documents",
        body: "Hello guest"
      })

    %{draft: draft, server: server}
  end

  defp old, do: DateTime.add(DateTime.utc_now(), -8 * 86400, :second)
  defp file_bytes, do: <<0, 255, 128>> <> "PRIVATE_ATTACHMENT_SENTINEL_45281"
  defp mutate(server, attrs), do: Agent.update(server, &Map.merge(&1, attrs))

  test "opening a legacy message restores reading text once, within scope and verified identity",
       %{
         server: server
       } do
    alias CozyCheckout.Correspondence.{MIME, Message, Drafts, Conversations}

    raw =
      "From: guest@example.org\r\nTo: house@example.org\r\n" <>
        "Date: Wed, 02 Dec 2026 12:00:00 +0000\r\nSubject: Reading text\r\n" <>
        "Content-Type: multipart/alternative; boundary=reading\r\n\r\n" <>
        "--reading\r\nContent-Type: text/plain\r\n\r\nS pozdravemBc. Host\r\n" <>
        "--reading\r\nContent-Type: text/html; charset=UTF-8\r\n\r\n" <>
        "<div>S pozdravem</div><div>Bc. Host</div>\r\n--reading--\r\n"

    mutate(server, %{messages: %{{"INBOX", 1} => raw}})
    {:ok, opts} = Config.get()
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    message = Repo.one!(Message)
    Repo.update_all(Message, set: [display_text: nil])
    {:ok, _} = CozyCheckout.Correspondence.set_unread(message.id, :all, true)
    occurrence = Repo.one!(CozyCheckout.Correspondence.Occurrence)
    assert occurrence.attachments_loaded

    assert [] = Attachments.load(message.id, Ecto.UUID.generate())
    refute_receive {:peek_message, _, _}
    assert is_nil(Repo.get!(Message, message.id).display_text)

    # A recycled UID or a different MIME body must never replace a legacy message.
    mutate(server, %{validity: 12})
    assert [] = Attachments.load(message.id, :all)
    refute_receive {:peek_message, _, _}

    mutate(server, %{
      validity: 11,
      messages: %{{"INBOX", 1} => String.replace(raw, "Host", "Other")}
    })

    assert [] = Attachments.load(message.id, :all)
    assert_receive {:peek_message, "INBOX", 1}
    assert is_nil(Repo.get!(Message, message.id).display_text)

    mutate(server, %{offline: true, messages: %{{"INBOX", 1} => raw}})
    assert [] = Attachments.load(message.id, :all)
    assert CozyCheckout.Correspondence.get_content!(message.id, :all).text == message.text_body

    mutate(server, %{offline: false})
    assert [] = Attachments.load(message.id, :all)
    assert_receive {:peek_message, "INBOX", 1}
    saved = Repo.get!(Message, message.id)
    assert saved.display_text == "S pozdravem\nBc. Host"
    assert saved.text_body == message.text_body
    assert saved.content_fingerprint == message.content_fingerprint
    assert saved.unread
    assert Drafts.preview(message.id, :all).text == saved.display_text
    assert CozyCheckout.Correspondence.get_content!(message.id, :all).text == saved.display_text
    assert hd(Conversations.list(:all).entries).preview == "S pozdravem Bc. Host"

    assert hd(CozyCheckout.Correspondence.list_messages(:all).entries).preview ==
             "S pozdravem Bc. Host"

    assert {:ok, attrs} = MIME.decode(raw, "incoming", nil)
    assert attrs.content_fingerprint == saved.content_fingerprint

    assert [] = Attachments.load(message.id, :all)
    refute_receive {:peek_message, _, _}
  end

  test "upload survives reload, enforces scope/version and can be removed without deleting on IMAP immediately",
       %{draft: draft} do
    bytes = file_bytes()
    assert {:ok, saved} = Attachments.upload(draft, :all, "Příloha.pdf", bytes)
    assert saved.lock_version == draft.lock_version + 1
    assert_receive {:managed_open, false}
    assert [attachment] = Attachments.list_draft(saved.id)
    assert attachment.filename == "Příloha.pdf"
    assert {:ok, reloaded} = Drafts.open("new", :all)
    assert reloaded.id == saved.id
    assert {:ok, _, ^bytes} = Attachments.download(attachment.id, :all)
    assert {:error, _} = Attachments.download(attachment.id, Ecto.UUID.generate())
    assert {:error, :stale_draft} = Attachments.remove(draft, :all, attachment.id)
    assert {:ok, removed} = Attachments.remove(reloaded, :all, attachment.id)
    assert removed.lock_version == reloaded.lock_version + 1
    assert {:error, _} = Attachments.download(attachment.id, :all)
    assert Repo.get!(IMAPObject, attachment.imap_object_id).retired_at
    refute_receive {:delete, _}
  end

  test "IMAP outage and missing UIDPLUS cannot confirm upload; text draft is retained", %{
    draft: draft,
    server: server
  } do
    mutate(server, %{offline: true})
    assert {:error, _} = Attachments.upload(draft, :all, "x.bin", file_bytes())
    assert Attachments.list_draft(draft.id) == []
    mutate(server, %{offline: false, uidplus: false})
    assert {:error, _} = Attachments.upload(draft, :all, "x.bin", file_bytes())
    assert Repo.get!(CozyCheckout.Correspondence.Draft, draft.id).body == "Hello guest"
    refute_receive {:append, _, _}
  end

  test "upload remains byte-identical on servers that complete the final MIME line", %{
    draft: draft,
    server: server
  } do
    mutate(server, %{append_final_crlf: true})
    bytes = :binary.copy("abcd", 30)
    assert {:ok, saved} = Attachments.upload(draft, :all, "small.bin", bytes)
    assert_receive {:append, _, raw}
    assert String.ends_with?(raw, "\r\n")
    [_headers, encoded] = :binary.split(raw, "\r\n\r\n")
    assert Enum.all?(String.split(encoded, "\r\n", trim: true), &(byte_size(&1) <= 76))
    [attachment] = Attachments.list_draft(saved.id)
    assert {:ok, _, ^bytes} = Attachments.download(attachment.id, :all)
  end

  test "safe diagnostics never log a remote response, credential or attachment bytes" do
    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert {:error, :attachment_store_failed} =
                 ManagedObjects.report_failure(
                   :store,
                   {:remote_error,
                    "password=private-credential raw=PRIVATE_ATTACHMENT_SENTINEL_45281"}
                 )
      end)

    assert log =~ "stage=store category=attachment_store_failed"
    refute log =~ "private-credential"
    refute log =~ "PRIVATE_ATTACHMENT_SENTINEL_45281"
  end

  test "raw NULL outbox, metadata-only database, SMTP and Sent use identical frozen bytes", %{
    draft: draft
  } do
    bytes = file_bytes()
    assert {:ok, draft} = Attachments.upload(draft, :all, "file.bin", bytes)
    assert {:ok, outgoing} = Outbox.enqueue(draft, :all, %{})
    assert outgoing.raw == nil
    assert outgoing.has_attachments
    assert outgoing.imap_object_id
    assert {:ok, raw} = Outbox.load_raw(outgoing)
    assert {:ok, ^bytes} = AttachmentMIME.extract(raw, "2")

    assert :ok =
             ReplySendWorker.perform(%Oban.Job{
               args: %{"outbox_id" => outgoing.id, "attempt" => 1}
             })

    assert_receive {:smtp_payload, ^raw}

    assert :ok =
             ReplySendWorker.perform(%Oban.Job{
               args: %{"outbox_id" => outgoing.id, "attempt" => 1}
             })

    refute_receive {:smtp_payload, _}
    accepted = Repo.get!(Outgoing, outgoing.id)
    assert accepted.state == "accepted"
    assert accepted.sent_message_id

    assert :ok =
             ReplySentCopyWorker.perform(%Oban.Job{
               args: %{"outbox_id" => outgoing.id, "copy_attempt" => 1}
             })

    assert_receive {:append, "Sent", ^raw}

    tables =
      ~w(correspondence_messages correspondence_drafts correspondence_outbox correspondence_attachments correspondence_imap_objects oban_jobs)

    Enum.each(tables, fn table ->
      %{rows: rows} = Repo.query!("SELECT row_to_json(t)::text FROM #{table} t")
      persisted = inspect(rows)
      refute persisted =~ "PRIVATE_ATTACHMENT_SENTINEL_45281"
      refute persisted =~ Base.encode64(bytes)
    end)
  end

  test "unavailable snapshot fails before SMTP claim and can be retried after recovery", %{
    draft: draft,
    server: server
  } do
    {:ok, draft} = Attachments.upload(draft, :all, "file.bin", file_bytes())
    {:ok, outgoing} = Outbox.enqueue(draft, :all, %{})
    mutate(server, %{offline: true})

    assert {:error, :reply_source_unavailable} =
             ReplySendWorker.perform(%Oban.Job{
               args: %{"outbox_id" => outgoing.id, "attempt" => 1}
             })

    unchanged = Repo.get!(Outgoing, outgoing.id)
    assert unchanged.state == "queued"
    assert unchanged.started_at == nil
    refute_receive {:smtp_payload, _}
    mutate(server, %{offline: false})

    assert :ok =
             ReplySendWorker.perform(%Oban.Job{
               args: %{"outbox_id" => outgoing.id, "attempt" => 1}
             })

    assert_receive {:smtp_payload, _}
  end

  test "uncertain APPEND is reconciled, not appended again; the same send creates one job", %{
    draft: draft,
    server: server
  } do
    {:ok, draft} = Attachments.upload(draft, :all, "file.bin", file_bytes())
    # Ignore the draft object's APPEND.
    assert_receive {:append, "CozyAttachments", _}
    mutate(server, %{uncertain: true, hide_search: true})
    assert {:error, _} = Outbox.enqueue(draft, :all, %{})
    assert_receive {:append, "CozyAttachments", frozen}
    assert {:error, _} = Outbox.enqueue(draft, :all, %{})
    refute_receive {:append, _, _}
    refute Repo.exists?(Outgoing)
    mutate(server, %{hide_search: false})
    assert :ok = ManagedObjects.reconcile()
    assert {:ok, outgoing} = Outbox.enqueue(draft, :all, %{})
    assert {:ok, ^frozen} = Outbox.load_raw(outgoing)
    assert {:ok, same} = Outbox.enqueue(draft, :all, %{})
    assert same.id == outgoing.id
    refute_receive {:append, _, _}

    assert Repo.aggregate(
             from(j in Oban.Job, where: j.worker == "CozyCheckout.Workers.ReplySendWorker"),
             :count
           ) == 1
  end

  test "a concurrent edit during APPEND prevents freeze and leaves only a cleanup candidate", %{
    draft: draft,
    server: server
  } do
    {:ok, draft} = Attachments.upload(draft, :all, "file.bin", file_bytes())

    mutate(server, %{
      after_append: fn ->
        assert {:ok, _} = Drafts.save(draft, :all, %{body: "Changed in another window"})
      end
    })

    assert {:error, :stale_draft} = Outbox.enqueue(draft, :all, %{})
    refute Repo.exists?(Outgoing)

    assert Repo.get!(CozyCheckout.Correspondence.Draft, draft.id).body ==
             "Changed in another window"

    snapshot = Repo.one!(from o in IMAPObject, where: o.role == "outgoing")
    assert snapshot.state == "ready"
    assert snapshot.retired_at
    refute_receive {:smtp_payload, _}
  end

  test "an old unresolved APPEND cannot be swept by cleanup", %{draft: draft, server: server} do
    mutate(server, %{uncertain: true, hide_search: true})
    assert {:error, _} = Attachments.upload(draft, :all, "file.bin", file_bytes())
    Repo.update_all(IMAPObject, set: [retired_at: old()])
    assert :ok = ManagedObjects.reconcile()
    refute_receive {:delete, _}
    assert Repo.one!(IMAPObject).state == "appending"
  end

  test "UIDVALIDITY, account identity and tampered bytes fail closed", %{
    draft: draft,
    server: server
  } do
    {:ok, draft} = Attachments.upload(draft, :all, "file.bin", file_bytes())
    [attachment] = Attachments.list_draft(draft.id)
    mutate(server, %{validity: 12})
    assert {:error, _} = Attachments.download(attachment.id, :all)
    mutate(server, %{validity: 11})
    opts = Application.fetch_env!(:cozy_checkout, :mailbox_sync)

    Application.put_env(
      :cozy_checkout,
      :mailbox_sync,
      Keyword.put(opts, :username, "other@example.org")
    )

    assert {:error, _} = Attachments.download(attachment.id, :all)
    Application.put_env(:cozy_checkout, :mailbox_sync, opts)
    object = Repo.get!(IMAPObject, attachment.imap_object_id)

    Agent.update(server, fn state ->
      %{state | messages: Map.put(state.messages, {object.folder, object.uid}, "different bytes")}
    end)

    assert {:error, _} = Attachments.download(attachment.id, :all)
  end

  test "imported manifest uses part fetch and backfills a legacy occurrence on explicit open", %{
    draft: draft
  } do
    {:ok, draft} = Attachments.upload(draft, :all, "file.bin", file_bytes())
    {:ok, outgoing} = Outbox.enqueue(draft, :all, %{})
    :ok = ReplySendWorker.perform(%Oban.Job{args: %{"outbox_id" => outgoing.id, "attempt" => 1}})

    :ok =
      ReplySentCopyWorker.perform(%Oban.Job{
        args: %{"outbox_id" => outgoing.id, "copy_attempt" => 1}
      })

    {:ok, opts} = Config.get()
    assert opts[:batch_size] == 1
    assert opts[:max_bytes] == 23_000_000
    assert {:ok, :done} = Sync.run(opts, "Sent", "outgoing")
    outgoing = Repo.get!(Outgoing, outgoing.id)
    [attachment] = Attachments.load(outgoing.sent_message_id, :all)
    assert attachment.occurrence_id
    assert {:ok, _, bytes} = Attachments.download(attachment.id, :all)
    assert bytes == file_bytes()
    assert_receive {:peek_part, "Sent", _, "2"}
    occurrence = Repo.get!(CozyCheckout.Correspondence.Occurrence, attachment.occurrence_id)
    Repo.delete_all(from a in Attachment, where: a.occurrence_id == ^occurrence.id)
    occurrence |> Ecto.Changeset.change(attachments_loaded: false) |> Repo.update!()
    assert [backfilled] = Attachments.load(outgoing.sent_message_id, :all)
    assert backfilled.sha256 == attachment.sha256
    assert Repo.get!(CozyCheckout.Correspondence.Occurrence, occurrence.id).attachments_loaded
  end

  test "cleanup pins live drafts and queued/sending/unknown; removes only verified retired orphans",
       %{draft: draft} do
    {:ok, saved} = Attachments.upload(draft, :all, "file.bin", file_bytes())
    [attachment] = Attachments.list_draft(saved.id)

    Repo.update_all(from(o in IMAPObject, where: o.id == ^attachment.imap_object_id),
      set: [retired_at: old()]
    )

    assert :ok = ManagedObjects.reconcile()
    refute_receive {:delete, _}
    {:ok, _} = Attachments.remove(saved, :all, attachment.id)

    Repo.update_all(from(o in IMAPObject, where: o.id == ^attachment.imap_object_id),
      set: [retired_at: old()]
    )

    assert :ok = ManagedObjects.reconcile()
    assert_receive {:delete, %{"folder" => "CozyAttachments"}}
    assert Repo.get!(IMAPObject, attachment.imap_object_id).state == "deleted"
    assert :ok = ManagedObjects.reconcile()
    refute_receive {:delete, _}
  end

  test "verified Sent manifest unpins snapshot only after rebind and grace period", %{
    draft: draft
  } do
    {:ok, draft} = Attachments.upload(draft, :all, "file.bin", file_bytes())
    {:ok, outgoing} = Outbox.enqueue(draft, :all, %{})

    Repo.update_all(from(o in IMAPObject, where: o.id == ^outgoing.imap_object_id),
      set: [retired_at: old()]
    )

    assert :ok = ManagedObjects.reconcile()
    refute_receive {:delete, _}
    :ok = ReplySendWorker.perform(%Oban.Job{args: %{"outbox_id" => outgoing.id, "attempt" => 1}})

    :ok =
      ReplySentCopyWorker.perform(%Oban.Job{
        args: %{"outbox_id" => outgoing.id, "copy_attempt" => 1}
      })

    {:ok, opts} = Config.get()
    {:ok, :done} = Sync.run(opts, "Sent", "outgoing")
    assert :ok = ManagedObjects.reconcile()
    assert_receive {:delete, %{"folder" => "CozyAttachments"}}
    assert Repo.get!(IMAPObject, outgoing.imap_object_id).state == "deleted"
    outgoing = Repo.get!(Outgoing, outgoing.id)
    assert [attachment] = Attachments.load(outgoing.sent_message_id, :all)
    assert {:ok, _, _} = Attachments.download(attachment.id, :all)
  end

  test "draft attachment metadata is fetched in a constant number of SQL queries", %{draft: draft} do
    {:ok, saved} = Attachments.upload(draft, :all, "file.bin", file_bytes())
    owner = self()
    name = "attachments-query-count-#{Ecto.UUID.generate()}"

    :telemetry.attach(
      name,
      [:cozy_checkout, :repo, :query],
      fn _, _, _, _ -> send(owner, :attachment_sql_query) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(name) end)
    [attachment] = Attachments.list_draft(saved.id)
    first = query_count()
    now = DateTime.utc_now()

    rows =
      for index <- 2..20 do
        attachment
        |> Map.from_struct()
        |> Map.take(Attachment.__schema__(:fields))
        |> Map.merge(%{
          id: Ecto.UUID.generate(),
          filename: "#{index}.bin",
          inserted_at: now,
          updated_at: now
        })
      end

    Repo.insert_all(Attachment, rows)
    query_count()
    assert length(Attachments.list_draft(saved.id)) == 20
    assert query_count() == first
    assert first == 2
  end

  defp query_count(count \\ 0) do
    receive do
      :attachment_sql_query -> query_count(count + 1)
    after
      0 -> count
    end
  end

  test "database guard cannot be bypassed by clearing has_attachments", %{draft: draft} do
    {:ok, draft} = Attachments.upload(draft, :all, "file.bin", file_bytes())
    {:ok, outgoing} = Outbox.enqueue(draft, :all, %{})
    {:ok, raw} = Outbox.load_raw(outgoing)

    assert {:error, %Postgrex.Error{postgres: %{constraint: "outbox_raw_text_only"}}} =
             Repo.query(
               "UPDATE correspondence_outbox SET has_attachments = false, raw = $1 WHERE id = $2",
               [raw, Ecto.UUID.dump!(outgoing.id)],
               log: false
             )
  end

  test "outbox raw constraint and application boundary reject attachment bytes", %{draft: draft} do
    {:ok, draft} = Attachments.upload(draft, :all, "file.bin", file_bytes())
    {:ok, outgoing} = Outbox.enqueue(draft, :all, %{})
    {:ok, raw} = Outbox.load_raw(outgoing)
    cs = Outgoing.persistence_changeset(%Outgoing{raw: raw})
    refute cs.valid?

    assert {:error, %Postgrex.Error{postgres: %{constraint: "attachment_raw_forbidden"}}} =
             Repo.query(
               "UPDATE correspondence_outbox SET raw = $1 WHERE id = $2",
               [raw, Ecto.UUID.dump!(outgoing.id)],
               log: false
             )
  end
end
