defmodule CozyCheckout.CorrespondenceOutboxTest do
  use CozyCheckout.DataCase, async: false
  import Ecto.Query
  alias CozyCheckout.{Correspondence, Repo}

  alias CozyCheckout.Correspondence.{
    Assignment,
    Conversation,
    Draft,
    Drafts,
    Message,
    MIME,
    Occurrence,
    Outbox,
    Outgoing,
    ReplyConfig,
    SMTP,
    Sync
  }

  alias CozyCheckout.Workers.ReplySendWorker

  defmodule Transport do
    def deliver(outgoing, config) do
      send(Application.fetch_env!(:cozy_checkout, :reply_test_owner), {:smtp, outgoing, config})

      case Application.get_env(:cozy_checkout, :reply_test_result, :accepted) do
        :block ->
          receive do
            :release -> :accepted
          end

        :raise ->
          raise "secret server response and credentials must never be logged"

        result ->
          result
      end
    end
  end

  defmodule SMTPClient do
    def send_blocking(envelope, options) do
      send(
        Application.fetch_env!(:cozy_checkout, :reply_test_owner),
        {:smtp_client, envelope, options}
      )

      Application.get_env(:cozy_checkout, :smtp_client_result, "accepted receipt")
    end
  end

  defmodule ImportAdapter do
    def open(_, folder), do: {:ok, %{uid_validity: 11, folder: folder}}
    def close(_), do: :ok

    def fetch_batch(_, _, _, _, _) do
      entry = Application.fetch_env!(:cozy_checkout, :reply_import_entry)
      {:ok, %{entries: [entry], through: entry.uid, more: false}}
    end
  end

  setup do
    keys = [
      :mailbox_smtp,
      :reply_transport,
      :reply_test_owner,
      :reply_test_result,
      :smtp_client,
      :smtp_client_result,
      :imap_adapter,
      :reply_import_entry
    ]

    previous = Map.new(keys, &{&1, Application.fetch_env(:cozy_checkout, &1)})

    Application.put_env(:cozy_checkout, :mailbox_smtp,
      enabled: true,
      host: "smtp.example.org",
      port: 465,
      username: "house@example.org",
      password: "test-only",
      from: "house@example.org",
      security: "ssl",
      account: "primary"
    )

    Application.put_env(:cozy_checkout, :reply_transport, Transport)
    Application.put_env(:cozy_checkout, :reply_test_owner, self())
    Application.put_env(:cozy_checkout, :reply_test_result, :accepted)

    on_exit(fn ->
      Enum.each(previous, fn {key, value} ->
        case value do
          {:ok, value} -> Application.put_env(:cozy_checkout, key, value)
          :error -> Application.delete_env(:cozy_checkout, key)
        end
      end)
    end)

    {:ok, source} =
      Correspondence.create_message(%{
        direction: "incoming",
        sent_at: DateTime.utc_now(),
        sender: %{"address" => "school@example.org"},
        recipients: [%{"address" => "house@example.org"}],
        subject: Ecto.UUID.generate(),
        text_body: "Source question",
        normalized_message_id: Ecto.UUID.generate() <> "@school.org",
        reference_ids: ["ancestor@school.org"],
        reply_to: [],
        to_recipients: [],
        cc_recipients: []
      })

    {:ok, draft} = Drafts.open(source.id, :all)
    %{source: source, draft: draft}
  end

  defp attrs,
    do: %{
      "to" => "school@example.org",
      "cc" => "copy@example.org",
      "subject" => "Re: Příjezd školy",
      "body" => "Dobrý den,\nčeská odpověď.",
      "signature" => "Jindřichův dům"
    }

  defp enqueue(draft), do: Outbox.enqueue(draft, :all, attrs())

  defp deliver(outgoing, attempt \\ nil),
    do:
      ReplySendWorker.perform(%Oban.Job{
        args: %{"outbox_id" => outgoing.id, "attempt" => attempt || outgoing.attempt}
      })

  test "empty and placeholder-only subjects have a dedicated validation error", %{draft: draft} do
    for subject <- ["", "  ", "Re: ", "RE: Fwd: "] do
      assert {:error, :missing_subject} =
               Outbox.enqueue(draft, :all, Map.put(attrs(), "subject", subject))
    end

    assert Repo.aggregate(Outgoing, :count) == 0
  end

  test "new email uses the durable outbox without reply headers or a fabricated source" do
    {:ok, draft} = Drafts.open("new", :all)
    assert {:ok, queued} = Outbox.enqueue(draft, :all, attrs())
    assert is_nil(queued.source_message_id)
    refute queued.raw =~ "In-Reply-To:"
    refute queued.raw =~ "References:"
    assert {:ok, same} = Outbox.enqueue(draft, :all, attrs())
    assert same.id == queued.id
    refute Outbox.visible?(queued, Ecto.UUID.generate())
    assert {:error, :unavailable} = Outbox.retry(queued.id, Ecto.UUID.generate())
    assert deliver(queued) == :ok
    sent = Repo.get!(Outgoing, queued.id)
    assert sent.state == "accepted"
    assert sent.sent_message_id
    assert length(Outbox.history("new", :all)) == 1
    assert Repo.get!(Message, sent.sent_message_id).direction == "outgoing"
  end

  test "booking compose prepopulates the guest and preserves explicit booking assignment" do
    guest =
      Repo.insert!(%CozyCheckout.Guests.Guest{name: "Nová zpráva", email: "guest@example.org"})

    booking =
      Repo.insert!(%CozyCheckout.Bookings.Booking{
        guest_id: guest.id,
        check_in_date: ~D[2026-12-10],
        status: "upcoming"
      })

    {:ok, draft} = Drafts.open("new", booking.id)
    assert draft.to == guest.email
    assert {:error, :unavailable} = Drafts.save(draft, :all, %{body: "Wrong scope"})
    assert {:ok, queued} = Outbox.enqueue(draft, booking.id, attrs())
    assert queued.booking_id == booking.id
    assert deliver(queued) == :ok
    sent = Repo.get!(Outgoing, queued.id)
    assert Repo.get_by!(Assignment, message_id: sent.sent_message_id).booking_id == booking.id
    assert Outbox.visible?(sent, booking.id)
    assert {:error, :unavailable} = Outbox.resolve(sent.id, Ecto.UUID.generate(), :accepted)
  end

  test "explicit confirmation freezes exact MIME and creates one durable job despite double clicks",
       %{draft: draft, source: source} do
    before = Repo.get!(Message, source.id)
    assert {:ok, queued} = enqueue(draft)
    assert queued.state == "queued"

    refute Enum.find(
             CozyCheckout.Correspondence.Conversations.list(:all).entries,
             &(&1.id == source.conversation_id)
           ).has_draft

    assert queued.body == attrs()["body"] <> "\n\n" <> attrs()["signature"]
    assert queued.raw =~ "In-Reply-To: <#{source.normalized_message_id}>"
    assert queued.raw =~ "ancestor@school.org"
    assert queued.raw =~ queued.message_id_header
    assert {:ok, decoded} = MIME.decode(queued.raw, "outgoing", queued.inserted_at)
    assert decoded.subject == attrs()["subject"]
    assert decoded.text_body == queued.body
    assert decoded.content_fingerprint == queued.content_fingerprint
    assert {:ok, same} = Outbox.enqueue(draft, :all, Map.put(attrs(), "body", "Late edit"))
    assert same.id == queued.id
    assert Repo.aggregate(Outgoing, :count) == 1

    assert Repo.aggregate(
             from(j in Oban.Job, where: j.worker == "CozyCheckout.Workers.ReplySendWorker"),
             :count
           ) == 1

    assert {:error, :frozen} =
             Drafts.save(Repo.get!(Draft, draft.id), :all, %{body: "Change frozen content"})

    assert {:error, :pending_reply} = Drafts.discard(Repo.get!(Draft, draft.id), :all)
    assert Repo.get!(Message, source.id) == before
    assert Repo.aggregate(Message, :count) == 1
  end

  test "empty, injected, missing template and invalid address data do not create an outbox", %{
    draft: draft
  } do
    for invalid <- [
          Map.put(attrs(), "to", "bad\r\nBcc: other@example.org"),
          Map.put(attrs(), "subject", "x\r\nBcc: other@example.org"),
          Map.put(attrs(), "body", "{{arrival_time}}"),
          Map.put(attrs(), "signature", "{{unknown}}"),
          Map.put(attrs(), "to", ""),
          Map.put(attrs(), "body", "")
        ] do
      assert {:error, _} = Outbox.enqueue(draft, :all, invalid)
    end

    assert Repo.aggregate(Outgoing, :count) == 0
    assert Repo.get!(Draft, draft.id).body == ""
  end

  test "stale draft, scope and irrelevance are revalidated before freezing", %{
    draft: draft,
    source: source
  } do
    assert {:error, :unavailable} = Outbox.enqueue(draft, Ecto.UUID.generate(), attrs())
    assert {:ok, _} = Drafts.save(draft, :all, %{body: "Another operator"})
    assert {:error, :stale_draft} = enqueue(draft)
    assert {:ok, _} = Correspondence.mark_irrelevant(source.id)
    assert {:error, :unavailable} = enqueue(Repo.get!(Draft, draft.id))
  end

  test "accepted reply appears once in its source conversation and does not change read or work state",
       %{draft: draft, source: source} do
    {:ok, queued} = enqueue(draft)
    original = Repo.get!(Message, source.id)
    work = Repo.get!(Conversation, source.conversation_id)
    assert :ok = deliver(queued)
    assert_receive {:smtp, _, _}
    accepted = Repo.get!(Outgoing, queued.id)
    assert accepted.state == "accepted"
    assert accepted.sent_message_id
    sent = Repo.get!(Message, accepted.sent_message_id)
    assert sent.direction == "outgoing"
    refute sent.unread
    assert sent.conversation_id == source.conversation_id
    assert sent.text_body == queued.body
    assert Repo.get!(Message, source.id) == original
    assert Repo.get!(Conversation, source.conversation_id).work_state == work.work_state
    assert :ok = deliver(queued)
    refute_receive {:smtp, _, _}
    assert Repo.aggregate(Message, :count) == 2
  end

  test "concurrent duplicate workers cannot enter SMTP twice", %{draft: draft} do
    {:ok, queued} = enqueue(draft)
    Application.put_env(:cozy_checkout, :reply_test_result, :block)
    task = Task.async(fn -> deliver(queued) end)
    assert_receive {:smtp, _, _}, 2000
    assert :ok = deliver(queued)
    refute_receive {:smtp, _, _}
    send(task.pid, :release)
    assert :ok = Task.await(task)
    assert Repo.get!(Outgoing, queued.id).state == "accepted"
  end

  test "unknown and transport exceptions never resend automatically; operator can confirm nonacceptance",
       %{draft: draft} do
    {:ok, queued} = enqueue(draft)
    Application.put_env(:cozy_checkout, :reply_test_result, :raise)
    assert :ok = deliver(queued)
    assert_receive {:smtp, _, _}
    assert Repo.get!(Outgoing, queued.id).state == "unknown"
    assert {:error, :not_retryable} = Outbox.retry(queued.id, :all)
    assert :ok = deliver(queued)
    refute_receive {:smtp, _, _}
    assert {:ok, _} = Outbox.resolve(queued.id, :all, :not_sent)
    assert {:ok, retried} = Outbox.retry(queued.id, :all)
    assert retried.attempt == 2
    assert :ok = deliver(queued)
    refute_receive {:smtp, _, _}
    Application.put_env(:cozy_checkout, :reply_test_result, :accepted)
    assert :ok = deliver(retried)
    assert_receive {:smtp, %{raw: raw}, _}
    assert raw == queued.raw
    assert Repo.get!(Outgoing, queued.id).state == "accepted"
  end

  test "definite rejection offers explicit retry without mutating the snapshot", %{draft: draft} do
    {:ok, queued} = enqueue(draft)
    Application.put_env(:cozy_checkout, :reply_test_result, {:failed, "smtp_rejected"})
    assert :ok = deliver(queued)
    assert_receive {:smtp, _, _}
    assert Repo.get!(Outgoing, queued.id).state == "failed"
    assert {:error, :unavailable} = Outbox.retry(queued.id, Ecto.UUID.generate())
    assert {:ok, retry} = Outbox.retry(queued.id, :all)
    assert retry.raw == queued.raw
    assert retry.message_id_header == queued.message_id_header
  end

  test "missing or changed SMTP identity does not send", %{draft: draft} do
    config = Application.fetch_env!(:cozy_checkout, :mailbox_smtp)
    Application.put_env(:cozy_checkout, :mailbox_smtp, Keyword.put(config, :enabled, false))
    assert {:error, :not_configured} = enqueue(draft)
    Application.put_env(:cozy_checkout, :mailbox_smtp, config)
    {:ok, queued} = enqueue(draft)

    Application.put_env(
      :cozy_checkout,
      :mailbox_smtp,
      Keyword.put(config, :from, "changed@example.org")
    )

    assert :ok = deliver(queued)
    refute_receive {:smtp, _, _}
    assert Repo.get!(Outgoing, queued.id).error_category == "identity_changed"
    assert {:error, :identity_changed} = Outbox.retry(queued.id, :all)
  end

  test "later server copies link to the local reply and preserve a manual booking decision", %{
    draft: draft
  } do
    guest =
      %CozyCheckout.Guests.Guest{}
      |> CozyCheckout.Guests.Guest.changeset(%{name: "Reply school"})
      |> Repo.insert!()

    booking =
      %CozyCheckout.Bookings.Booking{}
      |> CozyCheckout.Bookings.Booking.changeset(%{
        guest_id: guest.id,
        check_in_date: ~D[2027-01-01],
        check_out_date: ~D[2027-01-03],
        status: "upcoming"
      })
      |> Repo.insert!()

    Correspondence.assign_message(draft.message_id, booking.id)
    {:ok, queued} = enqueue(draft)
    :ok = deliver(queued)
    accepted = Repo.get!(Outgoing, queued.id)
    assert Repo.get_by!(Assignment, message_id: accepted.sent_message_id).booking_id == booking.id
    import_copy(queued, 1)
    imported = Repo.get!(Outgoing, queued.id)
    assert imported.copy_seen_at
    assert imported.sent_message_id == accepted.sent_message_id
    assert Repo.aggregate(Message, :count) == 2
    Correspondence.assign_message(accepted.sent_message_id, nil)
    import_copy(queued, 2)
    assert Repo.aggregate(Message, :count) == 2
    assert Repo.aggregate(Occurrence, :count) == 2
    assert Repo.get_by!(Assignment, message_id: accepted.sent_message_id).booking_id == nil
  end

  test "copy arriving before SMTP result confirms acceptance without sending again", %{
    draft: draft
  } do
    {:ok, queued} = enqueue(draft)
    assert {:ok, {_, _}} = Outbox.claim(queued.id, 1)
    import_copy(queued, 1)
    assert Repo.get!(Outgoing, queued.id).result_source == "imap_copy"
    assert {:ok, result} = Outbox.finish(queued.id, 1, {:unknown, "timeout"})
    assert result.state == "accepted"
    assert Repo.aggregate(Message, :count) == 2
    assert :ok = deliver(queued)
    refute_receive {:smtp, _, _}
  end

  test "interrupted attempts become unknown after five minutes and copies can reconcile them", %{
    draft: draft
  } do
    {:ok, queued} = enqueue(draft)
    {:ok, _} = Outbox.claim(queued.id, 1)

    Repo.update_all(from(o in Outgoing, where: o.id == ^queued.id),
      set: [started_at: DateTime.add(DateTime.utc_now(), -400, :second)]
    )

    assert {:ok, :done} = Outbox.reconcile()
    assert Repo.get!(Outgoing, queued.id).state == "unknown"
    assert :ok = deliver(queued)
    refute_receive {:smtp, _, _}
    import_copy(queued, 1)
    assert Repo.get!(Outgoing, queued.id).state == "accepted"
  end

  test "a late exact copy overrides an earlier manual nonacceptance decision", %{draft: draft} do
    {:ok, queued} = enqueue(draft)
    {:ok, _} = Outbox.claim(queued.id, 1)
    Outbox.finish(queued.id, 1, {:unknown, "timeout"})
    Outbox.resolve(queued.id, :all, :not_sent)
    import_copy(queued, 1)
    assert Repo.get!(Outgoing, queued.id).state == "accepted"
    assert {:error, :not_retryable} = Outbox.retry(queued.id, :all)
    refute_receive {:smtp, _, _}
  end

  test "a late exact copy cancels a queued retry before it can enter SMTP", %{draft: draft} do
    {:ok, queued} = enqueue(draft)
    {:ok, _} = Outbox.claim(queued.id, 1)
    Outbox.finish(queued.id, 1, {:unknown, "timeout"})
    Outbox.resolve(queued.id, :all, :not_sent)
    {:ok, retry} = Outbox.retry(queued.id, :all)
    import_copy(queued, 1)
    assert Repo.get!(Outgoing, queued.id).state == "accepted"
    assert :ok = deliver(retry)
    refute_receive {:smtp, _, _}
  end

  test "operator-confirmed acceptance is distinguished from SMTP acceptance", %{draft: draft} do
    {:ok, queued} = enqueue(draft)
    {:ok, _} = Outbox.claim(queued.id, 1)
    Outbox.finish(queued.id, 1, {:unknown, "timeout"})
    assert {:ok, confirmed} = Outbox.resolve(queued.id, :all, :accepted)
    assert confirmed.state == "accepted"
    assert confirmed.result_source == "manual_admin_pin"
    assert confirmed.sent_message_id
  end

  test "HTML snapshot survives settings changes, retry, materialization and verified copies", %{
    draft: draft
  } do
    attrs =
      Map.drop(attrs(), ["body", "signature"])
      |> Map.merge(%{
        "body_html" => "<p><strong>Hello</strong></p>",
        "signature_html" => "<p><em>House</em></p>"
      })

    {:ok, queued} = Outbox.enqueue(draft, :all, attrs)
    raw = queued.raw
    html = queued.html_body

    {:ok, _} =
      CozyCheckout.Correspondence.Settings.save(CozyCheckout.Correspondence.Settings.get!(), %{
        signature_html: "<p>New house</p>"
      })

    {:ok, _} = Outbox.claim(queued.id, 1)
    {:ok, _} = Outbox.finish(queued.id, 1, {:failed, "smtp_rejected"})
    {:ok, retried} = Outbox.retry(queued.id, :all)
    assert retried.raw == raw
    assert retried.html_body == html
    :ok = deliver(retried)
    local = Repo.get!(Message, Repo.get!(Outgoing, queued.id).sent_message_id)
    assert local.html_body == html
    assert Correspondence.get_body!(local.id, :all) == "Hello\n\nHouse"
    assert Correspondence.get_content!(local.id, :all).html == html
    import_copy(retried, 1)
    assert Repo.get!(Message, local.id).html_body == html
    assert Repo.aggregate(Message, :count) == 2
  end

  test "Message-ID plus identical text but changed HTML does not gain trusted formatting", %{
    draft: draft
  } do
    {:ok, queued} =
      Outbox.enqueue(
        draft,
        :all,
        Map.merge(attrs(), %{"body_html" => "<p><strong>Hello</strong></p>"})
      )

    :ok = deliver(queued)

    {type, subtype, headers, params, [plain, {ht, hs, hh, hp, html}]} =
      :mimemail.decode(queued.raw, encoding: :none)

    html = html |> String.replace("<strong>", "<em>") |> String.replace("</strong>", "</em>")

    changed = %{
      queued
      | raw: :mimemail.encode({type, subtype, headers, params, [plain, {ht, hs, hh, hp, html}]})
    }

    {:ok, decoded} = MIME.decode(changed.raw, "outgoing", queued.inserted_at)
    refute decoded.content_fingerprint == queued.content_fingerprint
    assert decoded.text_body == queued.body
    import_copy(changed, 1)
    imported = Repo.get_by!(Message, content_fingerprint: decoded.content_fingerprint)
    assert is_nil(imported.html_body)
    refute Repo.get!(Outgoing, queued.id).copy_seen_at
  end

  test "colliding Message-ID with different content remains a separate message", %{draft: draft} do
    {:ok, queued} = enqueue(draft)
    :ok = deliver(queued)

    {type, subtype, headers, params, [plain, html]} =
      :mimemail.decode(queued.raw, encoding: :none)

    {pt, ps, ph, pp, _} = plain

    changed = %{
      queued
      | raw:
          :mimemail.encode(
            {type, subtype, headers, params, [{pt, ps, ph, pp, "Different body"}, html]}
          )
    }

    import_copy(changed, 1)
    assert Repo.aggregate(Message, :count) == 3
    refute Repo.get!(Outgoing, queued.id).copy_seen_at
  end

  test "reconciler repairs missing jobs with bulk insertion and does not duplicate active jobs",
       %{draft: draft} do
    {:ok, queued} = enqueue(draft)
    Repo.delete_all(from j in Oban.Job, where: j.worker == "CozyCheckout.Workers.ReplySendWorker")
    assert {:ok, :done} = Outbox.reconcile()
    assert {:ok, :done} = Outbox.reconcile()

    assert Repo.aggregate(
             from(j in Oban.Job, where: j.worker == "CozyCheckout.Workers.ReplySendWorker"),
             :count
           ) == 1

    assert Repo.get!(Outgoing, queued.id).state == "queued"
  end

  test "SMTP adapter uses verified TLS, required auth, direct relay and zero retries", %{
    draft: draft
  } do
    {:ok, queued} = enqueue(draft)
    Application.put_env(:cozy_checkout, :smtp_client, SMTPClient)
    {:ok, opts} = ReplyConfig.get()
    assert :accepted = SMTP.deliver(queued, opts)
    assert_receive {:smtp_client, {_, _, _}, config}
    assert config[:retries] == 0
    assert config[:auth] == :always
    assert config[:no_mx_lookups]
    assert config[:ssl]
    assert config[:sockopts][:verify] == :verify_peer
    assert config[:sockopts][:server_name_indication] == ~c"smtp.example.org"

    assert SMTP.options(Keyword.put(opts, :security, "starttls"))[:tls_options][:verify] ==
             :verify_peer

    for {result, expected} <- [
          {{:error, :retries_exceeded, {:network_failure, ~c"host", {:error, :timeout}}},
           {:unknown, "smtp_result_unknown"}},
          {{:error, :no_more_hosts, {:permanent_failure, ~c"host", "550 rejected"}},
           {:failed, "smtp_rejected"}}
        ] do
      Application.put_env(:cozy_checkout, :smtp_client_result, result)
      assert SMTP.deliver(queued, opts) == expected
    end
  end

  defp import_copy(outgoing, uid) do
    Application.put_env(:cozy_checkout, :imap_adapter, ImportAdapter)

    Application.put_env(:cozy_checkout, :reply_import_entry, %{
      uid: uid,
      raw: outgoing.raw,
      internal_date: outgoing.inserted_at
    })

    opts = [account: "primary", since: ~D[2020-01-01], batch_size: 20, max_bytes: 2_000_000]
    assert {:ok, :done} = Sync.run(opts, "Sent", "outgoing")
  end
end
