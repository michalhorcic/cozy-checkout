defmodule CozyCheckout.Correspondence.Suggestions do
  @moduledoc "Read-only exact-address suggestions; every assignment requires explicit confirmation."
  import Ecto.Query
  alias CozyCheckout.Repo
  alias CozyCheckout.Bookings.Booking
  alias CozyCheckout.Correspondence.{Assignment, Message}

  def settings do
    opts = Application.get_env(:cozy_checkout, :correspondence_matching, [])
    before_days = Keyword.get(opts, :days_before, 180)
    after_days = Keyword.get(opts, :days_after, 30)

    if is_integer(before_days) and before_days in 0..3650 and
         is_integer(after_days) and after_days in 0..3650,
       do: %{days_before: before_days, days_after: after_days},
       else: nil
  end

  def list([]), do: %{}

  def list(message_ids) do
    case settings() do
      nil ->
        %{}

      settings ->
        query = candidates(Enum.take(Enum.uniq(message_ids), 20), settings)

        ranked =
          from [m, b, g] in query,
            left_join: a in Assignment,
            on: a.message_id == m.id,
            where: is_nil(a.id),
            windows: [
              all_matches: [partition_by: m.id],
              ranked: [partition_by: m.id, order_by: [asc: b.check_in_date, asc: b.id]]
            ],
            select: %{
              message_id: m.id,
              id: b.id,
              name: g.name,
              email: g.email,
              check_in_date: b.check_in_date,
              check_out_date: b.check_out_date,
              status: b.status,
              total: over(count(b.id), :all_matches),
              rank: over(row_number(), :ranked)
            }

        Repo.all(
          from c in subquery(ranked), where: c.rank <= 30, order_by: [c.message_id, c.rank]
        )
        |> Enum.group_by(& &1.message_id)
    end
  end

  def confirm(message_id, booking_id) do
    manual_decision(message_id, fn ->
      with settings when not is_nil(settings) <- settings(),
           candidate when not is_nil(candidate) <-
             Repo.one(
               from [m, b, g] in candidates([message_id], settings),
                 where: b.id == ^booking_id,
                 lock: "FOR SHARE",
                 select: %{id: b.id, status: b.status, email: g.email}
             ) do
        reason =
          "Potvrzený návrh: přesná e-mailová adresa #{candidate.email}; okno #{settings.days_before} dní před příjezdem a #{settings.days_after} dní po odjezdu" <>
            if(candidate.status == "completed", do: "; dokončený pobyt potvrzen ručně", else: "")

        insert_decision(message_id, candidate.id, reason)
      else
        _ -> {:error, :stale_suggestion}
      end
    end)
  end

  def dismiss(message_id) do
    manual_decision(message_id, fn ->
      insert_decision(message_id, nil, "Ruční odmítnutí návrhů přiřazení")
    end)
  end

  defp manual_decision(message_id, action) do
    Repo.transact(fn ->
      Repo.one!(from m in Message, where: m.id == ^message_id, select: m.id, lock: "FOR UPDATE")

      if Repo.get_by(Assignment, message_id: message_id),
        do: {:error, :manual_decision_exists},
        else: action.()
    end)
  end

  defp insert_decision(message_id, booking_id, reason) do
    %Assignment{}
    |> Assignment.changeset(%{
      message_id: message_id,
      booking_id: booking_id,
      source: "manual",
      reason: reason
    })
    |> Repo.insert()
  end

  defp candidates(ids, settings) do
    own_addresses =
      [
        Application.get_env(:cozy_checkout, :mailbox_sync, [])[:username],
        Application.get_env(:cozy_checkout, :email_from_address)
      ]
      |> Enum.filter(&is_binary/1)
      |> Enum.map(&(String.trim(&1) |> String.downcase()))
      |> Enum.filter(&String.contains?(&1, "@"))
      |> Enum.uniq()

    from m in Message,
      join: b in Booking,
      on: true,
      join: g in assoc(b, :guest),
      where:
        m.id in ^ids and is_nil(b.deleted_at) and is_nil(g.deleted_at) and
          b.status in ["upcoming", "active", "completed"] and not is_nil(g.email),
      where: fragment("lower(btrim(?))", g.email) not in ^own_addresses,
      where:
        fragment(
          "timezone('Europe/Prague', ? AT TIME ZONE 'UTC')::date BETWEEN ? - ?::integer AND COALESCE(?, ?) + ?::integer",
          m.sent_at,
          b.check_in_date,
          ^settings.days_before,
          b.check_out_date,
          b.check_in_date,
          ^settings.days_after
        ),
      where:
        (m.direction == "incoming" and
           fragment("lower(btrim(?->>'address')) = lower(btrim(?))", m.sender, g.email)) or
          (m.direction == "outgoing" and
             fragment(
               "EXISTS (SELECT 1 FROM unnest(?) AS recipient WHERE lower(btrim(recipient->>'address')) = lower(btrim(?)))",
               m.recipients,
               g.email
             ))
  end
end
