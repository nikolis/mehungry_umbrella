defmodule MehungryWeb.LocalTime do
  @moduledoc """
  Display helpers for stored UTC timestamps, shown on a local wall clock.

  Appointments, messages and other workspace timestamps are stored as UTC
  (`NaiveDateTime` or `DateTime`). The nutritionist workspace shows them in the
  nutritionist's `profile.timezone`, which `MehungryWeb.NutritionistAuthLive`
  assigns once as `@tz`. The conversion rules (DST, unknown-zone fallback) live
  in `Mehungry.Time`; this module only adapts them for templates.
  """

  @doc """
  A stored UTC instant as a zoned `DateTime` in `tz`. Accepts a UTC
  `NaiveDateTime` or a `DateTime`; `nil` stays `nil`.
  """
  def local_dt(nil, _tz), do: nil
  def local_dt(%NaiveDateTime{} = utc, tz), do: Mehungry.Time.to_local_dt(utc, tz)

  def local_dt(%DateTime{} = at, tz),
    do: at |> DateTime.shift_zone!("Etc/UTC") |> DateTime.to_naive() |> local_dt(tz)

  @doc "`Calendar.strftime/2` of `at` on the `tz` wall clock (`nil` → `nil`)."
  def strftime(nil, _tz, _format), do: nil
  def strftime(at, tz, format), do: at |> local_dt(tz) |> MehungryWeb.DateFmt.strftime(format)

  @doc "Like `strftime/3`, followed by the zone abbreviation (\"09:00 EET\")."
  def strftime_zoned(nil, _tz, _format), do: nil

  def strftime_zoned(at, tz, format) do
    dt = local_dt(at, tz)
    MehungryWeb.DateFmt.strftime(dt, format) <> " " <> dt.zone_abbr
  end

  @doc "The local calendar date of `at` in `tz`."
  def local_date(at, tz), do: at |> local_dt(tz) |> DateTime.to_date()

  @doc "Today's date in `tz`."
  defdelegate today(tz), to: Mehungry.Time, as: :local_today
end
