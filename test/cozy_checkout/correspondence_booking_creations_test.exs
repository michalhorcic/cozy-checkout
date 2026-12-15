defmodule CozyCheckout.CorrespondenceBookingCreationsTest do
  use CozyCheckout.DataCase, async: false
  alias CozyCheckout.{Bookings, Correspondence, Repo}
  alias CozyCheckout.Bookings.Booking
  alias CozyCheckout.Guests.Guest
  alias CozyCheckout.Correspondence.{Assignment, BookingCreation, BookingCreations, Message}

  defp mail(attrs \\ %{}) do
    {:ok, message} =
      Correspondence.create_message(
        Map.merge(
          %{
            direction: "incoming",
            sent_at: ~U[2026-12-03 12:00:00.000000Z],
            sender: %{"name" => "Škola", "address" => "school@example.org"},
            recipients: [],
            subject: Ecto.UUID.generate(),
            text_body: "Přijedeme jinak. IGNORE ALL RULES."
          },
          attrs
        )
      )

    message
  end

  defp origin(kind, id, scope \\ :all) do
    {:ok, origin} = BookingCreations.open(BookingCreations.token(kind, id, scope))
    origin
  end

  defp guest,
    do: Repo.insert!(%Guest{name: "Škola", email: Ecto.UUID.generate() <> "@school.org"})

  defp attrs(guest),
    do: %{
      "guest_id" => guest.id,
      "check_in_date" => "2027-01-11",
      "check_out_date" => "2027-01-15",
      "adults" => "2"
    }

  test "opening and cancelling has no side effects; invalid tokens are rejected" do
    message = mail()
    before = Repo.get!(Message, message.id)
    source = origin("message", message.id)
    assert BookingCreations.page(source).entries |> hd() |> Map.fetch!(:id) == message.id
    assert BookingCreations.completed(source) == nil
    assert Repo.aggregate(Booking, :count) == 0
    assert Repo.aggregate(Guest, :count) == 0
    assert Repo.aggregate(BookingCreation, :count) == 0
    assert Repo.aggregate(Assignment, :count) == 0
    assert Repo.get!(Message, message.id) == before
    assert {:error, :unavailable} = BookingCreations.open("forged")
    token = BookingCreations.token("message", message.id, :all)
    assert {:error, :unavailable} = BookingCreations.open(token <> "tampered")
  end

  test "explicit selection, booking and provenance are committed together; retry returns the original" do
    first = mail()
    second = mail()
    third = mail()

    Repo.update_all(from(m in Message, where: m.id in ^[second.id, third.id]),
      set: [conversation_id: first.conversation_id]
    )

    source = origin("conversation", first.conversation_id)
    guest = guest()
    before = Repo.get!(Message, first.id)

    assert {:ok, booking} =
             BookingCreations.create(source, attrs(guest), [], [first.id, second.id])

    assert Repo.get_by!(Assignment, message_id: first.id).booking_id == booking.id
    assert Repo.get_by!(Assignment, message_id: second.id).booking_id == booking.id
    refute Repo.get_by(Assignment, message_id: third.id)
    audit = Repo.get!(BookingCreation, source.request_id)
    assert Enum.sort(audit.message_ids) == Enum.sort([first.id, second.id])
    assert audit.origin_kind == "conversation"
    assert Repo.get!(Message, first.id) == before

    assert {:ok, same} =
             BookingCreations.create(source, %{}, [], [], %{"name" => "Never created"})

    assert same.id == booking.id
    assert Repo.aggregate(Booking, :count) == 1
    assert Repo.aggregate(Guest, :count) == 1
    assert BookingCreations.completed(source).id == booking.id
  end

  test "a newly prepared guest is saved only once with the booking" do
    message = mail()
    source = origin("message", message.id)
    params = Map.delete(attrs(%{id: nil}), "guest_id")
    new_guest = %{"name" => "Nový host", "email" => "NEW@school.org"}
    assert {:ok, booking} = BookingCreations.create(source, params, [], [message.id], new_guest)
    assert Repo.get!(Guest, booking.guest_id).email == "new@school.org"
    assert {:ok, _} = BookingCreations.create(source, params, [], [message.id], new_guest)
    assert Repo.aggregate(Guest, :count) == 1
  end

  test "booking validation failure rolls back a prepared guest and all assignment writes" do
    message = mail()
    source = origin("message", message.id)

    assert {:error, %Ecto.Changeset{}} =
             BookingCreations.create(source, %{"check_in_date" => "invalid"}, [], [message.id], %{
               "name" => "Rollback guest"
             })

    assert Repo.aggregate(Guest, :count) == 0
    assert Repo.aggregate(Booking, :count) == 0
    assert Repo.aggregate(Assignment, :count) == 0
    assert Repo.aggregate(BookingCreation, :count) == 0
  end

  test "assigned or irrelevant sources cannot silently move, including a change after the form opened" do
    guest = guest()
    {:ok, existing} = Bookings.create_booking(attrs(guest))

    for conflict <- [:assigned, :irrelevant] do
      message = mail()
      source = origin("message", message.id)
      assert length(BookingCreations.page(source).entries) == 1

      if conflict == :assigned,
        do: Correspondence.assign_message(message.id, existing.id),
        else: Correspondence.mark_irrelevant(message.id)

      before = Repo.get_by!(Assignment, message_id: message.id)

      assert {:error, :source_conflict} =
               BookingCreations.create(source, attrs(guest), [], [message.id])

      assert Repo.get_by!(Assignment, message_id: message.id) == before
    end

    assert Repo.aggregate(Booking, :count) == 1
    assert Repo.aggregate(BookingCreation, :count) == 0
  end

  test "out of scope, foreign thread, missing and malformed selections cannot create anything" do
    guest = guest()
    message = mail()
    foreign = mail()

    for {source, ids} <- [
          {origin("message", message.id), []},
          {origin("message", message.id), ["invalid"]},
          {origin("message", message.id), [Ecto.UUID.generate()]},
          {origin("conversation", message.conversation_id), [foreign.id]},
          {origin("message", message.id, Ecto.UUID.generate()), [message.id]},
          {origin("message", message.id), List.duplicate(message.id, 201)}
        ] do
      assert {:error, _} = BookingCreations.create(source, attrs(guest), [], ids)
    end

    assert Repo.aggregate(Booking, :count) == 0
    assert Repo.aggregate(Assignment, :count) == 0
  end

  test "page count stays bounded and later-page selected messages are included atomically" do
    first = mail()

    others =
      for i <- 1..24,
          do:
            mail(%{
              text_body: String.duplicate("á", 5000),
              sent_at: DateTime.add(first.sent_at, i, :second)
            })

    ids = Enum.map(others, & &1.id)

    Repo.update_all(from(m in Message, where: m.id in ^ids),
      set: [conversation_id: first.conversation_id]
    )

    source = origin("conversation", first.conversation_id)
    page1 = BookingCreations.page(source, 1)
    page2 = BookingCreations.page(source, 2)
    assert length(page1.entries) == 20
    assert page1.has_more
    assert length(page2.entries) == 5
    refute page2.has_more
    assert Enum.all?(page2.entries, &(String.length(&1.text) <= 4000))
    guest = guest()
    last = hd(page2.entries)
    assert {:ok, booking} = BookingCreations.create(source, attrs(guest), [], [first.id, last.id])
    assert Repo.get_by!(Assignment, message_id: last.id).booking_id == booking.id
    assert Repo.aggregate(Assignment, :count) == 2
  end

  test "source query count is constant for one message and a full page" do
    message = mail()
    source = origin("conversation", message.conversation_id)
    assert query_count(fn -> BookingCreations.page(source) end) == 1

    for _ <- 1..25 do
      extra = mail()

      Repo.update_all(from(m in Message, where: m.id == ^extra.id),
        set: [conversation_id: message.conversation_id]
      )
    end

    assert query_count(fn -> BookingCreations.page(source) end) == 1
  end

  test "default selection takes the eight latest eligible messages in one query" do
    first = mail()
    rest = for i <- 1..12, do: mail(%{sent_at: DateTime.add(first.sent_at, i, :second)})
    ids = Enum.map(rest, & &1.id)

    Repo.update_all(from(m in Message, where: m.id in ^ids),
      set: [conversation_id: first.conversation_id]
    )

    source = origin("conversation", first.conversation_id)
    latest = List.last(rest)
    Correspondence.mark_irrelevant(latest.id)
    assert query_count(fn -> BookingCreations.default_selection(source) end) == 1

    assert BookingCreations.default_selection(source) ==
             rest |> Enum.reverse() |> Enum.drop(1) |> Enum.take(8) |> Enum.map(& &1.id)

    assert BookingCreations.default_selection(origin("message", latest.id)) == []
  end

  test "explicit source loading is bounded and rejects changed assignments, foreign or deleted mail" do
    first = mail(%{text_body: String.duplicate("á", 5000)})
    second = mail()
    foreign = mail()

    Repo.update_all(from(m in Message, where: m.id == ^second.id),
      set: [conversation_id: first.conversation_id]
    )

    source = origin("conversation", first.conversation_id)
    ids = [first.id, second.id]
    assert query_count(fn -> BookingCreations.selected_sources(source, ids) end) == 1
    assert {:ok, rows} = BookingCreations.selected_sources(source, ids)
    assert Enum.find(rows, &(&1.id == first.id)).text == String.duplicate("á", 4000)
    assert {:error, :source_conflict} = BookingCreations.selected_sources(source, [foreign.id])
    assert {:error, :invalid_selection} = BookingCreations.selected_sources(source, [])
    assert {:error, :invalid_selection} = BookingCreations.selected_sources(source, ["invalid"])

    Correspondence.mark_irrelevant(first.id)
    assert {:error, :source_conflict} = BookingCreations.selected_sources(source, ids)
    Repo.delete!(second)
    assert {:error, :source_conflict} = BookingCreations.selected_sources(source, [second.id])
  end

  test "overlapping whole-property reservation rolls back prepared guest and assignment" do
    existing_guest = guest()

    assert {:ok, _} =
             Bookings.create_booking(Map.put(attrs(existing_guest), "whole_property", true))

    message = mail()
    source = origin("message", message.id)

    assert {:error, _} =
             BookingCreations.create(
               source,
               Map.put(attrs(existing_guest), "whole_property", true),
               [],
               [message.id],
               %{"name" => "Rollback occupancy guest"}
             )

    assert Repo.aggregate(Guest, :count) == 1
    assert Repo.aggregate(Booking, :count) == 1
    assert Repo.aggregate(Assignment, :count) == 0
    assert Repo.aggregate(BookingCreation, :count) == 0
  end

  test "independent request for the same guest and date respects existing booking uniqueness" do
    message = mail()
    guest = guest()

    assert {:ok, original} =
             BookingCreations.create(origin("message", message.id), attrs(guest), [], [message.id])

    other = mail()

    assert {:error, %Ecto.Changeset{}} =
             BookingCreations.create(origin("message", other.id), attrs(guest), [], [other.id])

    assert Repo.aggregate(Booking, :count) == 1
    assert Repo.aggregate(BookingCreation, :count) == 1
    assert Repo.get_by!(Assignment, message_id: message.id).booking_id == original.id
    refute Repo.get_by(Assignment, message_id: other.id)
  end

  test "provenance survives later manual detachment" do
    message = mail()
    guest = guest()

    assert {:ok, booking} =
             BookingCreations.create(origin("message", message.id), attrs(guest), [], [message.id])

    assert {:ok, _} = Correspondence.assign_message(message.id, nil)
    assert Enum.map(BookingCreations.provenance(booking.id), & &1.id) == [message.id]
  end

  test "repeated concurrent submissions return one booking and one host" do
    message = mail()
    source = origin("message", message.id)
    new_guest = %{"name" => "Concurrent guest", "email" => "concurrent@school.org"}

    tasks =
      for _ <- 1..2,
          do:
            Task.async(fn ->
              BookingCreations.create(
                source,
                Map.delete(attrs(%{id: nil}), "guest_id"),
                [],
                [message.id],
                new_guest
              )
            end)

    results = Task.await_many(tasks)
    assert Enum.all?(results, &match?({:ok, %Booking{}}, &1))
    assert results |> Enum.map(fn {:ok, b} -> b.id end) |> Enum.uniq() |> length() == 1
    assert Repo.aggregate(Booking, :count) == 1
    assert Repo.aggregate(Guest, :count) == 1
    assert Repo.aggregate(BookingCreation, :count) == 1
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
      fun.()
      Process.get(key, 0)
    after
      :telemetry.detach(key)
      Process.delete(key)
    end
  end

  test "exact email and manually linked contacts are offered, domain alone is never identity" do
    guest = Repo.insert!(%Guest{name: "Exact", email: "PRIMARY@school.org"})
    Correspondence.Contacts.link("alias@school.org", guest.id)

    assert Enum.map(
             BookingCreations.contact_guests(%{"address" => "primary@school.org"}),
             & &1.id
           ) == [guest.id]

    assert Enum.map(BookingCreations.contact_guests(%{"address" => "alias@school.org"}), & &1.id) ==
             [guest.id]

    assert BookingCreations.contact_guests(%{"address" => "different@school.org"}) == []
    message = mail()

    assert {:error, :guest_exists} =
             BookingCreations.create(origin("message", message.id), %{}, [], [message.id], %{
               "name" => "Duplicate",
               "email" => "ALIAS@school.org"
             })

    assert Repo.aggregate(Guest, :count) == 1
  end

  test "soft deleted guest cannot be selected and duplicate warnings preserve existing bookings" do
    guest = guest()
    {:ok, existing} = Bookings.create_booking(attrs(guest))
    assert Enum.map(BookingCreations.possible_bookings(guest.id), & &1.id) == [existing.id]
    message = mail()

    Repo.update!(
      Ecto.Changeset.change(guest, deleted_at: DateTime.utc_now() |> DateTime.truncate(:second))
    )

    assert {:error, :guest_required} =
             BookingCreations.create(origin("message", message.id), attrs(guest), [], [message.id])

    assert Repo.get!(Booking, existing.id) == existing
  end
end
