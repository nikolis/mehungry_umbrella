defmodule Mehungry.Professionals.AppointmentModalityTest do
  @moduledoc "P2-09 — in person / online on an appointment, from booking to the invite."
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures

  alias Mehungry.Professionals
  alias Mehungry.Professionals.{Appointment, Holidays, ICS, ProfessionalProfile}

  describe "booking_modality/2" do
    test "honours the request only when the practice offers it" do
      both = %ProfessionalProfile{consults_in_person: true, consults_online: true}
      office = %ProfessionalProfile{consults_in_person: true, consults_online: false}
      online_only = %ProfessionalProfile{consults_in_person: false, consults_online: true}

      assert Professionals.booking_modality(both, "online") == "online"
      assert Professionals.booking_modality(both, nil) == "in_person"
      assert Professionals.booking_modality(office, "online") == "in_person"
      assert Professionals.booking_modality(online_only, nil) == "online"
      assert Professionals.booking_modality(nil, "online") == "in_person"
    end
  end

  test "modality/1 reads older rows with a meeting link as online" do
    assert Appointment.modality(%Appointment{modality: "in_person"}) == "in_person"

    assert Appointment.modality(%Appointment{meeting_url: "https://meet.google.com/x"}) ==
             "online"

    assert Appointment.modality(%Appointment{}) == nil
  end

  test "a booking records the chosen modality" do
    pro = user_fixture()
    client = user_fixture()

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: pro.id,
        specialization: "Dietitian",
        timezone: "Etc/UTC",
        consults_online: true
      })

    date =
      Stream.iterate(Date.add(Date.utc_today(), 3), &Date.add(&1, 1))
      |> Enum.find(&(not Holidays.closed?(&1, "Etc/UTC")))

    {:ok, _} =
      Professionals.replace_availabilities(pro.id, [
        %{
          day_of_week: Date.day_of_week(date, :sunday) - 1,
          start_time: ~T[09:00:00],
          end_time: ~T[11:00:00]
        }
      ])

    at = NaiveDateTime.new!(date, ~T[09:00:00])

    assert {:ok, appt} =
             Professionals.request_appointment(pro.id, client.id, at, modality: "online")

    assert appt.modality == "online"
  end

  test "the invite of an in-person appointment carries the office address" do
    appt = %Appointment{
      id: 1,
      scheduled_at: ~N[2099-01-01 10:00:00],
      ends_at: ~N[2099-01-01 11:00:00],
      title: "Visit",
      modality: "in_person"
    }

    ics = ICS.build(appt, location: "12 Main St, Athens")
    assert ics =~ "LOCATION:12 Main St\\, Athens"

    online = %{appt | modality: "online", meeting_url: "https://meet.example/x"}
    assert ICS.build(online, location: "12 Main St, Athens") =~ "LOCATION:https://meet.example/x"
  end
end
