defmodule CozyCheckout.CorrespondenceSettingsTest do
  use CozyCheckout.DataCase, async: false
  alias CozyCheckout.{Correspondence, Repo}
  alias CozyCheckout.Correspondence.{Draft, Drafts, Settings}

  test "one global row, explicit save, sanitization, stale update and empty signature" do
    first = Settings.get!()
    second = Settings.get!()

    assert {:ok, saved} =
             Settings.save(first, %{signature_html: "<p onclick='x'><b>House</b></p>"})

    assert Settings.get!().signature_html == "<p><strong>House</strong></p>"
    assert saved.signature_text == "House"
    assert {:error, cs} = Settings.save(second, %{signature_html: "<p>Stale</p>"})
    assert Keyword.has_key?(cs.errors, :base)
    assert {:ok, _} = Settings.save(saved, %{signature_html: ""})
    assert Settings.get!().signature_text == ""
    assert Repo.aggregate(Settings, :count) == 1
    assert {:error, _} = %Settings{} |> Settings.changeset(%{signature_html: ""}) |> Repo.insert()
  end

  test "compose and reply copy the current signature, reopening preserves individual edits" do
    {:ok, _} = Settings.save(Settings.get!(), %{signature_html: "<p><em>House</em></p>"})
    {:ok, compose} = Drafts.open("new", :all)

    {:ok, message} =
      Correspondence.create_message(%{
        direction: "incoming",
        sent_at: DateTime.utc_now(),
        sender: %{"address" => "guest@example.org"},
        subject: "Question",
        text_body: "Hello"
      })

    {:ok, reply} = Drafts.open(message.id, :all)
    assert compose.signature_html == reply.signature_html
    assert reply.signature == "House"
    {:ok, reply} = Drafts.save(reply, :all, %{signature_html: ""})
    {:ok, _} = Settings.save(Settings.get!(), %{signature_html: "<p>New house</p>"})
    assert {:ok, ^reply} = Drafts.open(message.id, :all)
    assert {:ok, ^compose} = Drafts.open("new", :all)
    assert {:ok, copied} = Drafts.save(reply, :all, Settings.snapshot())
    assert copied.signature == "New house"
    assert Repo.get!(Draft, compose.id).signature == "House"
  end

  test "legacy signatures and body remain untouched until explicitly edited" do
    {:ok, _} = Settings.save(Settings.get!(), %{signature_html: "<p>Global</p>"})
    legacy = Repo.insert!(%Draft{body: "<strong>literal</strong>", signature: "Old"})
    assert {:ok, ^legacy} = Drafts.open("new", :all)
    assert {:ok, edited} = Drafts.save(legacy, :all, %{subject: "New subject"})
    assert edited.body_html == nil
    assert edited.signature_html == nil
    assert edited.signature == "Old"
  end
end
