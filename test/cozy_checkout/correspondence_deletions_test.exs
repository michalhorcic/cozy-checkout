defmodule CozyCheckout.CorrespondenceDeletionsTest do
  use CozyCheckout.DataCase, async: false
  alias CozyCheckout.{Correspondence, Repo}

  alias CozyCheckout.Correspondence.{
    Config,
    Deletion,
    Deletions,
    Draft,
    Drafts,
    Mailbox,
    Message,
    MIME,
    Occurrence,
    Outbox,
    Sync
  }

  alias CozyCheckout.Workers.MailDeleteWorker

  defmodule Adapter do
    def delete_message(_opts, target, fingerprint) do
      send(self(), {:deleted_remote, target, fingerprint})
      Process.get(:delete_result, :ok)
    end

    def open(_, folder), do: {:ok, %{uid_validity: Process.get(:validity, 42), folder: folder}}
    def close(_), do: :ok
    def fetch_batch(_, _, _, _, _), do: {:ok, Process.get(:batch)}
  end

  setup do
    keys = [:mailbox_sync, :imap_adapter, :mailbox_smtp]
    previous = Map.new(keys, &{&1, Application.fetch_env(:cozy_checkout, &1)})

    Application.put_env(:cozy_checkout, :mailbox_sync,
      enabled: true,
      host: "imap.invalid",
      port: 993,
      username: "test",
      password: "test",
      account: "primary",
      inbox: "INBOX",
      sent: "Sent",
      since: "2026-01-01"
    )

    Application.put_env(:cozy_checkout, :imap_adapter, Adapter)

    Application.put_env(:cozy_checkout, :mailbox_smtp,
      enabled: true,
      host: "smtp.invalid",
      port: 465,
      username: "house@example.org",
      password: "test",
      from: "house@example.org",
      security: "ssl",
      account: "primary"
    )

    on_exit(fn ->
      for {key, value} <- previous do
        case value do
          {:ok, value} -> Application.put_env(:cozy_checkout, key, value)
          :error -> Application.delete_env(:cozy_checkout, key)
        end
      end
    end)

    raw =
      "From: spam@example.org\r\nTo: house@example.org\r\nDate: Thu, 03 Dec 2026 10:00:00 +0000\r\nMessage-ID: <#{Ecto.UUID.generate()}@spam.org>\r\nSubject: Private spam title\r\nContent-Type: text/plain; charset=UTF-8\r\n\r\nPrivate advertising body\r\n"

    {:ok, attrs} = MIME.decode(raw, "incoming", nil)
    {:ok, id} = Repo.transact(fn -> {:ok, Sync.persist_message!(attrs)} end)

    for folder <- ["INBOX", "Sent"] do
      mailbox =
        Repo.insert!(%Mailbox{account: "primary", folder: folder, import_since: ~D[2026-01-01]})

      Repo.insert!(%Occurrence{mailbox_id: mailbox.id, message_id: id, uid_validity: 42, uid: 3})
    end

    %{message: Repo.get!(Message, id), raw: raw}
  end

  defp run(id), do: MailDeleteWorker.perform(%Oban.Job{args: %{"deletion_id" => id}})

  test "purge removes content, saved draft, assignments and occurrences, retaining only technical keys",
       %{message: message} do
    {:ok, draft} = Drafts.open(message.id, :all)
    Drafts.save(draft, :all, %{body: "Private unfinished reply"})
    {:ok, deletion} = Deletions.request(message.id, :all)
    refute Repo.get(Message, message.id)
    refute Repo.get(Draft, draft.id)
    assert Repo.aggregate(Occurrence, :count) == 0
    assert deletion.fingerprint == message.content_fingerprint
    assert deletion.state == "pending"
    assert length(deletion.targets) == 2

    refute Jason.encode!(Map.take(deletion, [:targets, :error, :fingerprint, :state])) =~
             "Private"

    assert {:error, :unavailable} = Deletions.request(message.id, :all)
    assert Repo.aggregate(Deletion, :count) == 1
    assert hd(Deletions.outstanding()).total == 1
  end

  test "remote copies are handled separately and duplicate jobs do not repeat confirmed deletion",
       %{message: message} do
    {:ok, _} = Deletions.request(message.id, :all)
    assert :ok = run(message.id)
    assert_receive {:deleted_remote, _, fingerprint}
    assert fingerprint == message.content_fingerprint
    assert Repo.get!(Deletion, message.id).state == "pending"
    assert :ok = run(message.id)
    assert_receive {:deleted_remote, _, _}
    assert Repo.get!(Deletion, message.id).state == "done"
    assert :ok = run(message.id)
    refute_receive {:deleted_remote, _, _}
    assert Deletions.outstanding() == []
  end

  test "failure preserves deletion intent, hides content and permits a safe retry", %{
    message: message
  } do
    {:ok, _} = Deletions.request(message.id, :all)
    Process.put(:delete_result, {:error, :delete_unverified})
    assert {:error, :remote_deletion_failed} = run(message.id)
    assert Repo.get!(Deletion, message.id).state == "failed"
    refute Repo.get(Message, message.id)
    assert {:ok, _} = Deletions.retry(message.id)
    Process.put(:delete_result, :ok)
    assert :ok = run(message.id)
    assert :ok = run(message.id)
    assert Repo.get!(Deletion, message.id).state == "done"
    assert {:error, :unavailable} = Deletions.retry("invalid")
  end

  test "import cannot resurrect content and new UID namespaces append all copies without retaining headers",
       %{message: message, raw: raw} do
    {:ok, _} = Deletions.request(message.id, :all)
    Process.put(:validity, 43)

    Process.put(:batch, %{
      entries: [
        %{uid: 10, raw: raw, internal_date: nil},
        %{uid: 11, raw: raw, internal_date: nil}
      ],
      through: 11,
      more: false
    })

    {:ok, opts} = Config.get()
    assert {:ok, :done} = Sync.run(opts, "INBOX", "incoming")
    assert Repo.aggregate(Message, :count) == 0
    assert Repo.aggregate(Occurrence, :count) == 0
    deletion = Repo.get!(Deletion, message.id)
    assert Enum.count(deletion.targets, &(&1["uid_validity"] == 43)) == 2

    assert Enum.all?(
             Enum.filter(
               deletion.targets,
               &(&1["folder"] == "INBOX" and &1["uid_validity"] == 42)
             ),
             &(&1["state"] == "done")
           )

    refute inspect(deletion) =~ "Private advertising"
    assert :ok = run(message.id)
    assert :ok = run(message.id)
    assert :ok = run(message.id)
    assert Repo.get!(Deletion, message.id).state == "done"
  end

  test "delivery history is protected and unauthorized scope cannot delete", %{message: message} do
    assert {:error, :unavailable} = Deletions.request(message.id, Ecto.UUID.generate())
    {:ok, draft} = Drafts.open(message.id, :all)

    {:ok, outgoing} =
      Outbox.enqueue(draft, :all, %{
        to: "guest@example.org",
        subject: "Reply",
        body: "Preserved history"
      })

    assert {:error, :delivery_history} = Deletions.request(message.id, :all)
    assert Repo.get!(Message, message.id) == message
    assert Repo.get!(CozyCheckout.Correspondence.Outgoing, outgoing.id).raw == outgoing.raw
    assert Repo.aggregate(Deletion, :count) == 0
  end

  test "deleting booking source mail never deletes the booking or its financial account", %{
    message: message
  } do
    guest = Repo.insert!(%CozyCheckout.Guests.Guest{name: "Keep guest"})

    {:ok, origin} =
      CozyCheckout.Correspondence.BookingCreations.open(
        CozyCheckout.Correspondence.BookingCreations.token("message", message.id, :all)
      )

    {:ok, booking} =
      CozyCheckout.Correspondence.BookingCreations.create(
        origin,
        %{"guest_id" => guest.id, "check_in_date" => "2027-03-01"},
        [],
        [message.id]
      )

    accounts =
      Repo.all(from a in CozyCheckout.Billing.Account, where: a.booking_id == ^booking.id)

    {:ok, _} = Deletions.request(message.id, :all)
    assert Repo.get!(CozyCheckout.Bookings.Booking, booking.id) == booking

    assert Repo.all(from a in CozyCheckout.Billing.Account, where: a.booking_id == ^booking.id) ==
             accounts

    assert Repo.get!(CozyCheckout.Correspondence.BookingCreation, origin.request_id).message_ids ==
             [message.id]

    refute Repo.get(Message, message.id)
  end

  test "deleting one email preserves the other messages and their unread/workflow state", %{
    message: message
  } do
    {:ok, other} =
      Correspondence.create_message(%{
        direction: "incoming",
        sent_at: DateTime.utc_now(),
        sender: %{"address" => "other@example.org"},
        subject: "Other",
        text_body: "Keep"
      })

    Repo.update_all(from(m in Message, where: m.id == ^other.id),
      set: [conversation_id: message.conversation_id]
    )

    before = Repo.get!(Message, other.id)
    {:ok, _} = Deletions.request(message.id, :all)
    assert Repo.get!(Message, other.id) == before
    assert Repo.get!(CozyCheckout.Correspondence.Conversation, message.conversation_id)
  end
end
