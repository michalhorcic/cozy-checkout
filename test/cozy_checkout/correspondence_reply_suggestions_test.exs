defmodule CozyCheckout.CorrespondenceReplySuggestionsTest do
  use CozyCheckout.DataCase, async: false
  import Ecto.Query
  alias CozyCheckout.{Correspondence, Repo}
  alias CozyCheckout.Correspondence.{Draft, Drafts, Message, Outbox, ReplySuggestions}
  alias CozyCheckout.Bookings.Booking
  alias CozyCheckout.Guests.Guest

  setup do
    keys = [:mailbox_reply_ai, :mailbox_smtp]
    previous = Map.new(keys, &{&1, Application.fetch_env(:cozy_checkout, &1)})

    Application.put_env(:cozy_checkout, :mailbox_reply_ai,
      enabled: true,
      api_key: "test",
      model: "test"
    )

    Application.put_env(:cozy_checkout, :mailbox_smtp,
      enabled: true,
      host: "smtp.example.org",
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

    source = message("source")
    {:ok, draft} = Drafts.open(source.id, :all)
    %{source: source, draft: draft}
  end

  defp message(body) do
    {:ok, message} =
      Correspondence.create_message(%{
        direction: "incoming",
        sent_at: DateTime.utc_now(),
        sender: %{"address" => "private@example.org"},
        recipients: [],
        subject: Ecto.UUID.generate(),
        text_body: body
      })

    message
  end

  defp booking do
    guest = Repo.insert!(Guest.changeset(%Guest{}, %{name: "Private guest"}))

    Repo.insert!(
      Booking.changeset(%Booking{}, %{
        guest_id: guest.id,
        check_in_date: ~D[2027-01-11],
        check_out_date: ~D[2027-01-15],
        adults: 2,
        notes: "secret billing details"
      })
    )
  end

  defp proposal(snapshot),
    do:
      Map.merge(Map.take(snapshot, [:draft_id, :version, :message_id]), %{
        body: "AI text",
        warnings: []
      })

  test "context is bounded, source included, other stays, irrelevant and other threads excluded",
       %{source: source, draft: draft} do
    stay = booking()
    other = booking()
    Correspondence.assign_message(source.id, stay.id)

    for i <- 1..12 do
      mail = message(String.duplicate("á", 5000) <> to_string(i))

      Repo.update_all(from(m in Message, where: m.id == ^mail.id),
        set: [conversation_id: source.conversation_id]
      )

      Correspondence.assign_message(mail.id, stay.id)
    end

    for {body, action} <- [
          {"OTHER STAY SECRET", :other},
          {"IRRELEVANT SECRET", :irrelevant},
          {"UNASSIGNED SECRET", :unassigned}
        ] do
      mail = message(body)

      Repo.update_all(from(m in Message, where: m.id == ^mail.id),
        set: [conversation_id: source.conversation_id]
      )

      case action do
        :other -> Correspondence.assign_message(mail.id, other.id)
        :irrelevant -> Correspondence.mark_irrelevant(mail.id)
        :unassigned -> :ok
      end
    end

    message("OTHER THREAD SECRET")
    assert {:ok, snapshot} = ReplySuggestions.prepare(draft, :all, "Clarify dates")
    assert length(snapshot.context.messages) == 8
    assert Enum.any?(snapshot.context.messages, &(&1.source and &1.text == "source"))
    assert Enum.all?(snapshot.context.messages, &(String.length(&1.text) <= 2800))
    encoded = Jason.encode!(snapshot.context)
    refute encoded =~ "SECRET"
    refute encoded =~ "Private guest"
    refute encoded =~ "private@example.org"
    refute encoded =~ "billing"
    assert snapshot.context.verified_booking.check_in_date == ~D[2027-01-11]
    assert snapshot.context.verified_booking.adults == 2
    assert map_size(snapshot.context.verified_booking) == 7
  end

  test "context query count stays constant as the thread grows", %{source: source, draft: draft} do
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
      assert {:ok, _} = ReplySuggestions.prepare(draft, :all, "")
      baseline = Process.get(key)

      for _ <- 1..20 do
        mail = message("More messages")

        Repo.update_all(from(m in Message, where: m.id == ^mail.id),
          set: [conversation_id: source.conversation_id]
        )
      end

      Process.put(key, 0)
      assert {:ok, snapshot} = ReplySuggestions.prepare(draft, :all, "")
      assert Process.get(key) == baseline
      assert length(snapshot.context.messages) == 8
    after
      :telemetry.detach(key)
      Process.delete(key)
    end
  end

  test "API failure preserves manual draft and allows ordinary manual enqueue", %{draft: draft} do
    defaults = Req.default_options()
    Req.default_options(plug: {Req.Test, __MODULE__})
    Req.Test.verify_on_exit!()
    on_exit(fn -> Req.default_options(defaults) end)
    {:ok, saved} = Drafts.save(draft, :all, %{body: "Manual answer"})
    {:ok, snapshot} = ReplySuggestions.prepare(saved, :all, "")
    Req.Test.expect(__MODULE__, fn conn -> Req.Test.transport_error(conn, :timeout) end)
    assert {:error, :unavailable} = ReplySuggestions.generate(snapshot)
    assert Repo.get!(Draft, draft.id) == saved

    assert {:ok, outgoing} =
             Outbox.enqueue(saved, :all, %{to: "guest@example.org", subject: "Manual reply"})

    assert outgoing.body == "Manual answer"
    assert outgoing.state == "queued"
  end

  test "standalone compose has no conversation for AI context" do
    {:ok, draft} = Drafts.open("new", :all)
    assert is_nil(draft.message_id)
    assert {:error, :unavailable} = ReplySuggestions.prepare(draft, :all, "")
  end

  test "unassigned source has no booking facts and scope and irrelevance are checked", %{
    source: source,
    draft: draft
  } do
    assert {:ok, %{context: %{verified_booking: nil}}} = ReplySuggestions.prepare(draft, nil, "")
    assert {:error, :unavailable} = ReplySuggestions.prepare(draft, Ecto.UUID.generate(), "")
    Correspondence.mark_irrelevant(source.id)
    assert {:error, :unavailable} = ReplySuggestions.prepare(draft, :all, "")
  end

  test "explicit adoption changes only body and preserves source and all recipients", %{
    source: source,
    draft: draft
  } do
    before = Repo.get!(Message, source.id)
    {:ok, snapshot} = ReplySuggestions.prepare(draft, :all, "")
    assert Repo.get!(Draft, draft.id) == draft
    assert {:ok, adopted} = ReplySuggestions.adopt(draft, :all, proposal(snapshot))
    assert adopted.body == "AI text"

    assert Map.take(adopted, [:to, :cc, :subject, :signature]) ==
             Map.take(draft, [:to, :cc, :subject, :signature])

    assert Repo.get!(Message, source.id) == before
  end

  test "AI replaces formatted body with escaped text and preserves the formatted signature", %{
    draft: draft
  } do
    {:ok, draft} =
      Drafts.save(draft, :all, %{
        body_html: "<p><strong>Old body</strong></p>",
        signature_html: "<p><em>House</em></p>"
      })

    {:ok, snapshot} = ReplySuggestions.prepare(draft, :all, "")
    suggestion = Map.put(proposal(snapshot), :body, "<strong>AI literal</strong>")
    assert {:ok, adopted} = ReplySuggestions.adopt(draft, :all, suggestion)
    assert adopted.body == "<strong>AI literal</strong>"
    assert adopted.body_html == "<p>&lt;strong&gt;AI literal&lt;/strong&gt;</p>"
    assert adopted.signature_html == draft.signature_html
  end

  test "manual edits in this or another window, discard and frozen outbox block adoption", %{
    draft: draft
  } do
    {:ok, snapshot} = ReplySuggestions.prepare(draft, :all, "")
    {:ok, edited} = Drafts.save(draft, :all, %{body: "Manual"})
    assert {:error, :stale_draft} = ReplySuggestions.adopt(edited, :all, proposal(snapshot))
    assert {:error, %Ecto.Changeset{}} = ReplySuggestions.adopt(draft, :all, proposal(snapshot))
    assert Repo.get!(Draft, draft.id).body == "Manual"
    assert {:error, :unavailable} = ReplySuggestions.prepare(draft, :all, "")
    {:ok, current} = ReplySuggestions.prepare(edited, :all, "")

    {:ok, outgoing} =
      Outbox.enqueue(edited, :all, %{
        body: "Frozen manual",
        subject: "Reply",
        to: "guest@example.org"
      })

    assert {:error, :frozen} = ReplySuggestions.adopt(edited, :all, proposal(current))
    assert {:error, :unavailable} = ReplySuggestions.prepare(edited, :all, "")
    assert Repo.get!(CozyCheckout.Correspondence.Outgoing, outgoing.id).body == "Frozen manual"
  end

  test "discard and reopen cannot accept a proposal for a previous draft", %{
    source: source,
    draft: draft
  } do
    {:ok, snapshot} = ReplySuggestions.prepare(draft, :all, "")
    {:ok, _} = Drafts.discard(draft, :all)
    {:ok, fresh} = Drafts.open(source.id, :all)
    assert {:error, :stale_draft} = ReplySuggestions.adopt(fresh, :all, proposal(snapshot))
    assert Repo.get!(Draft, fresh.id).body == ""
  end
end
