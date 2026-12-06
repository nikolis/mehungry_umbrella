defmodule Mehungry.Professionals.InstantBookingTest do
  @moduledoc """
  Worklist Phase 4 (7): a returning client's free booking is confirmed at once
  when the nutritionist allows it; everyone else still sends a request.
  """
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures

  alias Mehungry.Professionals
  alias Mehungry.Professionals.{Appointment, Holidays, TutorClientAssignment}
  alias Mehungry.Repo

  setup do
    pro = user_fixture()

    {:ok, profile} =
      Professionals.create_professional_profile(%{
        user_id: pro.id,
        specialization: "Dietitian",
        timezone: "Etc/UTC",
        instant_booking_returning: true
      })

    date =
      Stream.iterate(Date.add(Date.utc_today(), 3), &Date.add(&1, 1))
      |> Enum.find(&(not Holidays.closed?(&1, "Etc/UTC")))

    {:ok, _} =
      Professionals.replace_availabilities(pro.id, [
        %{
          day_of_week: Date.day_of_week(date, :sunday) - 1,
          start_time: ~T[09:00:00],
          end_time: ~T[12:00:00]
        }
      ])

    %{pro: pro, profile: profile, at: NaiveDateTime.new!(date, ~T[09:00:00])}
  end

  test "an existing client's booking is confirmed straight away", %{pro: pro, at: at} do
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

    assert {:ok, %Appointment{status: "accepted"}} =
             Professionals.request_appointment(pro.id, client.id, at)
  end

  test "someone met before (a past accepted appointment) is returning", %{pro: pro, at: at} do
    client = user_fixture()

    Repo.insert!(%Appointment{
      professional_id: pro.id,
      client_id: client.id,
      title: "First visit",
      scheduled_at: ~N[2025-01-10 10:00:00],
      status: "accepted"
    })

    assert Professionals.returning_client?(pro.id, client.id)

    assert {:ok, %Appointment{status: "accepted"}} =
             Professionals.request_appointment(pro.id, client.id, at)
  end

  test "a new person still sends a request", %{pro: pro, at: at} do
    stranger = user_fixture()
    refute Professionals.returning_client?(pro.id, stranger.id)

    assert {:ok, %Appointment{status: "requested"}} =
             Professionals.request_appointment(pro.id, stranger.id, at)
  end

  test "with the setting off, a returning client sends a request too", %{
    pro: pro,
    profile: profile,
    at: at
  } do
    {:ok, _} =
      Professionals.update_professional_profile(profile, %{instant_booking_returning: false})

    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

    assert {:ok, %Appointment{status: "requested"}} =
             Professionals.request_appointment(pro.id, client.id, at)
  end
end
