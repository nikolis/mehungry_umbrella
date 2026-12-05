defmodule Mehungry.Professionals.ClinicAvailabilityTest do
  @moduledoc """
  P2-08 — availability that matches a Greek clinic: split shifts (several
  windows a day), the nutritionist's own days off, the booked service's length
  as the slot length, and the free intro being optional.
  """
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures

  alias Mehungry.Professionals
  alias Mehungry.Professionals.Holidays

  setup do
    professional = user_fixture()
    client = user_fixture()

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: professional.id,
        specialization: "Dietitian",
        timezone: "Etc/UTC",
        appointment_slot_minutes: 60
      })

    # A day a few days out that is not a public holiday.
    date =
      Stream.iterate(Date.add(Date.utc_today(), 3), &Date.add(&1, 1))
      |> Enum.find(&(not Holidays.closed?(&1, "Etc/UTC")))

    dow = Date.day_of_week(date, :sunday) - 1

    {:ok, _} =
      Professionals.replace_availabilities(professional.id, [
        %{day_of_week: dow, start_time: ~T[09:00:00], end_time: ~T[11:00:00]},
        %{day_of_week: dow, start_time: ~T[17:00:00], end_time: ~T[19:00:00]}
      ])

    %{professional: professional, client: client, date: date}
  end

  defp times(slots, date) do
    slots
    |> Enum.filter(&(NaiveDateTime.to_date(&1) == date))
    |> Enum.map(&NaiveDateTime.to_time/1)
  end

  test "split shifts: slots in both windows, none in the gap", %{professional: p, date: date} do
    slots = Professionals.available_slots(p.id, date, date)
    assert times(slots, date) == [~T[09:00:00], ~T[10:00:00], ~T[17:00:00], ~T[18:00:00]]
  end

  test "the booked service's length sets the slot length", %{professional: p, date: date} do
    slots = Professionals.available_slots(p.id, date, date, duration_minutes: 30)
    assert length(times(slots, date)) == 8
    assert ~T[10:30:00] in times(slots, date)

    # A 90-minute service only fits once in each two-hour window.
    slots = Professionals.available_slots(p.id, date, date, duration_minutes: 90)
    assert times(slots, date) == [~T[09:00:00], ~T[17:00:00]]
  end

  test "an appointment lasts as long as its service", %{professional: p, client: c, date: date} do
    {:ok, service} =
      Professionals.create_service(%{
        professional_id: p.id,
        kind: "session",
        name: "Follow-up",
        duration_minutes: 30
      })

    at = NaiveDateTime.new!(date, ~T[10:30:00])

    assert {:ok, appt} =
             Professionals.request_appointment(p.id, c.id, at,
               professional_service_id: service.id
             )

    assert NaiveDateTime.diff(appt.ends_at, appt.scheduled_at) == 30 * 60
  end

  test "a start listed for another length is still accepted when the service fits",
       %{professional: p, client: c, date: date} do
    # An older mobile build lists 60-minute times; a 45-minute service booked at
    # 10:00 still fits before 11:00, so it is accepted.
    {:ok, service} =
      Professionals.create_service(%{
        professional_id: p.id,
        kind: "session",
        name: "Check-in",
        duration_minutes: 45
      })

    at = NaiveDateTime.new!(date, ~T[10:00:00])

    assert {:ok, _} =
             Professionals.request_appointment(p.id, c.id, at,
               professional_service_id: service.id
             )

    # A 90-minute service can't start at 17:45: it would run past 19:00.
    {:ok, long} =
      Professionals.create_service(%{
        professional_id: p.id,
        kind: "session",
        name: "Long",
        duration_minutes: 90
      })

    assert {:error, :slot_unavailable} =
             Professionals.request_appointment(
               p.id,
               c.id,
               NaiveDateTime.new!(date, ~T[17:45:00]),
               professional_service_id: long.id
             )
  end

  describe "days off" do
    test "no slots on a day off; removing it opens the day again", %{professional: p, date: date} do
      assert {:ok, blocked} =
               Professionals.create_blocked_date(p.id, %{starts_on: date, reason: "Conference"})

      # "To" left empty means that one day.
      assert blocked.ends_on == date
      assert Professionals.available_slots(p.id, date, date) == []
      assert [%{reason: "Conference"}] = Professionals.list_blocked_dates(p.id)

      assert {:ok, _} = Professionals.delete_blocked_date(p.id, blocked.id)
      assert Professionals.available_slots(p.id, date, date) != []
    end

    test "a range blocks every day in it and can't end before it starts",
         %{professional: p, date: date} do
      assert {:ok, _} =
               Professionals.create_blocked_date(p.id, %{
                 "starts_on" => Date.add(date, -1),
                 "ends_on" => Date.add(date, 1)
               })

      assert Professionals.available_slots(p.id, date, date) == []

      assert {:error, cs} =
               Professionals.create_blocked_date(p.id, %{
                 starts_on: date,
                 ends_on: Date.add(date, -2)
               })

      assert %{ends_on: _} = errors_on(cs)
    end

    test "a nutritionist can't remove someone else's day off", %{professional: p, date: date} do
      {:ok, blocked} = Professionals.create_blocked_date(p.id, %{starts_on: date})
      other = user_fixture()

      assert {:error, :not_found} = Professionals.delete_blocked_date(other.id, blocked.id)
    end
  end

  test "a switched-off intro can't be booked as the intro", %{
    professional: p,
    client: c,
    date: date
  } do
    {:ok, intro} = Professionals.ensure_intro_service(p.id)
    refute intro.active

    at = NaiveDateTime.new!(date, ~T[09:00:00])

    assert {:ok, appt} =
             Professionals.request_appointment(p.id, c.id, at, professional_service_id: intro.id)

    assert appt.professional_service_id == nil
  end
end
