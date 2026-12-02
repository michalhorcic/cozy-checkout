defmodule CozyCheckout.CorrespondenceThreadingTest do
  use CozyCheckout.DataCase, async: false
  alias CozyCheckout.{Correspondence, Repo}
  alias CozyCheckout.Correspondence.{Conversations, Message, ThreadHeaders, Threading}

  test "normalizes bracketed identifiers conservatively with bounds" do
    assert ThreadHeaders.ids(" <Abc@School.cz>\r\n <reply@school.cz>") == [
             "Abc@School.cz",
             "reply@school.cz"
           ]

    assert ThreadHeaders.message_id("<a@b> <c@d>") == nil
    assert ThreadHeaders.ids("not an identifier") == []
    assert ThreadHeaders.ids(String.duplicate("x", 8193)) == []
    assert ThreadHeaders.ids(<<255>>) == []

    assert ThreadHeaders.message_id("<Abc@School.cz>") !=
             ThreadHeaders.message_id("<abc@school.cz>")
  end

  test "late parents join replies, References link chains and same subjects stay separate" do
    reply = mail("reply@school", ["parent@school"])
    sibling = mail("sibling@school", [], ["parent@school"])
    separate = mail("unrelated@school")
    parent = mail("parent@school")
    assert conversation(reply) == conversation(parent)
    assert conversation(sibling) == conversation(parent)
    refute conversation(separate) == conversation(parent)
    further = mail("later@school", [], ["parent@school", "reply@school"])
    assert conversation(further) == conversation(parent)
    assert Conversations.list(:all).entries |> Enum.map(& &1.total) |> Enum.sort() == [1, 4]
  end

  test "cycles terminate and colliding Message-IDs never discard content or anchor new replies" do
    first = mail("a@school", ["b@school"])
    second = mail("b@school", ["a@school"])
    assert conversation(first) == conversation(second)
    collision = mail("a@school", ["b@school"], [], "Different content")
    refute conversation(collision) == conversation(first)
    ambiguous_reply = mail("c@school", ["a@school"])
    refute conversation(ambiguous_reply) in [conversation(first), conversation(collision)]
    assert Repo.aggregate(Message, :count) == 4
    assert Enum.count(Conversations.list(:all).entries, & &1.ambiguous) == 2
  end

  test "manual split and merge survive reprocessing and preserve unread and assignments" do
    root = mail("root@school")
    reply = mail("reply@school", ["root@school"])
    original = conversation(root)
    Correspondence.set_unread(reply.id, :all, true)
    Correspondence.assign_message(reply.id, nil, "Explicit manual detach")
    assert {:ok, split} = Threading.split(reply.id, original)
    refute split == original
    assert {:error, :stale_conversation} = Threading.split(reply.id, original)

    Repo.transact(fn ->
      Threading.attach!(reply.id, %{in_reply_to: ["root@school"], thread_headers_loaded: true})
      {:ok, :done}
    end)

    assert conversation(reply) == split
    assert Repo.get!(Message, reply.id).unread

    assert Repo.get_by!(CozyCheckout.Correspondence.Assignment, message_id: reply.id).reason ==
             "Explicit manual detach"

    assert {:ok, ^original} = Threading.merge(split, original)
    assert conversation(root) == conversation(reply)
    assert Repo.get!(Message, reply.id).unread
    assert {:ok, _} = Correspondence.mark_irrelevant(reply.id)
    assert Conversations.list(:all).entries |> hd() |> Map.fetch!(:total) == 1
    assert Repo.get!(Message, reply.id).unread
  end

  test "summaries and metadata use fixed query budgets and database pagination" do
    root = mail("root@school")
    assert {one, 1} = query_count(fn -> Conversations.list(:all) end)
    assert length(one.entries) == 1

    for n <- 1..23 do
      mail("reply#{n}@school", ["root@school"])
      mail("separate#{n}@school")
    end

    assert {many, 1} = query_count(fn -> Conversations.list(:all) end)
    assert length(many.entries) == 20
    assert many.has_more
    thread_id = conversation(root)

    assert {page, 1} =
             query_count(fn -> Correspondence.list_messages(:all, 1, "", false, thread_id) end)

    assert length(page.entries) == 20
    assert page.has_more
    assert Enum.all?(page.entries, &(not Map.has_key?(&1, :text_body)))
    assert length(Conversations.list(:all, 2).entries) == 4

    assert Enum.find(
             Conversations.list(:all, 1, "root@school").entries,
             &(&1.id == conversation(root))
           ) == nil

    # Search is address/subject/date, not raw threading identifiers or bodies.
    assert Conversations.list(:all, 1, "Same subject").has_more
  end

  test "one thread can span bookings, scoped reads and repairs preserve both assignments" do
    guest = Repo.insert!(Ecto.Changeset.change(%CozyCheckout.Guests.Guest{}, name: "School"))

    bookings =
      for n <- 1..2 do
        Repo.insert!(
          CozyCheckout.Bookings.Booking.changeset(%CozyCheckout.Bookings.Booking{}, %{
            guest_id: guest.id,
            check_in_date: Date.add(~D[2026-12-20], n),
            check_out_date: Date.add(~D[2026-12-22], n),
            status: "upcoming"
          })
        )
      end

    [first, second] = bookings
    root = mail("first@school")
    reply = mail("second@school", ["first@school"])
    Correspondence.assign_message(root.id, first.id)
    Correspondence.assign_message(reply.id, second.id)
    for message <- [root, reply], do: Correspondence.set_unread(message.id, :all, true)
    [summary] = Conversations.list(first.id).entries
    assert Enum.sort(summary.booking_ids) == Enum.sort([first.id, second.id])
    assert summary.total == 2

    assert Correspondence.list_messages(first.id, 1, "", false, summary.id).entries
           |> Enum.map(& &1.id) == [root.id]

    assert {:ok, :read} = Conversations.mark_read(summary.id, first.id)
    refute Repo.get!(Message, root.id).unread
    assert Repo.get!(Message, reply.id).unread
    assert {:ok, _} = Threading.split(reply.id, summary.id)

    assert Repo.get_by!(CozyCheckout.Correspondence.Assignment, message_id: reply.id).booking_id ==
             second.id
  end

  defp mail(id, reply \\ [], references \\ [], body \\ "Visible body") do
    {:ok, message} =
      Correspondence.create_message(%{
        direction: "incoming",
        sent_at: ~U[2026-12-02 12:00:00.000000Z],
        sender: %{"address" => "school@example.com"},
        recipients: [%{"address" => "house@example.com"}],
        subject: "Same subject",
        text_body: body,
        normalized_message_id: id,
        in_reply_to: reply,
        reference_ids: references,
        thread_headers_loaded: true
      })

    message
  end

  defp conversation(message), do: Repo.get!(Message, message.id).conversation_id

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
end
