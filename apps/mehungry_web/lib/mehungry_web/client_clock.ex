defmodule MehungryWeb.ClientClock do
  @moduledoc """
  A session's time on the client's clock, when it isn't the practice's (10-D):
  "13:00 for the client (EET)". nil when the zones agree at that moment or the
  client's zone isn't known.
  """
  use Gettext, backend: MehungryWeb.Gettext

  def note(%NaiveDateTime{} = at, practice_tz, client_tz)
      when is_binary(client_tz) and client_tz != "" do
    practice = Mehungry.Time.to_local_dt(at, Mehungry.Time.tz(practice_tz))
    client = Mehungry.Time.to_local_dt(at, client_tz)

    if practice.utc_offset + practice.std_offset == client.utc_offset + client.std_offset do
      nil
    else
      gettext("%{time} for the client (%{zone})",
        time: MehungryWeb.DateFmt.strftime(client, "%H:%M"),
        zone: client.zone_abbr
      )
    end
  end

  def note(_at, _practice_tz, _client_tz), do: nil
end
