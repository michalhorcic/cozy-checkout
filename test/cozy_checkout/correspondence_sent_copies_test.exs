defmodule CozyCheckout.CorrespondenceSentCopiesTest do
  use CozyCheckout.DataCase, async: false
  import Ecto.Query
  alias CozyCheckout.{Correspondence, Repo}
  alias CozyCheckout.Correspondence.{Drafts, Message, Outbox, Outgoing, SentCopies}
  alias CozyCheckout.Workers.ReplySentCopyWorker

  defmodule Adapter do
    def open(opts, folder) do
      send(
        Application.fetch_env!(:cozy_checkout, :sent_copy_owner),
        {:copy_open, opts[:account], folder}
      )

      {:ok, %{uid_validity: 42}}
    end

    def close(_), do: :ok

    def find_sent_copy(_, outgoing) do
      case Application.get_env(:cozy_checkout, :sent_copy_search, :absent) do
        :existing -> {:found, %{uid: 7, raw: outgoing.raw, internal_date: outgoing.inserted_at}}
        result -> result
      end
    end

    def append_sent(_, folder, raw, date) do
      send(Application.fetch_env!(:cozy_checkout, :sent_copy_owner), {:append, folder, raw, date})

      case Application.get_env(
             :cozy_checkout,
             :sent_copy_result,
             {:ok, %{uid_validity: 42, uid: 8}}
           ) do
        :block ->
          receive do
            :release -> {:ok, %{uid_validity: 42, uid: 8}}
          end

        result ->
          result
      end
    end
  end

  setup do
    keys = [
      :mailbox_smtp,
      :mailbox_sync,
      :mailbox_sent_copy,
      :sent_copy_adapter,
      :sent_copy_owner,
      :sent_copy_search,
      :sent_copy_result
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

    Application.put_env(:cozy_checkout, :mailbox_sync,
      enabled: false,
      host: "imap.example.org",
      port: 993,
      username: "house@example.org",
      password: "test-only",
      account: "primary",
      inbox: "INBOX",
      sent: "Sent Items"
    )

    Application.put_env(:cozy_checkout, :mailbox_sent_copy, mode: "imap")
    Application.put_env(:cozy_checkout, :sent_copy_adapter, Adapter)
    Application.put_env(:cozy_checkout, :sent_copy_owner, self())
    Application.put_env(:cozy_checkout, :sent_copy_search, :absent)
    Application.put_env(:cozy_checkout, :sent_copy_result, {:ok, %{uid_validity: 42, uid: 8}})

    on_exit(fn ->
      Enum.each(previous, fn {key, value} ->
        case value do
          {:ok, value} -> Application.put_env(:cozy_checkout, key, value)
          :error -> Application.delete_env(:cozy_checkout, key)
        end
      end)
    end)

    :ok
  end

  defp accepted do
    {:ok, source} =
      Correspondence.create_message(%{
        direction: "incoming",
        sent_at: DateTime.utc_now(),
        sender: %{"address" => "school@example.org"},
        recipients: [],
        subject: Ecto.UUID.generate(),
        text_body: "Source"
      })

    {:ok, draft} = Drafts.open(source.id, :all)

    {:ok, outgoing} =
      Outbox.enqueue(draft, :all, %{
        to: "school@example.org",
        subject: "Copy",
        body_html: "<p><strong>Reply</strong></p>",
        signature_html: "<p><em>House</em></p>"
      })

    {:ok, _} = Outbox.claim(outgoing.id, 1)
    {:ok, outgoing} = Outbox.finish(outgoing.id, 1, :accepted)
    outgoing
  end

  defp perform(outgoing),
    do:
      ReplySentCopyWorker.perform(%Oban.Job{
        args: %{"outbox_id" => outgoing.id, "copy_attempt" => outgoing.sent_copy_attempt}
      })

  defp get(outgoing), do: Repo.get!(Outgoing, outgoing.id)

  test "accepted SMTP queues independent filing; success cannot resend or alter the frozen message" do
    outgoing = accepted()
    before = Repo.get!(Message, outgoing.sent_message_id)

    smtp_jobs =
      Repo.aggregate(
        from(j in Oban.Job, where: j.worker == "CozyCheckout.Workers.ReplySendWorker"),
        :count
      )

    assert outgoing.sent_copy_mode == "imap"
    assert :ok = perform(outgoing)
    assert_receive {:append, "Sent Items", raw, date}
    assert raw == outgoing.raw
    assert before.html_body == "<p><strong>Reply</strong></p><p><em>House</em></p>"
    assert date == outgoing.finished_at
    filed = get(outgoing)
    assert filed.state == "accepted"
    assert filed.sent_copy_state == "stored"
    assert filed.sent_copy_uid == 8
    assert filed.sent_copy_uid_validity == 42
    assert filed.sent_copy_saved_at
    refute filed.copy_seen_at
    assert :ok = perform(outgoing)
    refute_receive {:append, _, _, _}
    assert Repo.get!(Message, outgoing.sent_message_id) == before

    assert Repo.aggregate(
             from(j in Oban.Job, where: j.worker == "CozyCheckout.Workers.ReplySendWorker"),
             :count
           ) == smtp_jobs
  end

  test "an exact existing server copy is verified without APPEND or a second local message" do
    outgoing = accepted()
    Application.put_env(:cozy_checkout, :sent_copy_search, :existing)
    assert :ok = perform(outgoing)
    refute_receive {:append, _, _, _}
    assert get(outgoing).copy_seen_at
    assert get(outgoing).sent_copy_state == "stored"
    assert Repo.aggregate(Message, :count) == 2
  end

  test "lost APPEND acknowledgement is checked but never blindly appended again" do
    outgoing = accepted()
    Application.put_env(:cozy_checkout, :sent_copy_result, {:unknown, :sent_copy_append_unknown})
    assert :ok = perform(outgoing)
    assert_receive {:append, _, _, _}
    assert get(outgoing).sent_copy_state == "unknown"
    assert get(outgoing).state == "accepted"
    assert :ok = perform(outgoing)
    refute_receive {:append, _, _, _}
    assert get(outgoing).sent_copy_state == "unknown"
    Application.put_env(:cozy_checkout, :sent_copy_search, :existing)
    assert :ok = perform(outgoing)
    refute_receive {:append, _, _, _}
    assert get(outgoing).copy_seen_at
  end

  test "uncertain retries require explicit confirmation and a settling period; verification never writes" do
    outgoing = accepted()
    Application.put_env(:cozy_checkout, :sent_copy_result, {:unknown, :sent_copy_append_unknown})
    perform(outgoing)
    assert_receive {:append, _, _, _}
    assert {:error, :sent_copy_settling} = SentCopies.request(outgoing.id, :all, :save)
    assert {:ok, verify} = SentCopies.request(outgoing.id, :all, :verify)
    assert verify.sent_copy_uncertain
    assert :ok = perform(verify)
    refute_receive {:append, _, _, _}

    Repo.update_all(from(o in Outgoing, where: o.id == ^outgoing.id),
      set: [sent_copy_append_at: DateTime.add(DateTime.utc_now(), -400, :second)]
    )

    assert {:ok, retry} = SentCopies.request(outgoing.id, :all, :save)
    # Older job cannot claim a new request.
    assert :ok = perform(outgoing)
    refute_receive {:append, _, _, _}
    Application.put_env(:cozy_checkout, :sent_copy_search, :existing)
    assert :ok = perform(retry)
    refute_receive {:append, _, _, _}
    assert get(outgoing).copy_seen_at
  end

  test "a definite append rejection is independently retryable with the exact same MIME" do
    outgoing = accepted()
    Application.put_env(:cozy_checkout, :sent_copy_result, {:error, :sent_copy_append_rejected})
    perform(outgoing)
    assert_receive {:append, _, _, _}
    assert get(outgoing).sent_copy_state == "failed"
    refute get(outgoing).sent_copy_uncertain
    assert get(outgoing).state == "accepted"
    assert {:ok, retry} = SentCopies.request(outgoing.id, :all, :save)
    Application.put_env(:cozy_checkout, :sent_copy_result, {:ok, %{uid_validity: nil, uid: nil}})
    perform(retry)
    assert_receive {:append, _, raw, _}
    assert raw == outgoing.raw
    assert get(outgoing).sent_copy_state == "stored"
  end

  test "source scope and destination account are checked before a manual filing request" do
    outgoing = accepted()
    assert {:error, :unavailable} = SentCopies.request(outgoing.id, Ecto.UUID.generate(), :save)
    opts = Application.fetch_env!(:cozy_checkout, :mailbox_sync)
    Application.put_env(:cozy_checkout, :mailbox_sync, Keyword.put(opts, :account, "other"))
    assert :ok = perform(outgoing)
    refute_receive {:append, _, _, _}
    assert get(outgoing).sent_copy_error == "sent_copy_destination_changed"
    assert {:error, :sent_copy_destination_changed} = SentCopies.request(outgoing.id, :all, :save)
  end

  test "a new destination cannot be used to retry an uncertain append" do
    outgoing = accepted()
    Application.put_env(:cozy_checkout, :sent_copy_result, {:unknown, :sent_copy_append_unknown})
    perform(outgoing)
    assert_receive {:append, _, _, _}
    opts = Application.fetch_env!(:cozy_checkout, :mailbox_sync)
    Application.put_env(:cozy_checkout, :mailbox_sync, Keyword.put(opts, :sent, "Other Sent"))

    assert {:error, :sent_copy_destination_changed} =
             SentCopies.request(outgoing.id, :all, :verify)

    assert :ok = perform(outgoing)
    refute_receive {:append, _, _, _}
  end

  test "server mode and old replies only file after an explicit request" do
    Application.put_env(:cozy_checkout, :mailbox_sent_copy, mode: "server")
    outgoing = accepted()
    assert outgoing.sent_copy_mode == "server"
    assert :ok = perform(outgoing)
    refute_receive {:copy_open, _, _}
    assert {:ok, requested} = SentCopies.request(outgoing.id, :all, :save)
    assert :ok = perform(requested)
    assert_receive {:append, _, _, _}
  end

  test "SMTP uncertainty cannot be made into apparent acceptance by filing a copy" do
    outgoing = accepted()
    Repo.update!(Ecto.Changeset.change(outgoing, state: "unknown"))
    assert {:error, :unavailable} = SentCopies.request(outgoing.id, :all, :save)
    assert :ok = perform(outgoing)
    refute_receive {:append, _, _, _}
  end

  test "interrupted APPEND stays uncertain after restart and verification does not write" do
    outgoing = accepted()
    {:ok, _} = SentCopies.claim(outgoing.id, 1)
    assert {:ok, :ready} = SentCopies.prepare_append(outgoing.id, 1)

    Repo.update_all(from(o in Outgoing, where: o.id == ^outgoing.id),
      set: [sent_copy_started_at: DateTime.add(DateTime.utc_now(), -400, :second)]
    )

    assert {:ok, :done} = Outbox.reconcile()
    assert get(outgoing).sent_copy_state == "unknown"
    assert :ok = perform(outgoing)
    refute_receive {:append, _, _, _}
    assert get(outgoing).sent_copy_state == "unknown"
    assert get(outgoing).state == "accepted"
  end

  test "a check interrupted before APPEND is safely recovered and only appends once" do
    outgoing = accepted()
    {:ok, _} = SentCopies.claim(outgoing.id, 1)

    Repo.update_all(from(o in Outgoing, where: o.id == ^outgoing.id),
      set: [sent_copy_started_at: DateTime.add(DateTime.utc_now(), -400, :second)]
    )

    Outbox.reconcile()
    assert get(outgoing).sent_copy_state == "pending"
    assert :ok = perform(outgoing)
    assert_receive {:append, _, _, _}
    assert :ok = perform(outgoing)
    refute_receive {:append, _, _, _}
  end

  test "history loads filing state and destination metadata in one query even from the sent message" do
    outgoing = accepted()

    {history, queries} =
      CozyCheckout.QueryRecorder.record(fn -> Outbox.history(outgoing.sent_message_id, :all) end)

    assert length(queries) == 1
    assert [%{id: id, sent_copy_state: "pending", sent_copy_mode: "imap"}] = history
    assert id == outgoing.id
    assert Outbox.history(outgoing.sent_message_id, Ecto.UUID.generate()) == []
  end

  test "concurrent copy workers cannot both issue APPEND" do
    outgoing = accepted()
    Application.put_env(:cozy_checkout, :sent_copy_result, :block)
    task = Task.async(fn -> perform(outgoing) end)
    assert_receive {:append, _, _, _}, 2000
    assert :ok = perform(outgoing)
    refute_receive {:append, _, _, _}
    send(task.pid, :release)
    assert :ok = Task.await(task)
    assert get(outgoing).sent_copy_state == "stored"
  end

  test "a conflicting or unreadable candidate blocks APPEND" do
    outgoing = accepted()
    Application.put_env(:cozy_checkout, :sent_copy_search, {:error, :sent_copy_conflict})
    perform(outgoing)
    refute_receive {:append, _, _, _}
    assert get(outgoing).sent_copy_state == "failed"
    assert get(outgoing).state == "accepted"
  end
end
