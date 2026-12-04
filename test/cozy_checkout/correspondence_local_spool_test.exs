defmodule CozyCheckout.CorrespondenceLocalSpoolTest do
  use CozyCheckout.DataCase, async: false
  import Ecto.Query
  alias CozyCheckout.Repo

  alias CozyCheckout.Correspondence.{
    Attachments,
    Config,
    Drafts,
    IMAPObject,
    LocalSpool,
    ManagedObjects,
    Outbox,
    Outgoing,
    Sync
  }

  alias CozyCheckout.Workers.{ReplySendWorker, ReplySentCopyWorker}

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
    root = Path.join(System.tmp_dir!(), "cozy-mail-spool-test-" <> Ecto.UUID.generate())

    {:ok, server} =
      Agent.start_link(fn ->
        %{
          owner: owner,
          messages: %{},
          offline: true,
          uidplus: false,
          uncertain: false,
          hide_search: false,
          validity: 11
        }
      end)

    Application.put_env(:cozy_checkout, :attachment_test_server, server)

    for key <- [:attachment_imap_adapter, :imap_adapter, :sent_copy_adapter],
        do: Application.put_env(:cozy_checkout, key, CozyCheckout.AttachmentIMAPTestAdapter)

    Application.put_env(:cozy_checkout, :reply_transport, SMTP)
    Application.put_env(:cozy_checkout, :mailbox_sent_copy, mode: "imap")
    # No managed folder and no storage selector: new uploads default to local.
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
      attachments_spool_dir: root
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

      File.rm_rf!(root)
    end)

    {:ok, draft} = Drafts.open("new", :all)

    {:ok, draft} =
      Drafts.save(draft, :all, %{to: "guest@example.org", subject: "Files", body: "Hello"})

    %{draft: draft, root: root, server: server}
  end

  defp bytes, do: <<0, 255, 13, 10>> <> "LOCAL_PRIVATE_ATTACHMENT_9842"
  defp file(root, object_id), do: Path.join(root, object_id <> ".eml")

  test "offline IMAP cannot block a private upload, reload or scoped download", %{
    draft: draft,
    root: root
  } do
    assert ManagedObjects.enabled?()
    assert {:ok, saved} = Attachments.upload(draft, :all, "../Žádost.bin", bytes())
    assert {:ok, reloaded} = Drafts.open("new", :all)
    assert reloaded.id == saved.id
    assert reloaded.lock_version == saved.lock_version
    [attachment] = Attachments.list_draft(saved.id)
    assert attachment.imap_object.storage == "local"
    assert {:ok, _, payload} = Attachments.download(attachment.id, :all)
    assert payload == bytes()
    assert {:error, _} = Attachments.download(attachment.id, Ecto.UUID.generate())
    assert Bitwise.band(File.stat!(root).mode, 0o777) == 0o700
    assert Bitwise.band(File.stat!(file(root, attachment.imap_object_id)).mode, 0o777) == 0o600
    refute_receive {:managed_open, _}
    refute_receive {:append, _, _}
  end

  test "SMTP uses the immutable local snapshot even while IMAP is down", %{
    draft: draft,
    root: root
  } do
    {:ok, draft} = Attachments.upload(draft, :all, "file.bin", bytes())
    assert {:ok, outgoing} = Outbox.enqueue(draft, :all, %{})
    assert outgoing.raw == nil
    assert {:ok, raw} = Outbox.load_raw(outgoing)
    assert File.read!(file(root, outgoing.imap_object_id)) == raw
    args = %Oban.Job{args: %{"outbox_id" => outgoing.id, "attempt" => 1}}
    assert :ok = ReplySendWorker.perform(args)
    assert_receive {:smtp_payload, ^raw}
    assert :ok = ReplySendWorker.perform(args)
    refute_receive {:smtp_payload, _}

    assert :ok =
             ReplySentCopyWorker.perform(%Oban.Job{
               args: %{"outbox_id" => outgoing.id, "copy_attempt" => 1}
             })

    assert Repo.get!(Outgoing, outgoing.id).state == "accepted"
    assert File.exists?(file(root, outgoing.imap_object_id))
    assert :ok = LocalSpool.reconcile()
    assert File.exists?(file(root, outgoing.imap_object_id))
    refute_receive {:managed_open, _}
    refute_receive {:append, _, _}

    for table <-
          ~w(correspondence_messages correspondence_drafts correspondence_outbox correspondence_attachments correspondence_imap_objects oban_jobs) do
      %{rows: rows} = Repo.query!("SELECT row_to_json(t)::text FROM #{table} t")
      refute inspect(rows) =~ "LOCAL_PRIVATE_ATTACHMENT_9842"
      refute inspect(rows) =~ Base.encode64(bytes())
    end
  end

  test "an unresolved legacy IMAP preparation cannot block the new local preparation", %{
    draft: draft
  } do
    {:ok, draft} = Attachments.upload(draft, :all, "file.bin", bytes())

    files = [
      %{
        filename: "file.bin",
        sha256: CozyCheckout.Correspondence.AttachmentMIME.hash(bytes()),
        bytes: bytes()
      }
    ]

    {:ok, legacy} =
      CozyCheckout.Correspondence.ReplyContent.build(draft, %{}, nil, "house@example.org", files)

    opts = Application.fetch_env!(:cozy_checkout, :mailbox_sync)

    old =
      Repo.insert!(%IMAPObject{
        storage: "imap",
        folder: "LegacyManaged",
        role: "outgoing",
        state: "appending",
        account_identity: ManagedObjects.identity(opts),
        message_id_header: legacy.message_id_header,
        content_fingerprint: legacy.content_fingerprint,
        sha256: CozyCheckout.Correspondence.AttachmentMIME.hash(legacy.raw),
        mime_date: legacy.inserted_at,
        retired_at: DateTime.utc_now()
      })

    assert {:ok, outgoing} = Outbox.enqueue(draft, :all, %{})
    refute outgoing.message_id_header == old.message_id_header
    assert Repo.get!(IMAPObject, outgoing.imap_object_id).storage == "local"
    assert Repo.get!(IMAPObject, old.id).state == "appending"
    refute_receive {:managed_open, _}
  end

  test "loss of the spool file fails before SMTP claim", %{draft: draft, root: root} do
    {:ok, draft} = Attachments.upload(draft, :all, "file.bin", bytes())
    {:ok, outgoing} = Outbox.enqueue(draft, :all, %{})
    File.rm!(file(root, outgoing.imap_object_id))

    assert {:error, :reply_source_unavailable} =
             ReplySendWorker.perform(%Oban.Job{
               args: %{"outbox_id" => outgoing.id, "attempt" => 1}
             })

    assert Repo.get!(Outgoing, outgoing.id).state == "queued"
    assert Repo.get!(Outgoing, outgoing.id).started_at == nil
    refute_receive {:smtp_payload, _}
  end

  test "temporary files are purged only after verified Sent import rebinds downloads", %{
    draft: draft,
    root: root,
    server: server
  } do
    {:ok, draft} = Attachments.upload(draft, :all, "file.bin", bytes())
    [original] = Attachments.list_draft(draft.id)
    {:ok, outgoing} = Outbox.enqueue(draft, :all, %{})
    :ok = ReplySendWorker.perform(%Oban.Job{args: %{"outbox_id" => outgoing.id, "attempt" => 1}})
    Agent.update(server, &%{&1 | offline: false})

    :ok =
      ReplySentCopyWorker.perform(%Oban.Job{
        args: %{"outbox_id" => outgoing.id, "copy_attempt" => 1}
      })

    assert :ok = LocalSpool.reconcile()
    assert File.exists?(file(root, outgoing.imap_object_id))
    {:ok, opts} = Config.get()
    assert {:ok, :done} = Sync.run(opts, "Sent", "outgoing")
    assert :ok = LocalSpool.reconcile()
    refute File.exists?(file(root, outgoing.imap_object_id))
    refute File.exists?(file(root, original.imap_object_id))
    assert Repo.get!(IMAPObject, outgoing.imap_object_id).state == "deleted"
    assert Attachments.list_draft(draft.id) == []
    sent = Repo.get!(Outgoing, outgoing.id).sent_message_id
    assert [attachment] = Attachments.load(sent, :all)
    assert {:ok, _, payload} = Attachments.download(attachment.id, :all)
    assert payload == bytes()
    assert_receive {:smtp_payload, _}
    refute_receive {:smtp_payload, _}
  end

  test "queued, sending, unknown and failed attempts pin their local payload", %{
    draft: draft,
    root: root
  } do
    {:ok, draft} = Attachments.upload(draft, :all, "file.bin", bytes())
    {:ok, outgoing} = Outbox.enqueue(draft, :all, %{})
    past = DateTime.add(DateTime.utc_now(), -8 * 86400, :second)

    Repo.update_all(from(o in IMAPObject, where: o.id == ^outgoing.imap_object_id),
      set: [retired_at: past, delete_after: past]
    )

    for state <- ["queued", "sending", "unknown", "failed"] do
      Repo.update_all(from(o in Outgoing, where: o.id == ^outgoing.id), set: [state: state])
      assert :ok = LocalSpool.reconcile()
      assert File.exists?(file(root, outgoing.imap_object_id))
      assert Repo.get!(IMAPObject, outgoing.imap_object_id).state == "ready"
    end

    refute_receive {:smtp_payload, _}
  end

  test "a non-directory spool cannot confirm an upload or lose the draft text", %{
    draft: draft,
    root: root
  } do
    File.write!(root, "not a directory")

    assert {:error, :attachment_spool_unavailable} =
             Attachments.upload(draft, :all, "file.bin", bytes())

    assert Attachments.list_draft(draft.id) == []
    assert {:ok, unchanged} = Drafts.open("new", :all)
    assert unchanged.body == draft.body
    assert unchanged.lock_version == draft.lock_version
    refute Repo.exists?(Outgoing)
  end

  test "tampered files and symlinks are refused; cleanup never follows links", %{
    draft: draft,
    root: root
  } do
    {:ok, draft} = Attachments.upload(draft, :all, "file.bin", bytes())
    [attachment] = Attachments.list_draft(draft.id)
    path = file(root, attachment.imap_object_id)
    File.write!(path, "tampered")
    assert {:error, _} = Attachments.download(attachment.id, :all)
    outside = root <> "-outside"
    File.write!(outside, "KEEP")
    on_exit(fn -> File.rm(outside) end)
    File.rm!(path)
    File.ln_s!(outside, path)
    assert {:error, _} = Attachments.download(attachment.id, :all)
    {:ok, _} = Attachments.remove(draft, :all, attachment.id)
    past = DateTime.add(DateTime.utc_now(), -8 * 86400, :second)

    Repo.update_all(from(o in IMAPObject, where: o.id == ^attachment.imap_object_id),
      set: [delete_after: past, retired_at: past]
    )

    assert :ok = LocalSpool.reconcile()
    assert File.read!(outside) == "KEEP"
  end

  test "published reservations recover and removed orphans are eventually deleted", %{
    draft: draft,
    root: root
  } do
    {:ok, draft} = Attachments.upload(draft, :all, "file.bin", bytes())
    [attachment] = Attachments.list_draft(draft.id)

    Repo.update_all(from(o in IMAPObject, where: o.id == ^attachment.imap_object_id),
      set: [state: "reserved"]
    )

    assert :ok = LocalSpool.reconcile()
    assert Repo.get!(IMAPObject, attachment.imap_object_id).state == "ready"
    {:ok, _} = Attachments.remove(draft, :all, attachment.id)
    assert :ok = LocalSpool.reconcile()
    assert File.exists?(file(root, attachment.imap_object_id))
    past = DateTime.add(DateTime.utc_now(), -8 * 86400, :second)

    Repo.update_all(from(o in IMAPObject, where: o.id == ^attachment.imap_object_id),
      set: [delete_after: past, retired_at: past]
    )

    assert :ok = LocalSpool.reconcile()
    refute File.exists?(file(root, attachment.imap_object_id))
  end
end
