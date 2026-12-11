defmodule MehungryWeb.NutritionistLive.PlanPrintTest do
  @moduledoc """
  Worklist Phase 4 (2): a client's week as a printable plan, in Greek or
  English, under the practice letterhead; only for the nutritionist's own client.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.History.{FreeFoodUserMeal, UserMeal}
  alias Mehungry.Professionals.TutorClientAssignment

  setup %{conn: conn} do
    nutritionist = user_fixture()

    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: nutritionist.id,
        display_name: "Eleni Papadopoulou",
        specialization: "Dietitian",
        registration_body: "ΠΣΔΔ",
        registration_number: "1234"
      })

    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: nutritionist.id, client_id: client.id})

    monday = Date.add(Date.utc_today(), 1 - Date.day_of_week(Date.utc_today()))

    meal =
      Repo.insert!(%UserMeal{
        user_id: client.id,
        title: "Breakfast",
        meal_type: "breakfast",
        start_dt: NaiveDateTime.new!(monday, ~T[08:00:00]),
        end_dt: NaiveDateTime.new!(monday, ~T[08:30:00])
      })

    Repo.insert!(%FreeFoodUserMeal{
      user_meal_id: meal.id,
      name: "Greek yogurt",
      grams: 200.0,
      nutrients_per_100g: %{}
    })

    %{conn: log_in_user(conn, nutritionist), client: client, monday: monday}
  end

  test "prints the week's meals with portions under the letterhead", %{
    conn: conn,
    client: client,
    monday: monday
  } do
    {:ok, view, html} =
      live(
        conn,
        ~p"/nutritionist/clients/#{client.id}/plan/print?week=#{Date.to_iso8601(monday)}&lang=en"
      )

    assert html =~ "Eleni Papadopoulou"
    assert html =~ "Registered with ΠΣΔΔ · 1234"
    assert has_element?(view, "#plan-day-#{monday}", "Breakfast")
    assert has_element?(view, "#plan-day-#{monday}", "Greek yogurt — 200 g")
    assert has_element?(view, "#printable")
  end

  test "the same week in Greek", %{conn: conn, client: client, monday: monday} do
    {:ok, view, _html} =
      live(
        conn,
        ~p"/nutritionist/clients/#{client.id}/plan/print?week=#{Date.to_iso8601(monday)}&lang=el"
      )

    assert has_element?(view, "#plan-day-#{monday}", "Πρωινό")
    assert render(view) =~ "Εκτύπωση / Αποθήκευση ως PDF"
  end

  test "a Greek printout writes a unit with no Greek name in grams (9-C)", %{
    conn: conn,
    client: client,
    monday: monday
  } do
    bread = Mehungry.FoodFixtures.ingredient_fixture(%{name: "Bread, white, print test"})

    slice =
      Repo.insert!(%Mehungry.Food.IngredientPortion{
        ingredient_id: bread.id,
        description: "medium whole (2-3/4\" dia)",
        gram_weight: 30.0
      })

    {:ok, _} =
      Mehungry.History.create_user_meal(%{
        start_dt: NaiveDateTime.new!(monday, ~T[13:00:00]),
        user_id: client.id,
        title: "Lunch",
        meal_type: "lunch",
        ingredient_user_meals: [
          %{ingredient_id: bread.id, quantity: 2.0, ingredient_portion_id: slice.id}
        ]
      })

    {:ok, _view, html} =
      live(
        conn,
        ~p"/nutritionist/clients/#{client.id}/plan/print?week=#{Date.to_iso8601(monday)}&lang=el"
      )

    assert html =~ "— 60 g"
    refute html =~ "medium whole"

    # In English the portion keeps its name, without the garbled measure.
    {:ok, _view, html} =
      live(
        conn,
        ~p"/nutritionist/clients/#{client.id}/plan/print?week=#{Date.to_iso8601(monday)}&lang=en"
      )

    assert html =~ "2 medium whole"
    refute html =~ "( -"
  end

  test "someone else's client is not printable", %{conn: conn} do
    stranger = user_fixture()

    assert {:error, {:live_redirect, %{to: "/nutritionist/clients"}}} =
             live(conn, ~p"/nutritionist/clients/#{stranger.id}/plan/print")
  end

  test "the Plan links to the printable week", %{
    conn: conn,
    client: client,
    monday: monday
  } do
    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}/plan/#{Date.to_iso8601(monday)}")

    assert has_element?(
             view,
             ~s|#plan-print-link[href="/nutritionist/clients/#{client.id}/plan/print?week=#{monday}"]|
           )
  end
end
