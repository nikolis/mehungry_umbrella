defmodule Mehungry.Professionals.HolidaysTest do
  @moduledoc "Worklist P1-12: no bookable slots on public holidays."
  use Mehungry.DataCase, async: true

  import Mehungry.AccountsFixtures

  alias Mehungry.Professionals
  alias Mehungry.Professionals.Holidays

  test "Orthodox Easter" do
    assert Holidays.orthodox_easter(2025) == ~D[2025-04-20]
    assert Holidays.orthodox_easter(2026) == ~D[2026-04-12]
    assert Holidays.orthodox_easter(2027) == ~D[2027-05-02]
  end

  test "Christmas and New Year everywhere; Greek holidays on Athens time" do
    assert Holidays.closed?(~D[2026-12-25], "Europe/Dublin")
    assert Holidays.closed?(~D[2027-01-01], nil)
    refute Holidays.closed?(~D[2026-10-28], "Europe/Dublin")

    assert Holidays.closed?(~D[2026-10-28], "Europe/Athens")
    assert Holidays.closed?(~D[2026-03-25], "Europe/Athens")
    # 2026: Clean Monday 23 Feb, Good Friday 10 Apr, Easter Monday 13 Apr, Whit Monday 1 Jun.
    for d <- [~D[2026-02-23], ~D[2026-04-10], ~D[2026-04-13], ~D[2026-06-01]] do
      assert Holidays.closed?(d, "Europe/Athens")
    end

    refute Holidays.closed?(~D[2026-04-14], "Europe/Athens")
  end

  test "availability on a holiday gives no slots" do
    pro = user_fixture()

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: pro.id,
        specialization: "Dietitian",
        timezone: "Europe/Athens"
      })

    # Every day 09:00–11:00 (day_of_week 0 = Sunday … 6 = Saturday).
    {:ok, _} =
      Professionals.replace_availabilities(
        pro.id,
        for(
          dow <- 0..6,
          do: %{day_of_week: dow, start_time: ~T[09:00:00], end_time: ~T[11:00:00]}
        )
      )

    slots = Professionals.available_slots(pro.id, ~D[2099-12-24], ~D[2099-12-26])

    days =
      slots
      |> Enum.map(&(&1 |> Mehungry.Time.to_local("Europe/Athens") |> NaiveDateTime.to_date()))
      |> Enum.uniq()

    assert days == [~D[2099-12-24]]
  end
end
