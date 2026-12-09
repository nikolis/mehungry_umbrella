defmodule MehungryWeb.NutritionistLive.PlanPanelTest do
  @moduledoc """
  The client file's Plan panel (worklist P2-05, 5-J): one week at a glance, a
  pending draft pointing to the Plan, and "Open the plan" — filling the week
  (copy, template, AI) happens on the Plan.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{History, Repo, Subscriptions}
  alias Mehungry.Professionals.TutorClientAssignment

  setup %{conn: conn} do
    nutritionist = user_fixture()

    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: nutritionist.id, client_id: client.id})

    # Always a future week, so nothing is "in the past".
    week = Date.add(Date.beginning_of_week(Date.utc_today()), 14)

    %{
      conn: log_in_user(conn, nutritionist),
      client: client,
      week: week,
      nutritionist: nutritionist
    }
  end

  defp meal(user, date, type, food) do
    {:ok, _} =
      History.create_user_meal(%{
        user_id: user.id,
        meal_type: type,
        title: History.MealType.label(type),
        start_dt: NaiveDateTime.new!(date, ~T[09:00:00]),
        free_food_user_meals: [%{name: food, grams: 100.0, nutrients_per_100g: %{}}]
      })
  end

  defp planning_path(client, week),
    do: "/nutritionist/clients/#{client.id}?tab=planning&week=#{week}"

  test "shows the week's meals and links to the calendar on that week", %{
    conn: conn,
    client: client,
    week: week
  } do
    meal(client, week, "breakfast", "Oat porridge")
    {:ok, view, _html} = live(conn, planning_path(client, week))

    assert has_element?(view, "#plan-week-days", "Oat porridge")

    assert has_element?(
             view,
             ~s(#plan-panel a[href="/nutritionist/clients/#{client.id}/plan/#{week}"])
           )

    # Empty history / ratings cards are hidden.
    refute render(view) =~ "Meal Plan History"
    refute render(view) =~ "Meal Plan Ratings"
  end

  test "the week navigator moves a week at a time", %{conn: conn, client: client, week: week} do
    {:ok, view, _html} = live(conn, planning_path(client, week))

    view |> element(~s(a[aria-label="Next week"])) |> render_click()
    assert_patch(view, planning_path(client, Date.add(week, 7)))
  end

  test "with a draft pending, the panel and the client calendar open on the draft's week", %{
    conn: conn,
    client: client,
    week: week,
    nutritionist: nutritionist
  } do
    Repo.insert!(%Mehungry.Professionals.PlanDraft{
      professional_id: nutritionist.id,
      client_id: client.id,
      start_date: week,
      entries: [],
      status: "pending"
    })

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}?tab=planning")

    assert has_element?(
             view,
             ~s(#plan-panel a[href="/nutritionist/clients/#{client.id}/plan/#{week}"])
           )

    assert {:error, {:live_redirect, %{to: to}}} =
             live(conn, "/nutritionist/clients/#{client.id}/plan")

    assert to == "/nutritionist/clients/#{client.id}/plan/#{week}"
  end

  test "the nutritionist sets a dietary phase on the Record tab; the AI tab shows it", %{
    conn: conn,
    client: client,
    nutritionist: nutritionist
  } do
    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}?tab=record")

    view |> form("#dietary-phase-form", %{phase: "low_residue"}) |> render_change()
    assert render(view) =~ "AI drafts leave out"

    record = Mehungry.Professionals.get_client_record_by_user(nutritionist.id, client.id)
    assert record.dietary_phase == "low_residue"

    # The AI draft is started on the Plan (5-J), which shows the phase.
    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")
    assert has_element?(view, "#ai-dietary-phase", "Low-residue")

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}?tab=record")
    view |> form("#dietary-phase-form", %{phase: ""}) |> render_change()

    assert Mehungry.Professionals.get_client_record_by_user(nutritionist.id, client.id).dietary_phase ==
             nil
  end

  test "filling the week happens on the plan; a pending draft points there (5-J)", %{
    conn: conn,
    client: client,
    week: week,
    nutritionist: nutritionist
  } do
    {:ok, view, html} = live(conn, planning_path(client, week))
    assert html =~ "draft the week with AI on the plan"
    refute has_element?(view, "#plan-tab-ai")
    assert has_element?(view, "#open-plan")

    Repo.insert!(%Mehungry.Professionals.PlanDraft{
      professional_id: nutritionist.id,
      client_id: client.id,
      start_date: week,
      entries: [],
      status: "pending"
    })

    {:ok, view, _html} = live(conn, planning_path(client, week))
    refute has_element?(view, "#plan-draft-review")

    assert has_element?(
             view,
             ~s(#draft-waiting a[href="/nutritionist/clients/#{client.id}/plan/#{week}"])
           )
  end
end
