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
    # A completed step is struck through rather than offering its CTA link.
    assert html =~ "line-through"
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

    # 07:00 UTC on a winter day is 09:00 in Athens (EET, UTC+2).
    Mehungry.Repo.insert!(%Professionals.Appointment{
      professional_id: n.id,
      external_client_name: "Walk-in",
      scheduled_at: ~N[2099-01-15 07:00:00],
      title: "First consult",
      status: "accepted"
    })

    {:ok, _view, html} = live(conn, "/nutritionist")
    assert html =~ "Jan 15, 2099 09:00"
    refute html =~ "Jan 15, 2099 07:00"
  end
end
