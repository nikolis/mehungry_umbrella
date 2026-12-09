defmodule MehungryWeb.BookingSummary do
  @moduledoc """
  The words for `Professionals.booking_summary/2` (worklist 5-I), shared by the
  public profile and the directory cards so both say the same: "From €50 · pay
  at the practice", "Free intro call", "Next free: Thu 11 Dec, 10:00".
  """
  use Gettext, backend: MehungryWeb.Gettext

  @doc "The starting price, or nil when nothing is priced."
  def price(%{from_cents: cents}, paid_online?) when is_integer(cents) and cents > 0 do
    from = gettext("From %{amount}", amount: MehungryWeb.NumFmt.euros(cents))
    if paid_online?, do: from, else: gettext("%{price} · pay at the practice", price: from)
  end

  def price(_summary, _paid_online?), do: nil

  @doc "\"Free intro call\" when one is offered."
  def intro(%{free_intro?: true}), do: gettext("Free intro call")
  def intro(_summary), do: nil

  @doc "The next free time in the nutritionist's timezone, or that there is none soon."
  def next_slot(%{next_slot: %NaiveDateTime{} = at, tz: tz}),
    do:
      gettext("Next free: %{when}",
        when: MehungryWeb.LocalTime.strftime(at, tz, "%a %-d %b, %H:%M")
      )

  def next_slot(_summary), do: gettext("No free times in the next 3 weeks")
end
