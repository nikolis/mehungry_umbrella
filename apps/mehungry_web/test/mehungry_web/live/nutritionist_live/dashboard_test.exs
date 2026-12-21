defmodule MehungryWeb.NutritionistLive.DashboardTest do
  @moduledoc """
  Smoke tests for the nutritionist dashboard (`/nutritionist`): the activation
  checklist renders for a fresh pro, and completed steps tick off.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Subscriptions}

  setup %{conn: conn} do
    nutritionist = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(nutritionist.id)
    %{conn: log_in_user(conn, nutritionist), nutritionist: nutritionist}
  end

  test "a fresh pro sees the activation checklist", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/nutritionist")

    assert html =~ "Set up your practice"
    assert html =~ "Create your professional profile"
    assert html =~ "Add or invite your first client"
    # The last step is the advertised AI client draft, not the blueprint editor.
    assert html =~ "Draft a client&#39;s week with AI"
    refute html =~ "Draft your first meal-plan blueprint"
    # The incomplete, unbuilt payouts step must not appear.
    refute html =~ "Connect payouts"
    # Online payment is off, so there is no earnings tile, and the directory is
    # too thin to promise discovery.
    refute html =~ "Net Earnings"
    refute html =~ "get discovered"
    refute html =~ "clients can find you"
  end

  test "creating a public profile ticks the first two steps", %{
    conn: conn,
    nutritionist: nutritionist
  } do
    {:ok, _profile} =
      Professionals.create_professional_profile(%{
        user_id: nutritionist.id,
        display_name: "Dr. Test",
        specialization: "Clinical",
        city: "Athens",
        bio: "Experienced clinical dietitian helping clients eat well.",
        is_public: true
      })

    {:ok, _view, html} = live(conn, "/nutritionist")
    # A completed step is marked done rather than offering its CTA link.
    assert html =~ "Done"
  end

  test "two-step login is the last setup step and ticks once it is on (D-9)", %{
    conn: conn,
    nutritionist: n
  } do
    {:ok, view, _html} = live(conn, "/nutritionist")
    last = view |> element("#setup-checklist li:last-child") |> render()
    assert last =~ "Turn on two-step login"
    assert last =~ ~s(href="/users/settings#two-factor")

    Mehungry.Repo.insert!(%Mehungry.Accounts.UserTotp{
      user_id: n.id,
      secret: NimbleTOTP.secret(),
      confirmed_at: DateTime.utc_now() |> DateTime.truncate(:second)
    })

    {:ok, view, _html} = live(conn, "/nutritionist")
    last = view |> element("#setup-checklist li:last-child") |> render()
    assert last =~ "Turn on two-step login"
    assert last =~ "Done"
  end

  test "the timezone is a setup step until one is saved", %{conn: conn, nutritionist: n} do
    {:ok, profile} =
      Professionals.create_professional_profile(%{user_id: n.id, specialization: "Clinical"})

    {:ok, _view, html} = live(conn, "/nutritionist")
    assert html =~ "Set timezone"

    {:ok, _} = Professionals.update_professional_profile(profile, %{timezone: "Europe/Athens"})
    {:ok, _view, html} = live(conn, "/nutritionist")
    refute html =~ "Set timezone"
  end

  test "upcoming appointments show the nutritionist's local time", %{
    conn: conn,
    nutritionist: n
  } do
    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: n.id,
        specialization: "Clinical",
        timezone: "Europe/Athens"
      })

    # Tomorrow 09:00 in Athens is stored as 06:00/07:00 UTC.
    tz = "Europe/Athens"
    tomorrow = Date.add(Mehungry.Time.local_today(tz), 1)
    at = Mehungry.Time.to_utc(NaiveDateTime.new!(tomorrow, ~T[09:00:00]), tz)

    Mehungry.Repo.insert!(%Professionals.Appointment{
      professional_id: n.id,
      external_client_name: "Walk-in",
      scheduled_at: at,
      title: "First consult",
      status: "accepted"
    })

    {:ok, view, _html} = live(conn, "/nutritionist")
    sessions = view |> element("#sessions") |> render()
    assert sessions =~ "Tomorrow"
    assert sessions =~ "09:00"
    assert sessions =~ "Walk-in"
    refute sessions =~ Calendar.strftime(at, "%H:%M")
  end

  test "'View client' is offered only for actual clients", %{
    conn: conn,
    nutritionist: nutritionist
  } do
    client = Mehungry.AccountsFixtures.user_fixture()
    booker = Mehungry.AccountsFixtures.user_fixture()

    Mehungry.Repo.insert!(%Professionals.TutorClientAssignment{
      professional_id: nutritionist.id,
      client_id: client.id
    })

    tomorrow = Date.add(Date.utc_today(), 1)

    for {who, title, hour} <- [{client, "Client consult", 10}, {booker, "Booker consult", 12}] do
      {:ok, _} =
        Professionals.create_appointment(%{
          professional_id: nutritionist.id,
          client_id: who.id,
          scheduled_at: NaiveDateTime.new!(tomorrow, Time.new!(hour, 0, 0)),
          ends_at: NaiveDateTime.new!(tomorrow, Time.new!(hour + 1, 0, 0)),
          title: title,
          status: "accepted"
        })
    end

    {:ok, _view, html} = live(conn, "/nutritionist")

    assert html =~ ~s(href="/nutritionist/clients/#{client.id}")
    # Someone who only booked has no file: the link would say "Client not found".
    refute html =~ ~s(href="/nutritionist/clients/#{booker.id}")
  end

  test "'Needs your attention' gathers requests, drafts, unread messages and quiet clients", %{
    conn: conn,
    nutritionist: n
  } do
    named = fn name ->
      u = Mehungry.AccountsFixtures.user_fixture()
      Mehungry.Repo.update!(Ecto.Changeset.change(u, name: name))
    end

    booker = named.("Bea Booker")
    chatty = named.("Chris Chatty")
    drafted = named.("Dora Draft")
    quiet = named.("Quentin Quiet")

    {:ok, _} =
      Professionals.create_appointment(%{
        professional_id: n.id,
        client_id: booker.id,
        scheduled_at: ~N[2099-05-01 10:00:00],
        ends_at: ~N[2099-05-01 11:00:00],
        title: "Intro",
        status: "requested"
      })

    for c <- [chatty, drafted] do
      Mehungry.Repo.insert!(%Professionals.TutorClientAssignment{
        professional_id: n.id,
        client_id: c.id
      })
    end

    # Connected long ago and never seen since.
    Mehungry.Repo.insert!(%Professionals.TutorClientAssignment{
      professional_id: n.id,
      client_id: quiet.id,
      inserted_at: ~N[2025-01-01 00:00:00],
      updated_at: ~N[2025-01-01 00:00:00]
    })

    {:ok, _} = Professionals.send_message(n.id, chatty.id, chatty.id, "Quick question")

    Mehungry.Repo.insert!(%Professionals.PlanDraft{
      professional_id: n.id,
      client_id: drafted.id,
      start_date: ~D[2099-05-04],
      status: "pending",
      entries: []
    })

    {:ok, view, _html} = live(conn, "/nutritionist")
    attention = view |> element("#attention") |> render()

    assert attention =~ "Booking requests to answer"
    assert attention =~ "Bea Booker"
    assert attention =~ "Meal-plan drafts to approve"
    assert attention =~ ~s(href="/nutritionist/clients/#{drafted.id}/plan/2099-05-04")
    assert attention =~ "Unread messages"
    assert attention =~ ~s(href="/nutritionist/clients/#{chatty.id}?tab=messages")
    assert attention =~ "No visit in over a month"
    assert attention =~ "Quentin Quiet"
    # A client connected just now is not "quiet".
    refute attention =~ "Chris Chatty · no visit yet"
  end

  test "an empty day says so", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/nutritionist")
    assert view |> element("#sessions") |> render() =~ "No sessions today or tomorrow"
    assert view |> element("#attention") |> render() =~ "Nothing is waiting for you"
  end
end
