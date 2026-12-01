defmodule CozyCheckoutWeb.DateHelperTest do
  use ExUnit.Case, async: true
  import CozyCheckoutWeb.DateHelper

  test "dates use two digits and a space before the year, including ISO snapshot values" do
    assert czech_date(~D[2026-01-02]) == "02.01. 2026"
    assert czech_date("2026-12-01") == "01.12. 2026"
    assert czech_date(nil) == "—"
    assert czech_date("") == "—"
  end

  test "timestamps retain their time and support stored report snapshots" do
    assert czech_datetime(~U[2026-12-01 09:08:07Z]) == "01.12. 2026 09:08:07"
    assert czech_datetime("2026-12-01T09:08:07Z") == "01.12. 2026 09:08:07"
    assert czech_datetime(~N[2026-12-01 09:08:07]) == "01.12. 2026 09:08:07"
    assert czech_datetime(nil) == "—"
  end
end
