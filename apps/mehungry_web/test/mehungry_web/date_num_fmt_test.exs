defmodule MehungryWeb.DateNumFmtTest do
  @moduledoc """
  Worklist P2-01: dates, numbers and money read the Greek way in Greek — day
  before month, genitive month names after a day, decimal comma, euro sign
  after the amount — and stay as before in English.
  """
  use ExUnit.Case, async: true

  alias MehungryWeb.{DateFmt, NumFmt}

  describe "DateFmt.strftime/3" do
    test "Greek puts the day first and uses Greek names" do
      d = ~D[2026-05-05]

      assert DateFmt.strftime(d, "%b %d, %Y", "el") == "5 Μαΐ 2026"
      assert DateFmt.strftime(d, "%a, %b %d", "el") == "Τρί 5 Μαΐ"
      assert DateFmt.strftime(~N[2026-12-05 09:30:00], "%b %d, %H:%M", "el") == "5 Δεκ, 09:30"
    end

    test "a full month is genitive after a day and nominative on its own" do
      assert DateFmt.strftime(~D[2026-12-05], "%A %-d %B %Y", "el") == "Σάββατο 5 Δεκεμβρίου 2026"
      assert DateFmt.strftime(~D[2026-12-05], "%B %Y", "el") == "Δεκέμβριος 2026"
    end

    test "one form per kind of date, day first in both languages (5-H); nil stays nil" do
      d = ~D[2026-05-05]

      for format <- ["%b %d, %Y", "%b %-d, %Y", "%d/%m/%Y"] do
        assert DateFmt.strftime(d, format, "en") == "5 May 2026"
        assert DateFmt.strftime(d, format, "el") == "5 Μαΐ 2026"
      end

      assert DateFmt.strftime(d, "%d/%m", "en") == "5 May"
      assert DateFmt.strftime(d, "%a, %b %d", "en") == "Tue 5 May"
      assert DateFmt.strftime(d, "%A, %B %-d, %Y", "en") == "Tuesday 5 May 2026"
      assert DateFmt.strftime(nil, "%b %d", "el") == nil
      assert DateFmt.strftime(~N[2026-05-05 09:30:00], "%H:%M", "el") == "09:30"
    end

    test "follows the Gettext locale when none is given" do
      Gettext.with_locale(MehungryWeb.Gettext, "el", fn ->
        assert DateFmt.short(~D[2026-01-10]) == "10 Ιαν 2026"
      end)
    end
  end

  describe "NumFmt" do
    test "Greek writes a decimal comma" do
      assert NumFmt.num(77.3, "el") == "77,3"
      assert NumFmt.num(Decimal.new("1.66"), "el") == "1,66"
      assert NumFmt.num(80.0, "el") == "80"
      assert NumFmt.num(77.3, "en") == "77.3"
      assert NumFmt.num(nil, "el") == nil
    end

    test "euros: sign after the amount in Greek, thousands grouped" do
      assert NumFmt.euros(6000, "el") == "60,00 €"
      assert NumFmt.euros(125_050, "el") == "1.250,50 €"
      assert NumFmt.euros(125_050, "en") == "€1,250.50"
      assert NumFmt.euros(nil, "en") == "€0.00"
    end
  end
end
