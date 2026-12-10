defmodule CozyCheckout.GuestRecipientSearchTest do
  use CozyCheckout.DataCase, async: true

  alias CozyCheckout.{Guests, Repo}
  alias CozyCheckout.Guests.Guest

  test "finds guests by name or email without requiring a booking" do
    guest = Repo.insert!(%Guest{name: "Jana Nováková", email: "jana@example.cz"})
    expected = [%{name: guest.name, email: guest.email}]

    assert Guests.search_email_recipients("  NOVÁK  ") == expected
    assert Guests.search_email_recipients("JANA@EXAMPLE") == expected
    assert Guests.search_email_recipients("xy") == []
    assert Guests.search_email_recipients(nil) == []
    assert Guests.search_email_recipients(String.duplicate("x", 201)) == []
  end

  test "filters deleted and empty-email guests before applying a stable ten-result limit" do
    for index <- 1..12 do
      Repo.insert!(%Guest{name: "Match #{index}", email: "match#{index}@example.cz"})
    end

    Repo.insert!(%Guest{name: "Match A missing"})
    Repo.insert!(%Guest{name: "Match B blank", email: " "})

    Repo.insert!(%Guest{
      name: "Match C deleted",
      email: "deleted@example.cz",
      deleted_at: ~U[2026-01-01 00:00:00Z]
    })

    results = Guests.search_email_recipients("match")
    assert length(results) == 10
    assert Enum.all?(results, &String.starts_with?(&1.email, "match"))
    assert results == Enum.sort_by(results, & &1.name)
    assert results == Guests.search_email_recipients("match")
    assert Guests.search_email_recipients("missing") == []
    assert Guests.search_email_recipients("blank") == []
    assert Guests.search_email_recipients("deleted") == []
  end

  test "treats SQL wildcard characters as literal search text" do
    Repo.insert!(%Guest{name: "Percent %_ guest", email: "literal@example.cz"})
    Repo.insert!(%Guest{name: "Percent other guest", email: "other@example.cz"})

    assert [%{email: "literal@example.cz"}] = Guests.search_email_recipients("t %_")
    assert Guests.search_email_recipients("%_x") == []
  end
end
