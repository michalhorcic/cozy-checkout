defmodule CozyCheckout.CorrespondenceWorkflowTest do
  use CozyCheckout.DataCase, async: false
  alias CozyCheckout.{Correspondence, Repo}
  alias CozyCheckout.Correspondence.{Conversation, Conversations, Message, Threading, Workflow}

  defp mail(attrs \\ %{}) do
    unique = Ecto.UUID.generate()

    {:ok, message} =
      Correspondence.create_message(
        Map.merge(
          %{
            direction: "incoming",
            sent_at: DateTime.utc_now(),
            sender: %{"address" => "school@example.org"},
            recipients: [%{"address" => "house@example.org"}],
            subject: unique,
            text_body: "Question",
            normalized_message_id: unique <> "@school",
            thread_headers_loaded: true
          },
          attrs
        )
      )

    message
  end

  defp work(message), do: Repo.get!(Conversation, Repo.get!(Message, message.id).conversation_id)
  defp future, do: DateTime.add(DateTime.utc_now(), 3600, :second)

  test "new incoming creates shared work independently of read state; history and outgoing do not" do
    current = mail()
    assert work(current).work_state == "needs_reply"
    Correspondence.set_unread(current.id, :all, false)
    assert work(current).work_state == "needs_reply"
    old = mail(%{mailbox_received_at: ~U[2020-01-01 10:00:00Z]})
    assert work(old).work_state == "done"
    outgoing = mail(%{direction: "outgoing"})
    assert work(outgoing).work_state == "done"

    assert {:ok, _} =
             Workflow.change(current.conversation_id, :all, %{work_state: "waiting_guest"})

    assert work(current).work_source == "manual_admin_pin"
    assert work(current).work_changed_at
  end

  test "reprocessing and backfill preserve manual state; a new reply reopens and cancels snooze" do
    root = mail()

    assert {:ok, _} =
             Workflow.change(root.conversation_id, :all, %{
               work_state: "waiting_guest",
               remind_at: future()
             })

    Repo.transact(fn ->
      Threading.attach!(root.id, %{thread_headers_loaded: true})
      {:ok, :done}
    end)

    assert work(root).work_state == "waiting_guest"
    assert work(root).remind_at
    reply = mail(%{in_reply_to: [root.normalized_message_id]})
    assert reply.conversation_id == root.conversation_id
    assert work(root).work_state == "needs_reply"
    refute work(root).remind_at
    Workflow.change(root.conversation_id, :all, %{work_state: "done"})
    mail(%{in_reply_to: [root.normalized_message_id]})
    assert work(root).work_state == "needs_reply"
  end

  test "deadline is durable, due filtering needs no worker and irrelevance removes work" do
    root = mail()
    assert {:ok, _} = Workflow.change(root.conversation_id, :all, %{remind_at: future()})
    assert Correspondence.mail_counts().snoozed == 1
    assert Conversations.list(:all, 1, "", false, "needs_reply").entries == []
    assert length(Conversations.list(:all, 1, "", false, "snoozed").entries) == 1

    Repo.update!(
      Ecto.Changeset.change(work(root), remind_at: DateTime.add(DateTime.utc_now(), -60, :second))
    )

    for _ <- 1..2 do
      assert Correspondence.mail_counts().due == 1
      assert Correspondence.mail_counts().needs_reply == 1
      assert length(Conversations.list(:all, 1, "", false, "due").entries) == 1
    end

    assert {:ok, _} = Workflow.change(root.conversation_id, :all, %{work_state: "done"})
    assert Correspondence.mail_counts().due == 0
    refute work(root).remind_at
    assert {:ok, _} = Workflow.change(root.conversation_id, :all, %{work_state: "needs_reply"})
    assert {:ok, _} = Correspondence.mark_irrelevant(root.id)
    assert Correspondence.mail_counts().needs_reply == 0
    assert Conversations.list(:all).entries == []

    assert {:error, :unavailable} =
             Workflow.change(root.conversation_id, :all, %{work_state: "done"})
  end

  test "split copies state and deadline; merges preserve priority and never hide visible work" do
    root = mail()
    reply = mail(%{in_reply_to: [root.normalized_message_id]})
    deadline = future()

    Workflow.change(root.conversation_id, :all, %{
      work_state: "waiting_guest",
      remind_at: deadline
    })

    assert {:ok, split} = Threading.split(reply.id, root.conversation_id)
    assert work(root).work_state == work(reply).work_state
    assert work(reply).remind_at == deadline
    later = DateTime.add(deadline, 3600, :second)
    Workflow.change(split, :all, %{remind_at: later})
    assert {:ok, _} = Threading.merge(split, root.conversation_id)
    assert work(root).remind_at == deadline
    visible = mail()
    assert {:ok, _} = Threading.merge(visible.conversation_id, root.conversation_id)
    assert work(root).work_state == "needs_reply"
    refute work(root).remind_at
  end

  test "late historical parent preserves waiting state and irrelevant-only sources do not create work" do
    reply = mail(%{in_reply_to: ["late@school"]})
    deadline = future()

    Workflow.change(reply.conversation_id, :all, %{
      work_state: "waiting_guest",
      remind_at: deadline
    })

    parent =
      mail(%{normalized_message_id: "late@school", mailbox_received_at: ~U[2020-01-01 10:00:00Z]})

    assert parent.conversation_id == reply.conversation_id
    assert work(parent).work_state == "waiting_guest"
    assert work(parent).remind_at == deadline

    ignored = mail()
    Correspondence.mark_irrelevant(ignored.id)
    done = mail(%{direction: "outgoing"})
    assert {:ok, _} = Threading.merge(ignored.conversation_id, done.conversation_id)
    assert work(done).work_state == "done"
    refute work(done).remind_at
  end

  test "cancel and reschedule replace the single deadline; invalid states and past dates are rejected" do
    root = mail()
    assert {:ok, _} = Workflow.change(root.conversation_id, :all, %{remind_at: future()})
    later = DateTime.add(future(), 3600, :second)
    assert {:ok, _} = Workflow.change(root.conversation_id, :all, %{remind_at: later})
    assert work(root).remind_at == later

    assert {:error, :invalid} =
             Workflow.change(root.conversation_id, :all, %{remind_at: ~U[2020-01-01 10:00:00Z]})

    assert {:error, :invalid} =
             Workflow.change(root.conversation_id, :all, %{work_state: "unknown"})

    assert {:ok, _} = Workflow.change(root.conversation_id, :all, %{remind_at: nil})
    refute work(root).remind_at
  end

  test "global counts and filtered lists each use one query regardless of thread count" do
    mail()
    assert {_, 1} = query_count(fn -> Correspondence.mail_counts() end)
    assert {_, 1} = query_count(fn -> Conversations.list(:all, 1, "", false, "needs_reply") end)
    for _ <- 1..22, do: mail()
    assert {counts, 1} = query_count(fn -> Correspondence.mail_counts() end)
    assert counts.needs_reply == 23

    assert {page, 1} =
             query_count(fn -> Conversations.list(:all, 1, "", false, "needs_reply") end)

    assert length(page.entries) == 20
    assert page.has_more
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
      {fun.(), Process.get(key, 0)}
    after
      :telemetry.detach(key)
      Process.delete(key)
    end
  end

  test "hiding completed conversations filters before pagination and new incoming reopens them" do
    roots = for _ <- 1..22, do: mail()

    for root <- roots do
      assert {:ok, _} = Workflow.change(root.conversation_id, :all, %{work_state: "done"})
    end

    active = mail()
    assert {page, 1} = query_count(fn -> Conversations.list(:all, 1, "", false, "all", false) end)
    assert Enum.map(page.entries, & &1.id) == [active.conversation_id]
    refute page.has_more
    assert Conversations.list(:all, 1, "", false, "all", true).has_more
    assert Conversations.list(:all, 1, "", false, "done", false).entries == []
    assert length(Conversations.list(:all, 1, "", false, "done", true).entries) == 20

    root = hd(roots)
    reply = mail(%{in_reply_to: [root.normalized_message_id]})
    assert reply.conversation_id == root.conversation_id
    assert work(root).work_state == "needs_reply"
    assert work(root).work_source == "incoming"
    ids = Enum.map(Conversations.list(:all, 1, "", false, "all", false).entries, & &1.id)
    assert root.conversation_id in ids
    assert active.conversation_id in ids
  end

  test "Prague wall time handles winter and summer and rejects DST gaps and folds" do
    assert {:ok, winter} = Workflow.parse_local("2027-01-15T10:00")
    assert DateTime.compare(winter, ~U[2027-01-15 09:00:00Z]) == :eq
    assert {:ok, summer} = Workflow.parse_local("2027-07-15T10:00")
    assert DateTime.compare(summer, ~U[2027-07-15 08:00:00Z]) == :eq
    assert {:error, _} = Workflow.parse_local("2027-03-28T02:30")
    assert {:error, _} = Workflow.parse_local("2027-10-31T02:30")
    assert {:error, _} = Workflow.parse_local("invalid")
  end
end
