defmodule CozyCheckout.CorrespondenceSuggestionsTest do
  use CozyCheckout.DataCase, async: false
  alias CozyCheckout.{Correspondence, Repo}
  alias CozyCheckout.Correspondence.{Assignment, Suggestions}
  alias CozyCheckout.Bookings.Booking
  alias CozyCheckout.Guests.Guest

  setup do
    previous = Application.get_env(:cozy_checkout, :correspondence_matching)

    Application.put_env(:cozy_checkout, :correspondence_matching,
      days_before: 180,
      days_after: 30
    )

    on_exit(fn ->
      if previous,
        do: Application.put_env(:cozy_checkout, :correspondence_matching, previous),
        else: Application.delete_env(:cozy_checkout, :correspondence_matching)
    end)

    :ok
  end

  test "exact counterparty depends on direction, ignores case and does not use subject or public domains" do
    guest = guest("school@example.com")
    booking = booking(guest)
    incoming = message("incoming", "SCHOOL@EXAMPLE.COM", ["house@example.com"])

    outgoing =
      message("outgoing", "house@example.com", [
        "other@example.com",
        "school@example.com",
        "school@example.com"
      ])

    wrong_in = message("incoming", "other@example.com", ["school@example.com"])
    wrong_out = message("outgoing", "school@example.com", ["other@example.com"])
    same_domain = message("incoming", "someone@example.com", [])

    suggestions =
      Suggestions.list(Enum.map([incoming, outgoing, wrong_in, wrong_out, same_domain], & &1.id))

    assert [%{id: id, total: 1}] = suggestions[incoming.id]
    assert id == booking.id
    assert [%{id: ^id, total: 1}] = suggestions[outgoing.id]
    refute Map.has_key?(suggestions, wrong_in.id)
    refute Map.has_key?(suggestions, wrong_out.id)
    refute Map.has_key?(suggestions, same_domain.id)
    assert Repo.aggregate(Assignment, :count) == 0
  end

  test "private-domain suggestions work in both directions and exact addresses rank first" do
    exact_guest = guest("teacher@school-private.cz")
    domain_guest = guest("office@school-private.cz")
    exact_booking = booking(exact_guest, "upcoming", ~D[2026-12-25])
    domain_booking = booking(domain_guest)
    incoming = message("incoming", "TEACHER@SCHOOL-PRIVATE.CZ", [])
    outgoing = message("outgoing", "house@example.com", ["other@school-private.cz"])

    assert [
             %{id: exact_id, match_kind: "exact"},
             %{id: domain_id, match_kind: "domain", domain: "school-private.cz"}
           ] = Suggestions.list([incoming.id])[incoming.id]

    assert exact_id == exact_booking.id
    assert domain_id == domain_booking.id
    assert Enum.all?(Suggestions.list([outgoing.id])[outgoing.id], &(&1.match_kind == "domain"))
    wrong_in = message("incoming", "other@unrelated-school.cz", [exact_guest.email])
    wrong_out = message("outgoing", exact_guest.email, ["other@unrelated-school.cz"])
    assert Suggestions.list([wrong_in.id, wrong_out.id]) == %{}

    assert Repo.aggregate(Assignment, :count) == 0
    assert {:ok, confirmed} = Suggestions.confirm(outgoing.id, domain_booking.id)
    assert confirmed.reason =~ "shodná organizační doména school-private.cz"
    assert confirmed.source == "manual"
  end

  test "global, Czech and legacy providers block domain-only matching but keep exact matching" do
    for domain <-
          ~w(gmail.com yahoo.com outlook.com hotmail.com icloud.com proton.me gmx.de mail.ru seznam.cz email.cz post.cz centrum.cz atlas.cz volny.cz tiscali.cz cbox.cz mujmail.cz quick.cz iol.cz wo.cz hey.com ik.me etik.com ikmail.com zoznam.sk) do
      guest = guest("contact@#{domain}")
      booking = booking(guest)
      different = message("incoming", "other@#{domain}", [])

      assert Suggestions.list([different.id]) == %{},
             "Public domain should be excluded: #{domain}"

      exact = message("incoming", guest.email, [])
      assert [%{id: id, match_kind: "exact"}] = Suggestions.list([exact.id])[exact.id]
      assert id == booking.id
    end
  end

  test "domain boundaries, malformed addresses and own domain do not create false proposals" do
    guest = guest("contact@school-private.cz")
    booking(guest)

    for sender <- [
          "other@sub.school-private.cz",
          "other@school-private.cz.attacker.com",
          "other@@school-private.cz",
          "other@school-private..cz"
        ] do
      mail = message("incoming", sender, [])
      assert Suggestions.list([mail.id]) == %{}
    end

    public_sub = guest("contact@staff.gmail.com")
    booking(public_sub)
    mail = message("incoming", "other@staff.gmail.com", [])
    assert Suggestions.list([mail.id]) == %{}

    for domain <- ["127.0.0.1", "localhost"] do
      invalid = guest("contact@#{domain}")
      booking(invalid)
      mail = message("incoming", "other@#{domain}", [])
      assert Suggestions.list([mail.id]) == %{}
    end

    own =
      Application.get_env(:cozy_checkout, :email_from_address) |> String.split("@") |> List.last()

    same_own = guest("staff@#{own}")
    booking(same_own)
    mail = message("incoming", "other@#{own}", [])
    assert Suggestions.list([mail.id]) == %{}
  end

  test "changed public-domain classification invalidates a stale proposal at confirmation" do
    guest = guest("office@private-new-school.cz")
    booking = booking(guest)
    mail = message("incoming", "teacher@private-new-school.cz", [])
    assert [%{match_kind: "domain"}] = Suggestions.list([mail.id])[mail.id]
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    Repo.insert_all("correspondence_public_email_domains", [
      %{
        id: Ecto.UUID.dump!(Ecto.UUID.generate()),
        domain: "private-new-school.cz",
        inserted_at: now,
        updated_at: now
      }
    ])

    assert Suggestions.list([mail.id]) == %{}
    assert {:error, :stale_suggestion} = Suggestions.confirm(mail.id, booking.id)
  end

  test "inclusive window is relative to message date and handles Prague midnight" do
    guest = guest("school@example.com")
    booking = booking(guest)

    for {date, expected} <- [
          {Date.add(booking.check_in_date, -180), true},
          {Date.add(booking.check_in_date, -181), false},
          {Date.add(booking.check_out_date, 30), true},
          {Date.add(booking.check_out_date, 31), false}
        ] do
      mail = message("incoming", guest.email, [], DateTime.new!(date, ~T[12:00:00]))
      assert Map.has_key?(Suggestions.list([mail.id]), mail.id) == expected
    end

    Application.put_env(:cozy_checkout, :correspondence_matching, days_before: 0, days_after: 0)
    mail = message("incoming", guest.email, [], ~U[2026-12-19 23:30:00Z])
    assert [%{id: id}] = Suggestions.list([mail.id])[mail.id]
    assert id == booking.id
  end

  test "multiple stays and completed stays remain proposals, forbidden records are excluded" do
    guest = guest("school@example.com")
    first = booking(guest)
    completed = booking(guest, "completed", ~D[2026-12-22])
    booking(guest, "cancelled", ~D[2026-12-24])
    deleted = booking(guest, "upcoming", ~D[2026-12-26])
    Repo.update!(Ecto.Changeset.change(deleted, deleted_at: ~U[2026-12-01 00:00:00Z]))
    mail = message("incoming", guest.email, [])
    candidates = Suggestions.list([mail.id])[mail.id]
    assert Enum.map(candidates, & &1.id) == [first.id, completed.id]
    assert Enum.all?(candidates, &(&1.total == 2))
    assert {:ok, assignment} = Suggestions.confirm(mail.id, completed.id)
    assert assignment.source == "manual"
    assert assignment.reason =~ "dokončený pobyt"
    assert assignment.booking_id == completed.id
    assert Suggestions.list([mail.id]) == %{}
    other = message("incoming", guest.email, [])
    Repo.update!(Ecto.Changeset.change(guest, deleted_at: ~U[2026-12-01 00:00:00Z]))
    assert Suggestions.list([other.id]) == %{}
    assert {:error, :stale_suggestion} = Suggestions.confirm(other.id, first.id)
  end

  test "confirmation revalidates status, contact, settings and protects manual decisions" do
    guest = guest("school@example.com")
    first = booking(guest)
    mail = message("incoming", guest.email, [])
    assert Suggestions.list([mail.id])[mail.id] != nil
    Repo.update!(Ecto.Changeset.change(first, status: "cancelled"))
    assert {:error, :stale_suggestion} = Suggestions.confirm(mail.id, first.id)
    Repo.update!(Ecto.Changeset.change(first, status: "active"))
    Repo.update!(Ecto.Changeset.change(guest, email: "changed@example.com"))
    assert {:error, :stale_suggestion} = Suggestions.confirm(mail.id, first.id)
    Repo.update!(Ecto.Changeset.change(guest, email: "school@example.com"))
    Application.put_env(:cozy_checkout, :correspondence_matching, days_before: nil)
    assert Suggestions.list([mail.id]) == %{}
    assert {:error, :stale_suggestion} = Suggestions.confirm(mail.id, first.id)

    Application.put_env(:cozy_checkout, :correspondence_matching,
      days_before: 180,
      days_after: 30
    )

    assert {:ok, decision} = Suggestions.dismiss(mail.id)
    assert decision.booking_id == nil
    assert Suggestions.list([mail.id]) == %{}
    assert {:error, :manual_decision_exists} = Suggestions.confirm(mail.id, first.id)
    assert {:ok, _} = Correspondence.assign_message(mail.id, first.id)
    assert {:error, :manual_decision_exists} = Suggestions.dismiss(mail.id)
    assert Repo.get_by!(Assignment, message_id: mail.id).booking_id == first.id
  end

  test "bulk query is constant, capped per message and reports the full ambiguity" do
    guest = guest("contact@bulk-school-private.cz")
    for n <- 0..31, do: booking(guest, "upcoming", Date.add(~D[2026-12-01], n))
    mails = for _ <- 1..20, do: message("incoming", "teacher@bulk-school-private.cz", [])
    {one, 1} = query_count(fn -> Suggestions.list([hd(mails).id]) end)
    assert length(one[hd(mails).id]) == 30
    assert hd(one[hd(mails).id]).total == 32
    {many, 1} = query_count(fn -> Suggestions.list(Enum.map(mails, & &1.id)) end)
    assert map_size(many) == 20
    assert Enum.all?(many, fn {_, candidates} -> length(candidates) == 30 end)
    assert Repo.aggregate(Assignment, :count) == 0
  end

  test "missing end date uses arrival as the end of the window and own mail is excluded" do
    own = Application.get_env(:cozy_checkout, :email_from_address)
    guest = guest(own)
    booking(guest)
    mail = message("incoming", own, [])
    assert Suggestions.list([mail.id]) == %{}
    school = guest("school@example.com")
    booking = booking(school)
    Repo.update!(Ecto.Changeset.change(booking, check_out_date: nil))

    mail =
      message(
        "incoming",
        school.email,
        [],
        DateTime.new!(Date.add(booking.check_in_date, 31), ~T[12:00:00])
      )

    assert Suggestions.list([mail.id]) == %{}
  end

  test "irrelevant messages remain stored, hidden and protected from stale proposals" do
    guest = guest("school@example.com")
    booking = booking(guest)
    mail = message("incoming", guest.email, [])
    assert Suggestions.list([mail.id])[mail.id] != nil
    assert {:ok, decision} = Correspondence.mark_irrelevant(mail.id)
    assert decision.irrelevant
    assert Correspondence.list_messages(nil).entries == []
    assert Suggestions.list([mail.id]) == %{}
    assert {:error, :manual_decision_exists} = Suggestions.confirm(mail.id, booking.id)
    assert Repo.get!(CozyCheckout.Correspondence.Message, mail.id).text_body == "Text"
    assert {:ok, _} = Correspondence.mark_irrelevant(mail.id)
    assert {:ok, restored} = Correspondence.assign_message(mail.id, booking.id)
    refute restored.irrelevant
    assert {:error, :already_assigned} = Correspondence.mark_irrelevant(mail.id)
    assert Repo.get_by!(Assignment, message_id: mail.id).booking_id == booking.id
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
      result = fun.()
      {result, Process.get(key, 0)}
    after
      :telemetry.detach(key)
      Process.delete(key)
    end
  end

  defp guest(email),
    do: %Guest{} |> Guest.changeset(%{name: "Škola", email: email}) |> Repo.insert!()

  defp booking(guest, status \\ "upcoming", date \\ ~D[2026-12-20]),
    do:
      %Booking{}
      |> Booking.changeset(%{
        guest_id: guest.id,
        check_in_date: date,
        check_out_date: Date.add(date, 1),
        status: status
      })
      |> Repo.insert!()

  defp message(direction, sender, recipients, date \\ ~U[2026-12-01 12:00:00Z]) do
    {:ok, mail} =
      Correspondence.create_message(%{
        direction: direction,
        sender: %{"address" => sender},
        recipients: Enum.map(recipients, &%{"address" => &1}),
        subject: "Školní pobyt",
        text_body: "Text",
        sent_at: date
      })

    mail
  end
end
