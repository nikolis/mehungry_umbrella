defmodule Mehungry.Food.OrthodoxFastingTest do
  use ExUnit.Case, async: true

  alias Mehungry.Food.OrthodoxFasting

  # Orthodox Easter: 12 April 2026, 2 May 2027.

  describe "wed_fri" do
    test "an ordinary Wednesday and Friday fast, other days do not" do
      assert OrthodoxFasting.fasting_day?(~D[2026-10-07], "wed_fri")
      assert OrthodoxFasting.fasting_day?(~D[2026-10-09], "wed_fri")
      refute OrthodoxFasting.fasting_day?(~D[2026-10-08], "wed_fri")
      refute OrthodoxFasting.fasting_day?(~D[2026-10-11], "wed_fri")
    end

    test "fast-free weeks: Bright Week, after Pentecost, the twelve days of Christmas" do
      # Bright Week — Wednesday after Easter 2026
      refute OrthodoxFasting.fasting_day?(~D[2026-04-15], "wed_fri")
      # Week after Pentecost (31 May 2026) — Wednesday 3 June
      refute OrthodoxFasting.fasting_day?(~D[2026-06-03], "wed_fri")
      # 30 Dec 2026 is a Wednesday, 1 Jan 2027 a Friday
      refute OrthodoxFasting.fasting_day?(~D[2026-12-30], "wed_fri")
      refute OrthodoxFasting.fasting_day?(~D[2027-01-01], "wed_fri")
    end

    test "Wed/Fri practice does not include a Lent Monday" do
      refute OrthodoxFasting.fasting_day?(~D[2026-02-23], "wed_fri")
    end
  end

  describe "periods" do
    test "Great Lent runs from Clean Monday to Holy Saturday" do
      # Clean Monday 2026 = 23 Feb, Holy Saturday = 11 April
      assert OrthodoxFasting.fasting_day?(~D[2026-02-23], "periods")
      assert OrthodoxFasting.fasting_day?(~D[2026-04-11], "periods")
      refute OrthodoxFasting.fasting_day?(~D[2026-02-22], "periods")
      refute OrthodoxFasting.fasting_day?(~D[2026-04-12], "periods")
      # 2027: Clean Monday 15 March
      assert OrthodoxFasting.fasting_day?(~D[2027-03-15], "periods")
    end

    test "Dormition (1–14 Aug), Nativity (15 Nov–24 Dec) and single fast days" do
      assert OrthodoxFasting.fasting_day?(~D[2026-08-01], "periods")
      assert OrthodoxFasting.fasting_day?(~D[2026-08-14], "periods")
      refute OrthodoxFasting.fasting_day?(~D[2026-08-15], "periods")
      assert OrthodoxFasting.fasting_day?(~D[2026-11-15], "periods")
      assert OrthodoxFasting.fasting_day?(~D[2026-12-24], "periods")
      refute OrthodoxFasting.fasting_day?(~D[2026-12-25], "periods")
      assert OrthodoxFasting.fasting_day?(~D[2026-09-14], "periods")
      assert OrthodoxFasting.fasting_day?(~D[2027-01-05], "periods")
    end

    test "the Apostles' fast runs from the Monday after All Saints to 28 June" do
      # Easter 2026 + 57 = 8 June
      assert OrthodoxFasting.fasting_day?(~D[2026-06-08], "periods")
      assert OrthodoxFasting.fasting_day?(~D[2026-06-28], "periods")
      refute OrthodoxFasting.fasting_day?(~D[2026-06-29], "periods")
    end
  end

  test "all = Wed/Fri plus periods; none and nil never fast" do
    assert OrthodoxFasting.fasting_day?(~D[2026-10-07], "all")
    assert OrthodoxFasting.fasting_day?(~D[2026-08-03], "all")
    refute OrthodoxFasting.fasting_day?(~D[2026-10-07], "none")
    refute OrthodoxFasting.fasting_day?(~D[2026-10-07], nil)
  end

  test "fasting_days lists the fasting dates in a range" do
    assert OrthodoxFasting.fasting_days(~D[2026-10-05], ~D[2026-10-11], "wed_fri") ==
             [~D[2026-10-07], ~D[2026-10-09]]

    assert OrthodoxFasting.fasting_days(~D[2026-10-11], ~D[2026-10-05], "wed_fri") == []
  end
end
