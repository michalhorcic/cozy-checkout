defmodule CozyCheckout.CorrespondenceAssignmentTest do
  use CozyCheckout.DataCase, async: false
  import Ecto.Query
  alias CozyCheckout.{Correspondence, Repo}
  alias CozyCheckout.Correspondence.{Assignment, Message, Suggestions, MIME}
  alias CozyCheckout.Bookings.Booking
  alias CozyCheckout.Guests.Guest

  test "sent To and Cc addresses reach exact and domain proposals, excluding the mailbox itself" do
    previous_sync = Application.get_env(:cozy_checkout, :mailbox_sync)
    own = Application.get_env(:cozy_checkout, :email_from_address)
    Application.put_env(:cozy_checkout, :mailbox_sync, username: "reception@our-house.test")

    on_exit(fn ->
      if previous_sync,
        do: Application.put_env(:cozy_checkout, :mailbox_sync, previous_sync),
        else: Application.delete_env(:cozy_checkout, :mailbox_sync)
    end)

    own_booking = booking("Our mailbox", "reception@our-house.test")
    alias_booking = booking("Our sender", own)
    school = booking("School", "teacher@school-private.cz")
    domain = booking("Same school", "office@school-private.cz")

    raw =
      "From: Reception <reception@our-house.test>\r\nTo: Other <other@example.com>, Reception <reception@our-house.test>\r\nCc: Teacher <TEACHER@school-private.cz>, Sender <#{own}>\r\nSubject: School stay\r\nContent-Type: text/plain; charset=UTF-8\r\n\r\nPlease confirm."

    {:ok, attrs} = MIME.decode(raw, "outgoing", ~U[2026-12-01 12:00:00Z])
    assert Enum.any?(attrs.recipients, &(&1["address"] == "TEACHER@school-private.cz"))
    {:ok, sent} = Correspondence.create_message(attrs)
    candidates = Suggestions.list([sent.id])[sent.id]
    assert Enum.map(candidates, & &1.id) == [school.id, domain.id]
    assert Enum.map(candidates, & &1.match_kind) == ["exact", "domain"]
    refute Enum.any?(candidates, &(&1.id in [own_booking.id, alias_booking.id]))
  end

  test "explicit reopening can reconsider a dismissed proposal while stale default confirmation stays protected" do
    stay = booking("School", "teacher@school-private.cz")
    message = mail()
    assert {:ok, decision} = Suggestions.dismiss(message.id)
    assert Suggestions.list([message.id]) == %{}
    assert [%{id: id}] = Suggestions.list([message.id], reconsider: [message.id])[message.id]
    assert id == stay.id
    assert {:error, :manual_decision_exists} = Suggestions.confirm(message.id, stay.id)
    assert {:ok, updated} = Suggestions.confirm(message.id, stay.id, replace_manual: true)
    assert updated.id == decision.id
    assert updated.booking_id == stay.id
    assert Repo.aggregate(Assignment, :count) == 1
  end

  test "sent aliases and their private domains are not treated as an external counterparty" do
    booking("Sender alias", "alias@house-branch-private.cz")
    booking("Internal colleague", "office@house-branch-private.cz")
    target = booking("External school", "teacher@school-private.cz")

    sent =
      mail(%{
        direction: "outgoing",
        sender: %{"address" => "ALIAS@house-branch-private.cz"},
        recipients: [
          %{"address" => "alias@house-branch-private.cz"},
          %{"address" => "teacher@school-private.cz"}
        ]
      })

    assert [%{id: id, match_kind: "exact"}] = Suggestions.list([sent.id])[sent.id]
    assert id == target.id
  end

  test "conversation proposals examine later pages in one query" do
    first = booking("First school", "teacher@school-private.cz")
    later = booking("Second school", "other@different-school.cz")
    root = mail(%{normalized_message_id: "root@school"})
    for _ <- 1..24, do: mail()

    mail(%{
      direction: "outgoing",
      sender: %{"address" => "house@example.com"},
      recipients: [%{"address" => "other@different-school.cz"}],
      in_reply_to: ["root@school"]
    })

    assert {candidates, 1} = query_count(fn -> Suggestions.conversation(root.conversation_id) end)
    assert Enum.sort(Enum.map(candidates, & &1.id)) == Enum.sort([first.id, later.id])
    assert Enum.find(candidates, &(&1.id == later.id)).matched_messages == 1
  end

  test "bulk assignment includes later pages and explicit detaches, preserves other stays, irrelevance and messages" do
    target = booking("Target", "teacher@school-private.cz")
    other = booking("Other stay", "other@different-school.cz")
    messages = for _ <- 1..27, do: mail()
    [assigned, ignored, detached | _] = messages
    Correspondence.assign_message(assigned.id, other.id)
    Correspondence.mark_irrelevant(ignored.id)
    Correspondence.assign_message(detached.id, nil)
    Correspondence.set_unread(detached.id, :all, true)
    before = Repo.get!(Message, detached.id)

    assert {:ok, 25} =
             Correspondence.assign_conversation(assigned.conversation_id, :all, target.id)

    assert Repo.get_by!(Assignment, message_id: assigned.id).booking_id == other.id
    assert Repo.get_by!(Assignment, message_id: ignored.id).irrelevant
    assert Repo.get_by!(Assignment, message_id: detached.id).booking_id == target.id
    assert Repo.get!(Message, detached.id) == before

    assert {:ok, 0} =
             Correspondence.assign_conversation(assigned.conversation_id, :all, target.id)

    assert Repo.aggregate(from(a in Assignment, where: a.booking_id == ^target.id), :count) == 25
  end

  test "bulk assignment keeps a constant query budget and checks scope, status and stale proposals" do
    target = booking("Target", "teacher@school-private.cz")
    other = booking("Other", "other@different-school.cz")
    small = mail(%{subject: "Single"})

    assert {{:ok, 1}, small_queries} =
             query_count(fn ->
               Correspondence.assign_conversation(small.conversation_id, :all, target.id)
             end)

    large = for _ <- 1..25, do: mail()
    root = hd(large)

    assert {{:ok, 25}, large_queries} =
             query_count(fn ->
               Correspondence.assign_conversation(root.conversation_id, :all, target.id)
             end)

    assert large_queries == small_queries
    assert large_queries <= 8
    fresh = mail(%{subject: "Fresh"})

    assert {:error, :unavailable_conversation} =
             Correspondence.assign_conversation(fresh.conversation_id, other.id, target.id)

    assert Repo.get_by(Assignment, message_id: fresh.id) == nil
    Repo.update!(Ecto.Changeset.change(target, status: "cancelled"))

    assert {:error, :unavailable_booking} =
             Correspondence.assign_conversation(fresh.conversation_id, :all, target.id)

    assert Repo.get_by(Assignment, message_id: fresh.id) == nil
    Repo.update!(Ecto.Changeset.change(target, status: "completed"))

    assert {:error, :unavailable_booking} =
             Correspondence.assign_conversation(fresh.conversation_id, :all, target.id)

    assert {:ok, 1} =
             Correspondence.assign_conversation(
               fresh.conversation_id,
               :all,
               target.id,
               :suggestion
             )

    stale = mail(%{subject: "Stale"})
    assert Suggestions.conversation(stale.conversation_id) != []

    Repo.update!(
      Ecto.Changeset.change(Repo.get!(Guest, target.guest_id), email: "changed@example.com")
    )

    assert {:error, :stale_suggestion} =
             Correspondence.assign_conversation(
               stale.conversation_id,
               :all,
               target.id,
               :suggestion
             )

    assert Repo.get_by(Assignment, message_id: stale.id) == nil
  end

  defp booking(name, email) do
    guest = Repo.insert!(Guest.changeset(%Guest{}, %{name: name, email: email}))

    Repo.insert!(
      Booking.changeset(%Booking{}, %{
        guest_id: guest.id,
        check_in_date: ~D[2026-12-20],
        check_out_date: ~D[2026-12-22],
        status: "upcoming"
      })
    )
  end

  defp mail(attrs \\ %{}) do
    {:ok, message} =
      Correspondence.create_message(
        Map.merge(
          %{
            direction: "incoming",
            sent_at: ~U[2026-12-01 12:00:00Z],
            sender: %{"address" => "teacher@school-private.cz"},
            recipients: [%{"address" => "house@example.com"}],
            subject: "Assignment",
            text_body: "Message body",
            thread_headers_loaded: true
          },
          attrs
        )
      )

    message
  end

  defp query_count(fun) do
    key = {__MODULE__, make_ref()}
    owner = self()

    :telemetry.attach(
      key,
      [:cozy_checkout, :repo, :query],
      fn _, _, _, _ -> if self() == owner, do: Process.put(key, Process.get(key, 0) + 1) end,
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
end
