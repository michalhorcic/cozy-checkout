defmodule CozyCheckout.CorrespondenceDraftsTest do
  use CozyCheckout.DataCase, async: false
  alias CozyCheckout.{Correspondence, Repo}
  alias CozyCheckout.Correspondence.{Draft, Drafts, MIME, Message}

  defp message(attrs \\ %{}) do
    {:ok, message} =
      Correspondence.create_message(
        Map.merge(
          %{
            direction: "incoming",
            sent_at: DateTime.utc_now(),
            sender: %{"address" => "sender@school.cz"},
            recipients: [%{"address" => "other@school.cz"}],
            to_recipients: [%{"address" => "other@school.cz"}],
            cc_recipients: [%{"address" => "copy@school.cz"}],
            reply_to: [%{"address" => "reply@school.cz"}],
            subject: Ecto.UUID.generate(),
            text_body: "Original"
          },
          attrs
        )
      )

    message
  end

  test "standalone draft persists globally and does not create an imported message" do
    assert {:ok, draft} = Drafts.open("new", :all)
    assert is_nil(draft.message_id)
    assert draft.to == ""
    assert {:ok, saved} = Drafts.save(draft, :all, %{body: "New email", subject: "Ahoj"})
    assert {:ok, ^saved} = Drafts.open("new", nil)
    assert Repo.aggregate(Message, :count) == 0

    assert {:error, %Ecto.Changeset{}} =
             Drafts.save(draft, :all, %{body: "Stale standalone draft"})

    assert {:error, %Ecto.Changeset{}} = Drafts.discard(draft, :all)

    assert {:error, :unavailable} =
             Drafts.save(saved, Ecto.UUID.generate(), %{body: "Wrong scope"})

    assert {:ok, _} = Drafts.discard(saved, :all)
    assert Repo.aggregate(Draft, :count) == 0
  end

  test "reply preview uses the same visibility scope and has no standalone source" do
    source = message()
    assert %{id: id, text: "Original"} = Drafts.preview(source.id, nil)
    assert id == source.id
    assert is_nil(Drafts.preview(source.id, Ecto.UUID.generate()))
    assert is_nil(Drafts.preview("new", :all))
    assert is_nil(Drafts.preview(nil, :all))
    assert is_nil(Drafts.preview(Ecto.UUID.generate(), :all))
    assert {:ok, _} = Correspondence.mark_irrelevant(source.id)
    assert is_nil(Drafts.preview(source.id, :all))
  end

  test "thread indicator tracks drafts and reopening prefers an older saved draft" do
    first = message(%{normalized_message_id: "first@example.org"})

    second =
      message(%{in_reply_to: ["first@example.org"], sent_at: DateTime.add(first.sent_at, 60)})

    {:ok, draft} = Drafts.open(first.id, :all)
    {:ok, draft} = Drafts.save(draft, :all, %{body: "Work in progress"})
    assert Drafts.latest(second.conversation_id, :all) == first.id

    assert Enum.find(
             CozyCheckout.Correspondence.Conversations.list(:all).entries,
             &(&1.id == second.conversation_id)
           ).has_draft

    assert Enum.find(Correspondence.list_messages(:all).entries, &(&1.id == first.id)).has_draft
    assert {:ok, _} = Drafts.discard(draft, :all)
    refute hd(CozyCheckout.Correspondence.Conversations.list(:all).entries).has_draft
  end

  test "draft survives reopening, preserves source and does not change read or work state" do
    message = message()
    before = Repo.get!(Message, message.id)
    {:ok, draft} = Drafts.open(message.id, :all)
    assert draft.to == "reply@school.cz"
    assert {:ok, saved} = Drafts.save(draft, :all, %{body: "Answer", signature: "House", cc: ""})
    assert {:ok, ^saved} = Drafts.open(message.id, :all)
    assert Repo.get!(Message, message.id) == before
    assert Correspondence.mail_counts().needs_reply == 1
    assert Repo.aggregate(Draft, :count) == 1
  end

  test "stale save and discard cannot overwrite another operator" do
    message = message()
    {:ok, first} = Drafts.open(message.id, :all)
    {:ok, second} = Drafts.open(message.id, :all)
    assert {:ok, saved} = Drafts.save(first, :all, %{body: "First operator"})
    assert {:error, %Ecto.Changeset{}} = Drafts.save(second, :all, %{body: "Stale operator"})
    assert {:error, %Ecto.Changeset{}} = Drafts.discard(second, :all)
    assert Repo.get!(Draft, first.id).body == "First operator"
    assert {:ok, _} = Drafts.discard(saved, :all)
    assert {:ok, reopened} = Drafts.open(message.id, :all)
    assert reopened.body == ""
  end

  test "scope and irrelevance are rechecked on open, save, recipients and templates" do
    message = message()
    {:ok, draft} = Drafts.open(message.id, nil)
    assert {:error, :unavailable} = Drafts.open(message.id, Ecto.UUID.generate())
    assert {:ok, _} = Correspondence.mark_irrelevant(message.id)
    assert {:error, :unavailable} = Drafts.save(draft, nil, %{body: "Hidden"})
    assert {:error, :unavailable} = Drafts.discard(draft, :all)
    assert {:error, :unavailable} = Drafts.open(message.id, :all)
    assert {:error, :unavailable} = Drafts.reply_recipients(message.id, :all, true)
    assert {:error, :unavailable} = Drafts.template("contact", message.id, :all)
  end

  test "reply all is explicit, deduplicated and excludes configured own addresses" do
    own = Application.fetch_env!(:cozy_checkout, :email_from_address)

    message =
      message(%{
        to_recipients: [%{"address" => own}, %{"address" => "other@school.cz"}],
        cc_recipients: [%{"address" => "REPLY@school.cz"}, %{"address" => "copy@school.cz"}]
      })

    assert {:ok, %{to: "reply@school.cz", cc: ""}} =
             Drafts.reply_recipients(message.id, :all, false)

    assert {:ok, %{to: "reply@school.cz", cc: "other@school.cz, copy@school.cz"}} =
             Drafts.reply_recipients(message.id, :all, true)

    assert {:ok, draft} = Drafts.open(message.id, :all)
    assert draft.cc == ""
  end

  test "historical metadata warns and invalid reply-to falls back to sender without parsing quoted text" do
    message = message(%{reply_to: nil, to_recipients: nil, cc_recipients: nil})

    assert {:ok, %{to: "sender@school.cz", headers_available: false}} =
             Drafts.reply_recipients(message.id, :all, false)

    invalid = message(%{reply_to: [%{"address" => "bad\r\nBcc: other@school.cz"}]})
    assert {:ok, %{to: "sender@school.cz"}} = Drafts.reply_recipients(invalid.id, :all, false)
  end

  test "templates leave missing facts visible and incomplete drafts can be saved but headers are bounded" do
    message = message()
    assert {:ok, text} = Drafts.template("arrival", message.id, :all)
    assert text =~ "{{check_in_date}}"
    assert text =~ "{{arrival_time}}"
    {:ok, draft} = Drafts.open(message.id, :all)
    assert {:ok, saved} = Drafts.save(draft, :all, %{body: text, to: "", subject: ""})

    assert {:error, %Ecto.Changeset{}} =
             Drafts.save(saved, :all, %{subject: "Hello\r\nBcc: x@y.cz"})

    assert {:error, %Ecto.Changeset{}} =
             Drafts.save(saved, :all, %{body: String.duplicate("x", 100_001)})
  end

  test "opening one draft has a fixed query budget and does not fetch message bodies" do
    first = message()
    Drafts.open(first.id, :all)
    {_, short} = CozyCheckout.QueryRecorder.record(fn -> Drafts.open(first.id, :all) end)
    for _ <- 1..22, do: message()
    {_, long} = CozyCheckout.QueryRecorder.record(fn -> Drafts.open(first.id, :all) end)
    assert length(short) == length(long)
    refute Enum.any?(long, &String.contains?(&1, "text_body"))
  end

  test "MIME stores reply metadata without changing the historical content fingerprint" do
    raw =
      "From: Sender <sender@school.cz>\r\nTo: other@school.cz\r\nCc: copy@school.cz\r\nReply-To: Reply <reply@school.cz>\r\nSubject: Hello\r\nContent-Type: text/plain\r\n\r\nText"

    assert {:ok, attrs} = MIME.decode(raw, "incoming", DateTime.utc_now())
    assert [%{"address" => "reply@school.cz"}] = attrs.reply_to
    assert [%{"address" => "other@school.cz"}] = attrs.to_recipients
    assert [%{"address" => "copy@school.cz"}] = attrs.cc_recipients

    {:ok, without_reply} =
      MIME.decode(
        String.replace(raw, "Reply-To: Reply <reply@school.cz>\r\n", ""),
        "incoming",
        DateTime.utc_now()
      )

    assert without_reply.content_fingerprint == attrs.content_fingerprint
  end
end
