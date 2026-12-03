defmodule CozyCheckout.CorrespondenceContactsTest do
  use CozyCheckout.DataCase, async: false
  alias CozyCheckout.{Guests, Repo}
  alias CozyCheckout.Correspondence.{Contacts, Contact}

  test "exact matches ignore case and deleted guests, ambiguous matches remain unresolved" do
    {:ok, guest} = Guests.create_guest(%{name: "Jana", email: "Jana@example.org"})
    person = %{"address" => "JANA@example.org", "name" => "Mail name"}
    contacts = Contacts.lookup([person])
    assert contacts["jana@example.org"].id == guest.id
    assert Contacts.label(person, contacts) == "Jana"
    {:ok, _} = Guests.create_guest(%{name: "Jiná Jana", email: "jana@example.org"})
    assert is_nil(Contacts.lookup([person])["jana@example.org"])
    {:ok, _} = Guests.delete_guest(guest)
    assert Contacts.lookup([person])["jana@example.org"].name == "Jiná Jana"
  end

  test "explicit alias preserves the guest email and applies to subsequent correspondence" do
    {:ok, guest} = Guests.create_guest(%{name: "Škola", email: "school@example.org"})
    assert {:ok, _} = Contacts.link("TEACHER@example.org", guest.id)

    assert Contacts.lookup([%{"address" => "teacher@example.org"}])["teacher@example.org"].id ==
             guest.id

    assert Guests.get_guest!(guest.id).email == "school@example.org"
    {:ok, _} = Guests.delete_guest(guest)
    assert is_nil(Contacts.lookup([%{"address" => "teacher@example.org"}])["teacher@example.org"])
    assert {:error, :unavailable} = Contacts.link("another@example.org", guest.id)
  end

  test "creating and linking is atomic and repeating it reuses an existing exact guest" do
    assert {:error, %Ecto.Changeset{}} = Contacts.create("new@example.org", %{"name" => ""})
    assert Repo.aggregate(Contact, :count) == 0
    assert {:ok, contact} = Contacts.create("new@example.org", %{"name" => "Nový host"})
    assert {:ok, same} = Contacts.create("NEW@example.org", %{"name" => "Duplicitní"})
    assert same.guest_id == contact.guest_id
    assert Repo.aggregate(Guests.Guest, :count) == 1
    assert Repo.aggregate(Contact, :count) == 1
  end

  test "bulk lookup query count stays constant as the page grows" do
    {_, one} =
      CozyCheckout.QueryRecorder.record(fn ->
        Contacts.lookup([%{"address" => "one@example.org"}])
      end)

    people = for n <- 1..30, do: %{"address" => "guest#{n}@example.org"}
    {_, many} = CozyCheckout.QueryRecorder.record(fn -> Contacts.lookup(people) end)
    assert length(one) == 2
    assert length(many) == 2
  end

  test "incoming uses only the sender, outgoing uses recipients" do
    sender = %{"address" => "guest@example.org"}
    own = %{"address" => "house@example.org"}

    assert Contacts.people(%{direction: "incoming", sender: sender, recipients: [own]}) == [
             sender
           ]

    assert Contacts.people(%{direction: "outgoing", sender: own, recipients: [sender]}) == [
             sender
           ]
  end
end
