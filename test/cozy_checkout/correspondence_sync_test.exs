defmodule CozyCheckout.CorrespondenceSyncTest do
  use CozyCheckout.DataCase, async: false
  use Oban.Testing, repo: CozyCheckout.Repo
  alias CozyCheckout.Correspondence.{Config, Mailbox, Message, MIME, Occurrence, Sync}
  alias CozyCheckout.Correspondence
  alias CozyCheckout.Workers.{MailboxSyncWorker, MailboxPollWorker}
  import Ecto.Query
  alias CozyCheckout.Repo

  defmodule Adapter do
    def open(_opts, folder) do
      send(self(), {:opened, folder})
      {:ok, %{uid_validity: Process.get(:validity, 1), folder: folder}}
    end

    def close(_), do: send(self(), :closed)

    def fetch_batch(_, last_uid, since, limit, max_bytes) do
      send(self(), {:batch, last_uid, since, limit, max_bytes})
      Process.get(:batch, {:ok, %{entries: [], through: last_uid, more: false}})
    end

    def fetch(_, uid, _) do
      send(self(), {:fetched, uid})
      entry = Map.get(Process.get(:backfill_entries, %{}), uid) || Process.get(:retry_entry)
      {:ok, Map.put(entry, :uid, uid)}
    end
  end

  setup do
    previous_config = Application.get_env(:cozy_checkout, :mailbox_sync)
    previous_adapter = Application.get_env(:cozy_checkout, :imap_adapter)

    opts = [
      enabled: true,
      host: "imap.invalid",
      port: 993,
      username: "test-user",
      password: "test-secret",
      account: "test",
      inbox: "INBOX",
      sent: "Sent",
      since: "2026-01-01"
    ]

    Application.put_env(:cozy_checkout, :mailbox_sync, opts)
    Application.put_env(:cozy_checkout, :imap_adapter, Adapter)

    on_exit(fn ->
      restore(:mailbox_sync, previous_config)
      restore(:imap_adapter, previous_adapter)
    end)

    {:ok, opts: elem(Config.get(), 1)}
  end

  defp restore(key, nil), do: Application.delete_env(:cozy_checkout, key)
  defp restore(key, value), do: Application.put_env(:cozy_checkout, key, value)

  test "error visibility is durable, reversible and scoped, including errors beyond the displayed page",
       %{opts: opts} do
    mailbox =
      Repo.insert!(%Mailbox{
        account: opts[:account],
        folder: "INBOX",
        uid_validity: 1,
        import_since: opts[:since]
      })

    other =
      Repo.insert!(%Mailbox{
        account: "another-account",
        folder: "INBOX",
        uid_validity: 1,
        import_since: opts[:since]
      })

    errors =
      for uid <- 1..35 do
        Repo.insert!(%Occurrence{
          mailbox_id: mailbox.id,
          uid_validity: 1,
          uid: uid,
          error: "unsupported_charset",
          error_subject: "Unreadable #{uid}"
        })
      end

    unrelated =
      Repo.insert!(%Occurrence{
        mailbox_id: other.id,
        uid_validity: 1,
        uid: 1,
        error: "unsupported_charset"
      })

    {:ok, attrs} = MIME.decode(raw("Imported successfully"), "incoming", ~U[2026-12-02 12:00:00Z])
    {:ok, imported} = Correspondence.create_message(attrs)

    successful =
      Repo.insert!(%Occurrence{
        mailbox_id: mailbox.id,
        uid_validity: 1,
        uid: 36,
        message_id: imported.id
      })

    assert length(Sync.status().errors) == 30
    assert {{:ok, 35}, 1} = query_count(fn -> Sync.set_errors_hidden(:all, true) end)
    assert {status, 3} = query_count(&Sync.status/0)
    assert status.errors == []
    assert status.hidden_error_count == 35
    assert length(Sync.status(true).errors) == 30
    refute Repo.get!(Occurrence, unrelated.id).error_hidden
    refute Repo.get!(Occurrence, successful.id).error_hidden

    [first | _] = errors
    hidden = Repo.get!(Occurrence, first.id)
    assert hidden.error == first.error
    assert hidden.uid == first.uid
    assert hidden.error_subject == first.error_subject
    assert hidden.updated_at == first.updated_at
    assert {:ok, 1} = Sync.set_errors_hidden([first.id], false)
    assert [%{id: id}] = Sync.status().errors
    assert id == first.id
    assert {:ok, 35} = Sync.set_errors_hidden(:all, false)
    assert Sync.status().hidden_error_count == 0

    assert {:ok, 1} = Sync.set_errors_hidden([first.id], true)
    assert {:ok, _} = Sync.retry(first.id)
    refute Repo.get!(Occurrence, first.id).error_hidden
  end

  test "activation cutoff uses INTERNALDATE and reimport preserves local read state", %{
    opts: opts
  } do
    Repo.query!("UPDATE correspondence_read_activation SET activated_at = $1 WHERE id = 1", [
      ~N[2026-12-02 10:00:00]
    ])

    Repo.query!("UPDATE correspondence_work_activation SET activated_at = $1 WHERE id = 1", [
      ~N[2026-12-02 10:00:00]
    ])

    historic = %{entry(1, "Historie") | internal_date: ~U[2026-12-02 09:59:59Z]}
    recent = %{entry(2, "Nová") | internal_date: ~U[2026-12-02 10:00:00Z]}
    batch([historic, recent], 2)
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    messages = Repo.all(Message)
    old = Enum.find(messages, &(&1.text_body == "Historie"))
    new = Enum.find(messages, &(&1.text_body == "Nová"))
    refute old.unread
    assert new.unread
    assert Correspondence.mail_counts().needs_reply == 1

    assert {:ok, _} =
             CozyCheckout.Correspondence.Workflow.change(new.conversation_id, :all, %{
               work_state: "done"
             })

    assert Correspondence.mail_counts().unread == 1
    assert {:ok, _} = Correspondence.set_unread(new.id, nil, false)
    assert {:ok, :done} = Sync.run(opts, "Sent", "outgoing")
    Process.put(:validity, 2)
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    refute Repo.get!(Message, new.id).unread
    assert Repo.aggregate(Message, :count) == 2
    assert Correspondence.mail_counts().unread == 0
    assert Correspondence.mail_counts().needs_reply == 0
    assert {:ok, _} = Correspondence.set_unread(new.id, nil, true)
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    assert Repo.get!(Message, new.id).unread
    older = %{entry(3, "Dodatečná historie") | internal_date: ~U[2026-01-01 10:00:00Z]}
    batch([older], 3)
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    refute Repo.get_by!(Message, text_body: "Dodatečná historie").unread
    assert Correspondence.mail_counts().needs_reply == 0
  end

  test "bounded header backfill verifies content and preserves read state and irrelevance", %{
    opts: opts
  } do
    parent = entry(1, "Original parent")

    child =
      entry(2, "Original reply")
      |> Map.update!(:raw, fn raw ->
        raw
        |> String.replace(
          "Message-ID: <same@example.com>",
          "Message-ID: <reply@example.com>\r\nIn-Reply-To: <same@example.com>\r\nReferences: <same@example.com>"
        )
      end)

    batch([parent, child], 2)
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    messages = Repo.all(Message)
    original = Enum.find(messages, &(&1.text_body == "Original parent"))
    reply = Enum.find(messages, &(&1.text_body == "Original reply"))
    # Simulate the independent conversation identities produced for old data by migration.
    for message <- messages do
      conversation = Repo.insert!(%CozyCheckout.Correspondence.Conversation{})

      Repo.update!(
        Ecto.Changeset.change(message,
          conversation_id: conversation.id,
          thread_headers_loaded: false,
          reply_to: nil,
          to_recipients: nil,
          cc_recipients: nil,
          in_reply_to: [],
          reference_ids: []
        )
      )
    end

    Correspondence.mark_irrelevant(original.id)
    Correspondence.set_unread(reply.id, nil, true)
    Process.put(:backfill_entries, %{1 => parent, 2 => child})
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming", :backfill_headers)

    assert Repo.get!(Message, original.id).conversation_id ==
             Repo.get!(Message, reply.id).conversation_id

    assert Repo.get!(Message, reply.id).unread

    assert Repo.get_by!(CozyCheckout.Correspondence.Assignment, message_id: original.id).irrelevant

    assert Repo.aggregate(Message, :count) == 2
    assert Repo.get!(Message, reply.id).text_body == "Original reply"
    assert Repo.get!(Message, reply.id).thread_headers_loaded
    assert Repo.get!(Message, reply.id).reply_to == []
    assert is_list(Repo.get!(Message, reply.id).to_recipients)
    # A changed source cannot replace the local content or supplement unverified headers.
    Repo.update!(
      Ecto.Changeset.change(Repo.get!(Message, reply.id), thread_headers_loaded: false)
    )

    Process.put(:backfill_entries, %{2 => entry(2, "Different source content")})
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming", :backfill_headers)
    assert Repo.get!(Message, reply.id).thread_headers_error == "content_changed"
    assert Repo.get!(Message, reply.id).text_body == "Original reply"
    assert Repo.get!(Message, reply.id).unread
    Process.put(:validity, 2)
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming", :backfill_headers)
    assert Repo.get!(Message, reply.id).thread_headers_error == "content_changed"
  end

  test "reply metadata can be backfilled after threading was already initialized", %{opts: opts} do
    source = entry(1, "Original")
    batch([source], 1)
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    message = Repo.one!(Message)

    Repo.update!(
      Ecto.Changeset.change(message, reply_to: nil, to_recipients: nil, cc_recipients: nil)
    )

    Process.put(:backfill_entries, %{1 => source})
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming", :backfill_headers)
    updated = Repo.get!(Message, message.id)
    assert updated.reply_to == []
    assert is_list(updated.to_recipients)
    assert updated.conversation_id == message.conversation_id
    assert updated.text_body == message.text_body
    assert updated.content_fingerprint == message.content_fingerprint
    assert updated.unread == message.unread
  end

  test "header backfill is limited to twenty current-generation source messages", %{opts: opts} do
    entries =
      for uid <- 1..21 do
        entry(uid, "Body #{uid}")
        |> Map.update!(
          :raw,
          &String.replace(&1, "<same@example.com>", "<mail#{uid}@example.com>")
        )
      end

    batch(entries, 21)
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    Repo.update_all(Message, set: [thread_headers_loaded: false])
    Process.put(:backfill_entries, Map.new(entries, &{&1.uid, &1}))
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming", :backfill_headers)
    assert Repo.aggregate(from(m in Message, where: m.thread_headers_loaded), :count) == 20
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming", :backfill_headers)
    assert Repo.aggregate(from(m in Message, where: m.thread_headers_loaded), :count) == 21
  end

  test "idempotent import, copies, UIDVALIDITY reset and Message-ID collisions", %{opts: opts} do
    batch([entry(1, "První")], 1)
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    mail = Repo.one!(Message)
    assert mail.text_body == "První"
    assert mail.direction == "incoming"
    assert {:ok, _} = Correspondence.assign_message(mail.id, nil, "Ruční odpojení")
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    assert Repo.aggregate(Message, :count) == 1
    assert {:ok, :done} = Sync.run(opts, "Sent", "outgoing")
    assert Repo.aggregate(Message, :count) == 1
    assert Repo.aggregate(Occurrence, :count) == 2
    Process.put(:validity, 2)
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    assert Repo.aggregate(Message, :count) == 1
    assert Repo.aggregate(Occurrence, :count) == 3
    assert_received {:batch, 0, ~D[2026-01-01], 20, 2_000_000}
    batch([entry(2, "Jiný obsah stejného Message-ID")], 2)
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    assert Repo.aggregate(Message, :count) == 2

    assert Repo.get_by!(CozyCheckout.Correspondence.Assignment, message_id: mail.id).booking_id ==
             nil

    assert Repo.get_by!(CozyCheckout.Correspondence.Assignment, message_id: mail.id).source ==
             "manual"
  end

  test "reimport preserves explicit irrelevance", %{opts: opts} do
    batch([entry(1, "Nesouvisející")], 1)
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    mail = Repo.one!(Message)
    assert {:ok, _} = Correspondence.mark_irrelevant(mail.id)
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    assert Repo.get_by!(CozyCheckout.Correspondence.Assignment, message_id: mail.id).irrelevant
    assert Correspondence.list_messages(nil).entries == []
    assert Repo.aggregate(Message, :count) == 1
  end

  test "without Message-ID duplicates survive rescans without multiplying", %{opts: opts} do
    raw = raw("Bez identifikátoru") |> String.replace("Message-ID: <same@example.com>\r\n", "")
    batch([%{uid: 1, raw: raw, internal_date: ~U[2026-12-02 12:00:00Z]}], 1)
    Sync.run(opts, "INBOX", "incoming")
    Sync.run(opts, "Sent", "outgoing")
    assert Repo.aggregate(Message, :count) == 1
    assert Repo.one!(Message).message_id_header == nil
  end

  test "failed transaction and network failure preserve cursor; retry resumes", %{opts: opts} do
    batch([entry(1, "Uložená")], 1)
    Sync.run(opts, "INBOX", "incoming")
    batch([entry(2, "Neuložená"), entry("invalid-uid", "Vyvolá chybu ukládání")], 3)
    assert {:error, :mailbox_sync_failed} = Sync.run(opts, "INBOX", "incoming")
    assert Repo.aggregate(Message, :count) == 1
    mailbox = Repo.get_by!(Mailbox, folder: "INBOX")
    assert mailbox.last_uid == 1
    assert mailbox.last_error == "sync_exception"
    Process.put(:batch, {:error, :disconnected})
    assert {:error, :mailbox_sync_failed} = Sync.run(opts, "INBOX", "incoming")
    assert Repo.get!(Mailbox, mailbox.id).last_uid == 1
    batch([entry(2, "Obnovená")], 2)
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    assert Repo.get!(Mailbox, mailbox.id).last_uid == 2
    assert Repo.get!(Mailbox, mailbox.id).last_error == nil
  end

  test "malformed and oversized messages do not block later messages and can be retried", %{
    opts: opts
  } do
    batch(
      [
        %{uid: 1, raw: "broken", internal_date: nil},
        %{uid: 2, error: "message_too_large"},
        entry(3, "Dobrá")
      ],
      3
    )

    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    assert Repo.aggregate(Message, :count) == 1
    assert Repo.get_by!(Mailbox, folder: "INBOX").last_uid == 3
    assert length(Sync.status().errors) == 2
    occurrence = Repo.get_by!(Occurrence, uid: 1)
    assert occurrence.error == "invalid_mime"
    assert {:ok, _} = Sync.retry(occurrence.id)
    Process.put(:retry_entry, entry(1, "Opravená"))
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming", occurrence.id)
    assert Repo.get!(Occurrence, occurrence.id).error == nil
    assert Repo.get!(Occurrence, occurrence.id).error_sender == nil
    assert Repo.get!(Occurrence, occurrence.id).error_subject == nil
    assert Repo.aggregate(Message, :count) == 2
    assert Repo.get_by!(Mailbox, folder: "INBOX").last_uid == 3
    Process.put(:validity, 2)
    assert {:error, _} = Sync.run(opts, "INBOX", "incoming", occurrence.id)
  end

  test "specific decoding categories survive persistence and retry", %{opts: opts} do
    raw = raw("Text") |> String.replace("charset=UTF-8", "charset=unknown")
    batch([%{uid: 1, raw: raw, internal_date: ~U[2026-12-02 12:00:00Z]}], 1)
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    occurrence = Repo.get_by!(Occurrence, uid: 1)
    assert occurrence.error == "unsupported_charset"
    assert occurrence.error_sender =~ "school@example.com"
    assert occurrence.error_subject != nil

    assert Enum.find(Sync.status().errors, &(&1.id == occurrence.id)).sender ==
             occurrence.error_sender

    Process.put(:retry_entry, entry(1, "Opravená zpráva"))
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming", occurrence.id)
    assert Repo.get!(Occurrence, occurrence.id).error == nil
    assert Repo.get!(Occurrence, occurrence.id).error_sender == nil
    assert Repo.get!(Occurrence, occurrence.id).error_subject == nil
    assert Repo.one!(Message).text_body == "Opravená zpráva"
  end

  test "retry imports invalid UTF-8 with a durable warning instead of blocking the message", %{
    opts: opts
  } do
    batch([%{uid: 1, raw: "broken", internal_date: nil}], 1)
    Sync.run(opts, "INBOX", "incoming")
    occurrence = Repo.get_by!(Occurrence, uid: 1)

    corrupt =
      raw(Base.encode64("Text " <> <<255>>))
      |> String.replace("charset=UTF-8", "charset=UTF-8\r\nContent-Transfer-Encoding: base64")

    Process.put(:retry_entry, %{uid: 1, raw: corrupt, internal_date: ~U[2026-12-02 12:00:00Z]})
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming", occurrence.id)
    assert Repo.get!(Occurrence, occurrence.id).error == nil
    assert Repo.get!(Occurrence, occurrence.id).error_sender == nil
    assert Repo.get!(Occurrence, occurrence.id).error_subject == nil
    message = Repo.one!(Message)
    assert message.encoding_repaired
    assert message.text_body == "Text �"
    assert hd(Correspondence.list_messages(nil).entries).encoding_repaired
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming", occurrence.id)
    assert Repo.aggregate(Message, :count) == 1
  end

  test "worker schedules only configured folders with no credentials and continues bounded batches",
       %{opts: opts} do
    assert :ok = MailboxPollWorker.perform(%Oban.Job{args: %{}})
    jobs = all_enqueued(worker: MailboxSyncWorker)
    assert Enum.sort(Enum.map(jobs, & &1.args["folder"])) == ["INBOX", "Sent"]
    assert Enum.all?(jobs, &(Map.keys(&1.args) |> Enum.sort() == ["account", "folder"]))
    batch([entry(1, "Dávka")], 1, true)

    assert {:snooze, 1} =
             MailboxSyncWorker.perform(%Oban.Job{
               args: %{"account" => "test", "folder" => "INBOX"}
             })

    assert Repo.get_by!(Mailbox, folder: "INBOX").caught_up == false

    assert {:discard, _} =
             MailboxSyncWorker.perform(%Oban.Job{
               args: %{"account" => "test", "folder" => "Forbidden"}
             })

    batch([], 1)
    assert {:ok, :done} = Sync.run(Keyword.put(opts, :since, ~D[2025-01-01]), "INBOX", "incoming")
    assert_received {:batch, 0, ~D[2025-01-01], 20, 2_000_000}
  end

  test "progress combines job activity, counts and failures with a fixed query budget", %{
    opts: opts
  } do
    batch([entry(1, "První"), %{uid: 2, error: "message_too_large"}], 2)
    Sync.run(opts, "INBOX", "incoming")
    Sync.run(opts, "Sent", "outgoing")
    running = MailboxSyncWorker.new(%{account: "test", folder: "INBOX"}) |> Oban.insert!()
    retrying = MailboxSyncWorker.new(%{account: "test", folder: "Sent"}) |> Oban.insert!()

    Repo.update!(
      Ecto.Changeset.change(running, state: "executing", attempted_at: DateTime.utc_now())
    )

    Repo.update!(
      Ecto.Changeset.change(retrying,
        state: "retryable",
        scheduled_at: DateTime.add(DateTime.utc_now(), 60)
      )
    )

    {status, queries} = query_count(&Sync.status/0)
    assert queries == 3
    inbox = Enum.find(status.mailboxes, &(&1.folder == "INBOX"))
    sent = Enum.find(status.mailboxes, &(&1.folder == "Sent"))
    assert inbox.activity == :running
    assert sent.activity == :retrying
    assert inbox.imported_count == 1
    assert inbox.error_count == 1
    assert sent.next_attempt_at != nil
    batch(Enum.map(3..22, &entry(&1, "Zpráva #{&1}")), 22)
    Sync.run(opts, "INBOX", "incoming")
    {status, queries} = query_count(&Sync.status/0)
    assert queries == 3
    assert Enum.find(status.mailboxes, &(&1.folder == "INBOX")).imported_count == 21
    Repo.update!(Ecto.Changeset.change(Repo.get!(Oban.Job, running.id), state: "completed"))
    assert Enum.find(Sync.status().mailboxes, &(&1.folder == "INBOX")).activity == :complete

    Repo.update!(
      Ecto.Changeset.change(Repo.get!(Oban.Job, running.id),
        state: "discarded",
        attempted_at: DateTime.add(DateTime.utc_now(), 1)
      )
    )

    assert Enum.find(Sync.status().mailboxes, &(&1.folder == "INBOX")).activity == :failed
  end

  test "queued folders are visible before their first worker creates a mailbox" do
    Sync.enqueue()
    status = Sync.status()
    assert length(status.mailboxes) == 2
    assert Enum.all?(status.mailboxes, &(&1.activity == :queued and &1.imported_count == 0))
  end

  defp query_count(fun) do
    key = {__MODULE__, make_ref()}
    owner = self()

    :telemetry.attach(
      key,
      [:cozy_checkout, :repo, :query],
      fn _, _, _, _ ->
        if self() == owner, do: Process.put(key, Process.get(key, 0) + 1)
      end,
      nil
    )

    try do
      result = fun.()
      {result, Process.get(key, 0)}
    after
      :telemetry.detach(key)
      Process.delete(key)
    end
  end

  test "failure logs retain a safe category but discard untrusted error details", %{opts: opts} do
    import ExUnit.CaptureLog
    Process.put(:batch, {:error, :imap_login_failed})
    log = capture_log(fn -> assert {:error, _} = Sync.run(opts, "INBOX", "incoming") end)
    assert log =~ "category=imap_login_failed"
    assert Repo.get_by!(Mailbox, folder: "INBOX").last_error == "imap_login_failed"
    Process.put(:batch, {:error, "password=test-secret message=private-body"})
    log = capture_log(fn -> assert {:error, _} = Sync.run(opts, "INBOX", "incoming") end)
    assert log =~ "category=sync_failed"
    refute log =~ "test-secret"
    refute log =~ "private-body"
    batch([entry("invalid-uid", "private-body")], 1)
    log = capture_log(fn -> assert {:error, _} = Sync.run(opts, "INBOX", "incoming") end)
    assert log =~ "category=sync_exception"
    assert log =~ "exception=Ecto."
    assert log =~ "location=CozyCheckout.Correspondence.Sync."
    refute log =~ "private-body"
  end

  test "missing configuration disables all mailbox access" do
    Application.put_env(:cozy_checkout, :mailbox_sync, enabled: true)
    assert :disabled = Config.get()
    assert :disabled = Sync.enqueue()
    assert :ok = MailboxPollWorker.perform(%Oban.Job{args: %{}})
    refute_received {:opened, _}
    assert Sync.status().enabled == false
  end

  test "MIME decodes encoded headers, legacy Czech/Polish charset, HTML and attachments" do
    text = "Příjezd školy, Łódź"
    encoded = Codepagex.from_string!(text, :iso_8859_2) |> Base.encode64()

    mime =
      "From: =?UTF-8?B?xaBrb2xh?= <school@example.com>\r\nTo: House <house@example.com>\r\nDate: Wed, 02 Dec 2026 12:00:00 +0000\r\nSubject: =?UTF-8?B?UMWZw61qZXpk?=\r\nContent-Type: multipart/mixed; boundary=outer\r\n\r\n--outer\r\nContent-Type: multipart/alternative; boundary=inner\r\n\r\n--inner\r\nContent-Type: text/plain; charset=ISO-8859-2\r\nContent-Transfer-Encoding: base64\r\n\r\n#{encoded}\r\n--inner\r\nContent-Type: text/html; charset=UTF-8\r\n\r\n<p>HTML fallback</p>\r\n--inner--\r\n--outer\r\nContent-Type: application/pdf\r\nContent-Disposition: attachment; filename=test.pdf\r\nContent-Transfer-Encoding: base64\r\n\r\nUERG\r\n--outer--\r\n"

    assert {:ok, attrs} = MIME.decode(mime, "incoming", nil)
    assert attrs.text_body == text
    assert attrs.subject == "Příjezd"
    assert attrs.has_attachments
    refute attrs.text_body =~ "PDF"

    html =
      raw("<p>Ahoj &amp; vítejte</p><img src=https://tracker.invalid/x><script>evil()</script>")
      |> String.replace("text/plain", "text/html")

    assert {:ok, attrs} = MIME.decode(html, "outgoing", nil)
    assert attrs.text_body =~ "Ahoj & vítejte"
    refute attrs.text_body =~ "tracker"
    refute attrs.text_body =~ "evil"
  end

  test "Windows-1250 and missing Date fallback" do
    text = "Příjezd školy"

    encoded =
      CozyCheckout.Correspondence.Encodings.from_string!(text, :windows_1250) |> Base.encode64()

    mime =
      raw(encoded)
      |> String.replace(
        "charset=UTF-8",
        "charset=windows-1250\r\nContent-Transfer-Encoding: base64"
      )

    assert {:ok, attrs} = MIME.decode(mime, "incoming", nil)
    assert attrs.text_body == text
    undated = raw("Bez data") |> String.replace("Date: Wed, 02 Dec 2026 12:00:00 +0000\r\n", "")
    assert {:ok, attrs} = MIME.decode(undated, "incoming", ~U[2026-12-01 09:00:00Z])
    assert attrs.sent_at == ~U[2026-12-01 09:00:00Z]
    assert {:error, "invalid_headers"} = MIME.decode(undated, "incoming", nil)
  end

  defp batch(entries, through, more \\ false),
    do: Process.put(:batch, {:ok, %{entries: entries, through: through, more: more}})

  defp entry(uid, text), do: %{uid: uid, raw: raw(text), internal_date: ~U[2026-12-02 12:00:00Z]}

  defp raw(text),
    do:
      "From: School <school@example.com>\r\nTo: house@example.com\r\nDate: Wed, 02 Dec 2026 12:00:00 +0000\r\nMessage-ID: <same@example.com>\r\nSubject: Pobyt\r\nContent-Type: text/plain; charset=UTF-8\r\n\r\n#{text}\r\n"
end
