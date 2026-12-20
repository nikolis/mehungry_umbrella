defmodule MehungryWeb.EarningsRangeTest do
  @moduledoc """
  The period the Earnings page and its CSV share (outside review C-2, C-3):
  presets and custom dates, cut on the practice's own days.
  """
  use ExUnit.Case, async: true

  alias MehungryWeb.EarningsRange

  @athens "Europe/Athens"

  test "a custom period runs from local midnight to the last second, in UTC" do
    # Athens is UTC+2 in November.
    period = EarningsRange.resolve(%{"from" => "2026-11-01", "to" => "2026-11-30"}, @athens)

    assert period.key == "custom"
    assert period.from == ~D[2026-11-01]
    assert period.to == ~D[2026-11-30]
    assert period.range == {~N[2026-10-31 22:00:00], ~N[2026-11-30 21:59:59]}
  end

  test "summer dates use the summer offset" do
    period = EarningsRange.resolve(%{"from" => "2026-07-01", "to" => "2026-07-01"}, @athens)
    assert period.range == {~N[2026-06-30 21:00:00], ~N[2026-07-01 20:59:59]}
  end

  test "month and week start on the practice's first of the month / Monday, up to today" do
    today = Mehungry.Time.local_today(@athens)

    month = EarningsRange.resolve(%{"range" => "month"}, @athens)
    assert month.key == "month"
    assert month.from == Date.beginning_of_month(today)
    assert month.to == today
    {start, finish} = month.range
    assert Mehungry.Time.to_local(start, @athens) == NaiveDateTime.new!(month.from, ~T[00:00:00])
    assert Mehungry.Time.to_local(finish, @athens) == NaiveDateTime.new!(today, ~T[23:59:59])

    week = EarningsRange.resolve(%{"range" => "week"}, @athens)
    assert week.key == "week"
    assert Date.day_of_week(week.from) == 1
    assert week.to == today
  end

  test "no timezone behaves as UTC" do
    period = EarningsRange.resolve(%{"from" => "2026-11-01", "to" => "2026-11-30"}, nil)
    assert period.range == {~N[2026-11-01 00:00:00], ~N[2026-11-30 23:59:59]}
  end

  test "all time has no bounds" do
    assert EarningsRange.resolve(%{"range" => "all"}, @athens) ==
             %{key: "all", range: :all, from: nil, to: nil}
  end

  test "missing or unreadable params fall back to this month" do
    month = EarningsRange.resolve(%{"range" => "month"}, @athens)

    for params <- [
          %{},
          %{"range" => "decade"},
          %{"from" => "2026-13-40", "to" => "2026-11-30"},
          %{"from" => "2026-11-01"},
          %{"from" => "0202-11-01", "to" => "2026-11-30"},
          %{"from" => ["x"], "to" => "2026-11-30"}
        ] do
      assert %{key: "month", from: from, to: to} = EarningsRange.resolve(params, @athens)
      assert {from, to} == {month.from, month.to}
    end
  end

  test "dates the wrong way round are swapped" do
    period = EarningsRange.resolve(%{"from" => "2026-11-30", "to" => "2026-11-01"}, nil)
    assert {period.from, period.to} == {~D[2026-11-01], ~D[2026-11-30]}
  end

  test "daily bars up to 62 days, monthly beyond and for all time" do
    assert EarningsRange.granularity(EarningsRange.custom(~D[2026-11-01], ~D[2026-11-30], nil)) ==
             :day

    assert EarningsRange.granularity(EarningsRange.custom(~D[2026-01-01], ~D[2026-03-04], nil)) ==
             :day

    assert EarningsRange.granularity(EarningsRange.custom(~D[2026-01-01], ~D[2026-03-05], nil)) ==
             :month

    assert EarningsRange.granularity(EarningsRange.resolve(%{"range" => "all"}, nil)) == :month
  end

  test "query/1 gives back params that resolve to the same period" do
    for params <- [
          %{"range" => "all"},
          %{"range" => "week"},
          %{"range" => "month"},
          %{"from" => "2026-11-01", "to" => "2026-11-30"}
        ] do
      period = EarningsRange.resolve(params, @athens)
      assert EarningsRange.query(period) == params
      assert EarningsRange.resolve(EarningsRange.query(period), @athens) == period
    end
  end
end
