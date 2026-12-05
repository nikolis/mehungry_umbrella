defmodule Mehungry.Food.OrthodoxFasting do
  @moduledoc """
  Which days are fasting days in the Greek Orthodox calendar, for a person who
  keeps the fast. Used by the AI meal planners: on a fasting day a plan has no
  meat, dairy, eggs or fish.

  A person picks one practice (`user_profiles.fasting`):

    * `"none"` — no fasting days;
    * `"wed_fri"` — Wednesdays and Fridays, except the fast-free weeks;
    * `"periods"` — the fasting periods and single fast days below;
    * `"all"` — both.

  Fasting periods: Great Lent (Clean Monday to Holy Saturday), the Apostles' fast
  (Monday after All Saints' Sunday to 28 June), the Dormition fast (1–14 August)
  and the Nativity fast (15 November–24 December), plus the single fast days of
  29 August, 14 September and 5 January.

  Fast-free weeks (no Wednesday/Friday fast): 25 December–4 January, the week
  after the Publican and Pharisee Sunday, Bright Week (after Easter) and the week
  after Pentecost.

  Strict rules (oil, wine, fish on some feast days, shellfish allowed) vary by
  person and by day; this module only says which days are fasting days. Feast
  days that break a period (Annunciation, Palm Sunday fish) are not modelled.
  """

  alias Mehungry.Professionals.Holidays

  @practices ~w(none wed_fri periods all)

  def practices, do: @practices

  @doc "True when `date` is a fasting day for someone keeping `practice`."
  def fasting_day?(_date, practice) when practice in [nil, "none"], do: false

  def fasting_day?(%Date{} = date, "wed_fri"), do: wed_fri?(date)
  def fasting_day?(%Date{} = date, "periods"), do: period?(date)
  def fasting_day?(%Date{} = date, "all"), do: wed_fri?(date) or period?(date)
  def fasting_day?(_date, _practice), do: false

  @doc "The fasting days between `first` and `last` (inclusive) for `practice`."
  def fasting_days(%Date{} = first, %Date{} = last, practice) do
    if Date.compare(first, last) == :gt do
      []
    else
      first |> Date.range(last) |> Enum.filter(&fasting_day?(&1, practice))
    end
  end

  # Wednesday (3) or Friday (5), outside the fast-free weeks.
  defp wed_fri?(date), do: Date.day_of_week(date) in [3, 5] and not fast_free?(date)

  defp fast_free?(%Date{month: 12, day: day}) when day >= 25, do: true
  defp fast_free?(%Date{month: 1, day: day}) when day <= 4, do: true

  defp fast_free?(date) do
    easter = Holidays.orthodox_easter(date.year)
    offset = Date.diff(date, easter)

    # Publican & Pharisee week (Easter −69…−63), Bright Week (0…6), the week
    # after Pentecost (Pentecost is Easter +49; its week is +50…+56).
    offset in -69..-63 or offset in 0..6 or offset in 50..56
  end

  defp period?(date) do
    easter = Holidays.orthodox_easter(date.year)
    offset = Date.diff(date, easter)

    great_lent?(offset) or apostles?(date, easter) or dormition?(date) or nativity?(date) or
      single_fast_day?(date)
  end

  # Clean Monday (Easter −48) to Holy Saturday (Easter −1).
  defp great_lent?(offset), do: offset in -48..-1

  # Monday after All Saints' Sunday (Easter +57) to 28 June; empty in years
  # when Easter is late.
  defp apostles?(date, easter) do
    start = Date.add(easter, 57)
    stop = Date.new!(date.year, 6, 28)

    Date.compare(start, stop) != :gt and Date.compare(date, start) != :lt and
      Date.compare(date, stop) != :gt
  end

  defp dormition?(%Date{month: 8, day: day}), do: day in 1..14
  defp dormition?(_date), do: false

  defp nativity?(%Date{month: 11, day: day}), do: day >= 15
  defp nativity?(%Date{month: 12, day: day}), do: day <= 24
  defp nativity?(_date), do: false

  defp single_fast_day?(%Date{month: 8, day: 29}), do: true
  defp single_fast_day?(%Date{month: 9, day: 14}), do: true
  defp single_fast_day?(%Date{month: 1, day: 5}), do: true
  defp single_fast_day?(_date), do: false
end
