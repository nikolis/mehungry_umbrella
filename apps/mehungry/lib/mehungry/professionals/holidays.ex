defmodule Mehungry.Professionals.Holidays do
  @moduledoc """
  Days a nutritionist's weekly availability does **not** turn into bookable
  slots (worklist P1-12), so the public booking page doesn't offer Christmas
  Day to a client.

    * Everywhere: 25 December and 1 January.
    * Practices on Greek time (`Europe/Athens`): the Greek public holidays —
      fixed (Epiphany, 25 March, 1 May, 15 August, 28 October, 25–26 December)
      and those that move with Orthodox Easter (Clean Monday, Good Friday,
      Easter Monday, Whit Monday).

  Pure, no database. A nutritionist's own days off are a separate, later
  feature (blocked dates).
  """

  @doc "Whether `date` is a holiday for a practice in timezone `tz`."
  def closed?(%Date{} = date, tz) do
    MapSet.member?(for_year(date.year, tz), date)
  end

  @doc "The holiday dates of `year` for a practice in timezone `tz`, as a MapSet."
  def for_year(year, tz) do
    common = [Date.new!(year, 1, 1), Date.new!(year, 12, 25)]

    if greek?(tz),
      do: MapSet.new(common ++ greek(year)),
      else: MapSet.new(common)
  end

  defp greek?(tz), do: Mehungry.Time.tz(tz) == "Europe/Athens"

  defp greek(year) do
    easter = orthodox_easter(year)

    [
      Date.new!(year, 1, 6),
      Date.new!(year, 3, 25),
      Date.new!(year, 5, 1),
      Date.new!(year, 8, 15),
      Date.new!(year, 10, 28),
      Date.new!(year, 12, 26),
      # Clean Monday, Good Friday, Easter Monday, Whit Monday (Agiou Pnevmatos)
      Date.add(easter, -48),
      Date.add(easter, -2),
      Date.add(easter, 1),
      Date.add(easter, 50)
    ]
  end

  @doc """
  Orthodox Easter Sunday (Gregorian date) for `year` — Meeus' Julian-calendar
  algorithm, shifted by the Julian→Gregorian gap (13 days for 1900–2099).
  """
  def orthodox_easter(year) when year >= 1900 and year <= 2099 do
    a = rem(year, 4)
    b = rem(year, 7)
    c = rem(year, 19)
    d = rem(19 * c + 15, 30)
    e = rem(2 * a + 4 * b - d + 34, 7)
    month = div(d + e + 114, 31)
    day = rem(d + e + 114, 31) + 1

    year |> Date.new!(month, day) |> Date.add(13)
  end
end
