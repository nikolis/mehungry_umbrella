defmodule MehungryWeb.NutritionistLive.PlanPanelTest do
  @moduledoc """
  The client file's Plan panel (worklist P2-05): one week, three ways to fill
  it (copy last week, apply template, draft with AI), editing on the calendar.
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
             ~s(#plan-panel a[href="/nutritionist/clients/#{client.id}/calendar/#{week}"])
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

  test "copy last week onto an empty week", %{conn: conn, client: client, week: week} do
    meal(client, Date.add(week, -7), "lunch", "Lentil soup")
    {:ok, view, html} = live(conn, planning_path(client, week))

    # Last week has meals, so the panel opens on Copy.
    assert html =~ "Copies the 1 meal of"
    view |> element("#plan-method-copy button", "Copy last week") |> render_click()

    assert has_element?(view, "#plan-week-days", "Lentil soup")
    assert [_] = History.list_user_meals_in_range(client.id, week, Date.add(week, 6))
  end

  test "copy onto a week with meals asks first; replace swaps them", %{
    conn: conn,
    client: client,
    week: week
  } do
    meal(client, Date.add(week, -7), "lunch", "Lentil soup")
    meal(client, Date.add(week, 3), "dinner", "Old dinner")
    {:ok, view, _html} = live(conn, planning_path(client, week))

    view |> element("#plan-method-copy button", "Copy last week") |> render_click()
    assert has_element?(view, "#plan-method-copy", "Replace the whole week")

    render_click(view, "copy_week_mode", %{"mode" => "replace_week"})
    refute has_element?(view, "#plan-week-days", "Old dinner")
    assert has_element?(view, "#plan-week-days", "Lentil soup")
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
             ~s(#plan-panel a[href="/nutritionist/clients/#{client.id}/calendar/#{week}"])
           )

    assert {:error, {:live_redirect, %{to: to}}} =
             live(conn, "/nutritionist/clients/#{client.id}/calendar")

    assert to == "/nutritionist/clients/#{client.id}/calendar/#{week}"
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

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}?tab=planning")
    view |> element("#plan-tab-ai") |> render_click()
    assert has_element?(view, "#ai-dietary-phase", "Low-residue")

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}?tab=record")
    view |> form("#dietary-phase-form", %{phase: ""}) |> render_change()

    assert Mehungry.Professionals.get_client_record_by_user(nutritionist.id, client.id).dietary_phase ==
             nil
  end

  test "the AI drafts the panel's week", %{conn: conn, client: client, week: week} do
    {:ok, view, _html} = live(conn, planning_path(client, week))

    view |> element("#plan-tab-ai") |> render_click()
    assert has_element?(view, ~s(#ai-assist-form input[name="week"][value="#{week}"]))
  end
end
