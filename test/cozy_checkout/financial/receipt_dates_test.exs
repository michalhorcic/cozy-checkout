defmodule CozyCheckout.ReceiptDatesTest do
  use ExUnit.Case, async: true
  alias CozyCheckout.{LocalClock, Sales}

  test "Czech payment dates cross UTC midnight in winter and summer" do
    assert LocalClock.today(~U[2026-01-11 23:30:00Z]) == ~D[2026-01-12]
    assert LocalClock.today(~U[2026-07-11 22:30:00Z]) == ~D[2026-07-12]
    assert LocalClock.datetime(~U[2026-03-29 01:00:00Z]) == ~N[2026-03-29 03:00:00]
    assert LocalClock.datetime(~U[2026-10-25 01:00:00Z]) == ~N[2026-10-25 02:00:00]
  end

  test "split payments use latest active date and deterministic recording time" do
    order = %{inserted_at: ~U[2026-01-01 10:00:00Z]}

    first = %{
      id: "1",
      payment_date: ~D[2026-01-02],
      inserted_at: ~U[2026-01-02 10:00:00Z],
      deleted_at: nil
    }

    last = %{first | id: "2", payment_date: ~D[2026-01-03], inserted_at: ~U[2026-01-03 12:00:00Z]}

    deleted = %{
      last
      | id: "3",
        payment_date: ~D[2026-01-04],
        deleted_at: ~U[2026-01-04 10:00:00Z]
    }

    dates = Sales.receipt_dates(order, [deleted, first, last])
    assert dates.date == ~D[2026-01-03]
    assert dates.time == ~N[2026-01-03 13:00:00]
    assert Sales.receipt_dates(order, [last, first, deleted]) == dates
    assert Sales.receipt_dates(order, []).date == ~D[2026-01-01]
  end
end
