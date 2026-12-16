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

  test "late parents join replies and References link chains" do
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

  test "subject normalization handles repeated localized prefixes, whitespace and empty subjects" do
    for {subject, expected} <- [
          {" RE: Fwd: AW: Odp: Př: Re[2]:  Škola   v přírodě ", "škola v přírodě"},
          {"Re:\r\n\tRezervace", "rezervace"},
          {"  [Škola] Re: pobyt  ", "[škola] re: pobyt"},
          {"Re: Fwd:", nil},
          {"", nil},
          {nil, nil},
          {String.duplicate("x", 513), nil}
        ] do
      assert %{rows: [[^expected]]} =
               Repo.query!("SELECT correspondence_thread_subject($1)", [subject])
    end
  end

  test "subject fallback groups incoming and sent mail with missing headers and distinct IDs" do
    root = subject_mail(%{subject: "Škola v přírodě"})

    sent =
      subject_mail(%{
        direction: "outgoing",
        sender: %{"address" => "house@example.com"},
        recipients: [%{"address" => " SCHOOL@example.com "}, %{"address" => "other@example.com"}],
        subject: "RE: Fwd: ŠKOLA   V PŘÍRODĚ",
        normalized_message_id: "sent@house",
        thread_headers_loaded: true
      })

    forwarded = subject_mail(%{subject: "WG: Škola v přírodě"})
    assert conversation(root) == conversation(sent)
    assert conversation(root) == conversation(forwarded)
    assert [%{total: 3}] = Conversations.list(:all).entries
  end

  test "subject fallback keeps different contacts, empty subjects and distant messages separate" do
    root = subject_mail(%{})

    stranger = subject_mail(%{sender: %{"address" => "stranger@example.com"}})
    distant = subject_mail(%{sent_at: ~U[2027-01-03 12:00:00.000000Z]})
    blank = subject_mail(%{subject: ""})
    prefix_only = subject_mail(%{subject: "Re: "})
    different = subject_mail(%{subject: "Different request"})

    assert [root, stranger, distant, blank, prefix_only, different]
           |> Enum.map(&conversation/1)
           |> Enum.uniq()
           |> length() == 6

    linked =
      subject_mail(%{
        normalized_message_id: "technical@school",
        subject: "New subject",
        thread_headers_loaded: true
      })

    reply =
      subject_mail(%{
        subject: "Changed subject again",
        sent_at: ~U[2027-03-03 12:00:00.000000Z],
        in_reply_to: ["technical@school"],
        thread_headers_loaded: true
      })

    assert conversation(linked) == conversation(reply)
  end

  test "subject fallback respects manual splits and never uses ambiguous identifiers" do
    root = subject_mail(%{normalized_message_id: "collision@school"})
    reply = subject_mail(%{})
    assert conversation(root) == conversation(reply)
    assert {:ok, split} = Threading.split(reply.id, conversation(root))
    later = subject_mail(%{})
    refute conversation(later) in [conversation(root), split]

    first = subject_mail(%{subject: "Collision", normalized_message_id: "duplicate@school"})
    duplicate = subject_mail(%{subject: "Collision", normalized_message_id: "duplicate@school"})

    ambiguous =
      subject_mail(%{subject: "Re: Collision", in_reply_to: ["duplicate@school"]})

    assert [first, duplicate, ambiguous] |> Enum.map(&conversation/1) |> Enum.uniq() |> length() ==
             3
  end

  test "historical regrouping joins whole connected conversations and preserves manual repairs" do
    first = subject_mail(%{})
    second = subject_mail(%{subject: "Re: Reservation"})
    third = subject_mail(%{subject: "Fwd: Reservation", sent_at: ~U[2026-12-31 12:00:00.000000Z]})
    fourth = subject_mail(%{sent_at: ~U[2027-01-29 12:00:00.000000Z]})
    stranger = subject_mail(%{sender: %{"address" => "stranger@example.com"}})
    manual = subject_mail(%{})

    # Recreate the singleton conversations left by the original migration.
    for message <- [first, second, third, fourth, stranger, manual] do
      c = Repo.insert!(%CozyCheckout.Correspondence.Conversation{})
      Repo.update!(Ecto.Changeset.change(message, conversation_id: c.id))
    end

    assert {:ok, manual_id} = Threading.split(manual.id, conversation(manual))
    Correspondence.set_unread(second.id, :all, true)
    Correspondence.assign_message(second.id, nil, "Preserve assignment")
    before = Repo.get!(Message, second.id)
    Repo.query!("SELECT correspondence_regroup_subjects()")

    assert Enum.map([first, second, third, fourth], &conversation/1) |> Enum.uniq() |> length() ==
             1

    refute conversation(stranger) == conversation(first)
    assert conversation(manual) == manual_id
    after_regroup = Repo.get!(Message, second.id)
    assert after_regroup.unread

    for field <- [:subject, :text_body, :sender, :recipients, :thread_headers_loaded, :sent_at] do
      assert Map.fetch!(before, field) == Map.fetch!(after_regroup, field)
    end

    assert Repo.get_by!(CozyCheckout.Correspondence.Assignment, message_id: second.id).reason ==
             "Preserve assignment"

    # Re-running the bulk operation is safe in the same transaction, too.
    Repo.query!("SELECT correspondence_regroup_subjects()")
    assert conversation(manual) == manual_id
  end

  test "historical subject merges preserve workflow priority and reminders" do
    early = DateTime.add(DateTime.utc_now(), 3600, :second)
    later = DateTime.add(early, 3600, :second)

    for {states, expected_state, expected_reminder} <- [
          {[{"needs_reply", early}, {"waiting_guest", later}], "needs_reply", early},
          {[{"needs_reply", nil}, {"waiting_guest", later}], "needs_reply", nil},
          {[{"done", nil}, {"waiting_guest", later}], "waiting_guest", later},
          {[{"done", nil}, {"done", nil}], "done", nil}
        ] do
      subject = Ecto.UUID.generate()

      messages =
        for {state, reminder} <- states do
          message = subject_mail(%{subject: subject})

          c =
            Repo.insert!(%CozyCheckout.Correspondence.Conversation{
              work_state: state,
              remind_at: reminder
            })

          Repo.update!(Ecto.Changeset.change(message, conversation_id: c.id))
        end

      Repo.query!("SELECT correspondence_regroup_subjects()")
      assert Enum.map(messages, &conversation/1) |> Enum.uniq() |> length() == 1
      merged = Repo.get!(CozyCheckout.Correspondence.Conversation, conversation(hd(messages)))
      assert merged.work_state == expected_state
      assert merged.remind_at == expected_reminder
      assert merged.work_source == "thread_merge"
    end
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

  test "thread previews use the latest reading text and messages retain chronological order" do
    root = mail("reading-root@school", [], [], "Older question")
    reply = mail("reading-reply@school", ["reading-root@school"], [], "Gluedlegacytext")

    Repo.update!(
      Ecto.Changeset.change(reply,
        sent_at: ~U[2026-12-03 12:00:00.000000Z],
        display_text: " \r\n\tDobrý den\n\n  " <> String.duplicate("ž", 600)
      )
    )

    assert {threads, 1} = query_count(fn -> Conversations.list(:all) end)
    assert [thread] = threads.entries
    assert thread.id == conversation(root)
    assert thread.total == 2
    assert thread.preview == "Dobrý den " <> String.duplicate("ž", 170)

    assert {messages, 1} =
             query_count(fn -> Correspondence.list_messages(:all, 1, "", false, thread.id) end)

    assert [older, newer] = messages.entries
    assert older.id == root.id
    assert newer.id == reply.id
    assert older.preview == "Older question"
    assert newer.preview == "Dobrý den " <> String.duplicate("ž", 390)
    refute Map.has_key?(newer, :display_text)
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
    assert {page, 1} = query_count(fn -> Conversations.list(first.id) end)
    [summary] = page.entries
    assert Enum.sort(summary.booking_ids) == Enum.sort([first.id, second.id])
    assert Enum.map(summary.bookings, & &1["id"]) == [first.id, second.id]
    assert Enum.all?(summary.bookings, &(&1["name"] == guest.name))
    assert hd(summary.bookings)["check_in_date"] == Date.to_iso8601(first.check_in_date)
    assert hd(summary.bookings)["check_out_date"] == Date.to_iso8601(first.check_out_date)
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

  test "list snippets exclude quoted headers and history without changing full content or query budgets" do
    root = mail("snippet-root@school", [], [], "Previous question")

    full =
      "Ano, potvrzuji.\n\n------- Původní zpráva -------\n" <>
        "Od: Earlier Sender <earlier@example.org>\nDatum: 10.12. 2026 16:10\n" <>
        "Komu: house@example.com\nPředmět: Re: Pobyt\nPředchozí dotaz."

    reply = mail("snippet-reply@school", ["snippet-root@school"], [], full)

    Repo.update!(
      Ecto.Changeset.change(reply,
        sent_at: ~U[2026-12-03 12:00:00.000000Z],
        display_text: full
      )
    )

    {:ok, _} = Correspondence.set_unread(reply.id, :all, true)
    assert {threads, 1} = query_count(fn -> Conversations.list(:all) end)
    assert [thread] = threads.entries
    assert thread.id == conversation(root)
    assert thread.preview == "Ano, potvrzuji."
    assert thread.total == 2
    assert thread.unread == 1

    assert {messages, 1} =
             query_count(fn -> Correspondence.list_messages(:all, 1, "", false, thread.id) end)

    assert [older, newer] = messages.entries
    assert older.preview == "Previous question"
    assert newer.preview == "Ano, potvrzuji."
    assert newer.sender == reply.sender
    refute Map.has_key?(newer, :display_text)
    assert Correspondence.get_content!(reply.id, :all).text == full
    assert Correspondence.get_body!(reply.id, :all) == full
    assert Repo.get!(Message, reply.id).unread
  end

  test "the latest quote-only message does not expose an older message as the thread preview" do
    root = mail("quote-root@school", [], [], "Older message body")
    quoted = "> From: earlier@example.org\n> Date: 10.12. 2026\n> Older message body"
    reply = mail("quote-reply@school", ["quote-root@school"], [], quoted)
    Repo.update!(Ecto.Changeset.change(reply, sent_at: ~U[2026-12-03 12:00:00.000000Z]))

    assert [thread] = Conversations.list(:all).entries
    assert thread.id == conversation(root)
    assert thread.preview == ""

    assert [_, %{preview: ""}] =
             Correspondence.list_messages(:all, 1, "", false, thread.id).entries

    assert Correspondence.get_content!(reply.id, :all).text == quoted
  end

  defp mail(id, reply \\ [], references \\ [], body \\ "Visible body") do
    {:ok, message} =
      Correspondence.create_message(%{
        direction: "incoming",
        sent_at: ~U[2026-12-02 12:00:00.000000Z],
        sender: %{"address" => "school@example.com"},
        recipients: [%{"address" => "house@example.com"}],
        subject: "Same subject #{String.replace(id, "@", " ")}",
        text_body: body,
        normalized_message_id: id,
        in_reply_to: reply,
        reference_ids: references,
        thread_headers_loaded: true
      })

    message
  end

  defp conversation(message), do: Repo.get!(Message, message.id).conversation_id

  defp subject_mail(attrs) do
    {:ok, message} =
      Correspondence.create_message(
        Map.merge(
          %{
            direction: "incoming",
            sent_at: ~U[2026-12-02 12:00:00.000000Z],
            sender: %{"address" => "school@example.com"},
            recipients: [%{"address" => "house@example.com"}],
            subject: "Reservation",
            text_body: "Visible body"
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
