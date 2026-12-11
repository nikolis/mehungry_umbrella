defmodule MehungryWeb.AppointmentBookingTimesTest do
  # Not async: switches the process Gettext locale.
  use ExUnit.Case, async: false

  alias MehungryWeb.AppointmentBookingComponent, as: Booking

  # 10:00 UTC on 15 Dec 2026: 10:00 in Dublin (GMT), 12:00 in Athens (EET).
  @slot ~N[2026-12-15 10:00:00]

  test "the visitor's time comes first, the practice's beside it, when they differ" do
    assert Booking.when_label(@slot, "Europe/Dublin", "Europe/Athens") ==
             "Tue 15 Dec · 12:00 (your time) · 10:00 at the practice (GMT)"
  end

  test "one time when both clocks agree" do
    assert Booking.when_label(@slot, "Europe/Athens", "Europe/Athens") ==
             "Tue 15 Dec · 12:00 EET"

    # Different zone names, same offset on that day.
    assert Booking.when_label(@slot, "Europe/Athens", "Europe/Helsinki") ==
             "Tue 15 Dec · 12:00 EET"
  end

  test "in Greek: day first, Greek names, no English 'at'" do
    label =
      Gettext.with_locale(MehungryWeb.Gettext, "el", fn ->
        Booking.when_label(@slot, "Europe/Dublin", "Europe/Athens")
      end)

    assert label == "Τρί 15 Δεκ · 12:00 (ώρα σας) · 10:00 στο γραφείο (GMT)"
    refute label =~ " at "
  end
end
