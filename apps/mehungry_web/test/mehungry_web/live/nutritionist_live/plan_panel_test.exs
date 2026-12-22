defmodule MehungryWeb.NutritionistLive.PlanPanelTest do
  @moduledoc """
  The client file's Plan tab (worklist P2-05, 5-J, 8-H): one status line —
  the week, where it stands, the calorie range — and "Open the plan"; the
  week is built, reviewed, sent and printed on the Plan. The file's header
  has one primary next step.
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

    # The nutritionist sees the client's own meals only with their
    # health-data consent (D-3/D-7 follow-up).
    {:ok, _} =
      Mehungry.Professionals.grant_clinical_consent(
        client.id,
        Mehungry.Professionals.clinical_consent_version()
      )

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

  test "one status line: the week, its state, the range, and the way to the Plan", %{
    conn: conn,
    client: client,
    week: week
  } do
    {:ok, view, _html} = live(conn, planning_path(client, week))
    assert has_element?(view, "#plan-status-state", "nothing planned")

    meal(client, week, "breakfast", "Oat porridge")
    {:ok, view, _html} = live(conn, planning_path(client, week))

    assert has_element?(view, "#plan-status-state", "1 meal planned · not sent")

    assert has_element?(
             view,
             ~s(#open-plan[href="/nutritionist/clients/#{client.id}/plan/#{week}"])
           )

    # The week itself, and the exchanges, are on the Plan now.
    refute has_element?(view, "#plan-panel")
    refute has_element?(view, "#exchange-plan")

    # Empty history / ratings cards are hidden.
    refute render(view) =~ "Meal Plan History"
    refute render(view) =~ "Meal Plan Ratings"
  end

  test "the range is the client's plan range", %{conn: conn, client: client, nutritionist: n} do
    {:ok, record} =
      Mehungry.Professionals.create_client_record(%{
        professional_id: n.id,
        user_id: client.id,
        full_name: "Range Client"
      })

    {:ok, _} =
      Mehungry.Professionals.create_intake(%{
        professional_client_id: record.id,
        assessed_on: Date.utc_today(),
        target_kcal: 1800
      })

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}?tab=planning")
    assert has_element?(view, "#plan-status-range", "1620–1980 kcal")

    # The Plan grid and the printout say the same range, not a single number.
    {:ok, plan, _html} =
      conn
      |> put_connect_params(%{"viewport" => %{"width" => 1440}})
      |> live("/nutritionist/clients/#{client.id}/plan")

    assert has_element?(plan, "#plan-calorie-target", "Range 1620–1980 kcal")

    {:ok, _} = Mehungry.Professionals.set_exchange_plan(record, %{"starch" => "6"})
    {:ok, print, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan/print?lang=en")
    # The range is for the nutritionist, on screen; the paper says what the
    # counts add up to (10-B).
    assert has_element?(print, "#print-exchange-range.no-print", "1620–1980 kcal")
    assert has_element?(print, "#print-exchange-energy", "About")
  end

  test "with a draft pending, the status and the Plan open on the draft's week", %{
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

    assert has_element?(view, "#plan-status-state", "draft to review")

    assert has_element?(
             view,
             ~s(#open-plan[href="/nutritionist/clients/#{client.id}/plan/#{week}"])
           )

    refute has_element?(view, "#plan-draft-review")

    assert {:error, {:live_redirect, %{to: to}}} =
             live(conn, "/nutritionist/clients/#{client.id}/plan")

    assert to == "/nutritionist/clients/#{client.id}/plan/#{week}"
  end

  describe "the header's one next step" do
    test "log the first visit, then review a draft, then send the week", %{
      conn: conn,
      client: client,
      week: week,
      nutritionist: nutritionist
    } do
      # A self-registered client with no name: add it first (9-F).
      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}")
      assert has_element?(view, "#next-step", "Add their name")
      assert has_element?(view, "#client-name-missing")

      {:ok, record} =
        Mehungry.Professionals.create_client_record(%{
          professional_id: nutritionist.id,
          user_id: client.id,
          full_name: "Next Step Client"
        })

      # Named, no visit and nothing booked: book the first visit.
      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}")
      assert has_element?(view, "#next-step", "Book a first visit")
      refute has_element?(view, "#client-name-missing")

      {:ok, _} =
        Mehungry.Professionals.create_consultation_note(%{
          professional_client_id: record.id,
          visit_date: Date.utc_today()
        })

      draft =
        Repo.insert!(%Mehungry.Professionals.PlanDraft{
          professional_id: nutritionist.id,
          client_id: client.id,
          start_date: week,
          entries: [],
          status: "pending"
        })

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}")

      assert has_element?(
               view,
               ~s(#next-step[href="/nutritionist/clients/#{client.id}/plan/#{week}"]),
               "Review draft"
             )

      Repo.delete!(draft)
      meal(client, week, "lunch", "Lentil soup")
      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}?week=#{week}")
      assert has_element?(view, "#next-step", "Send the plan")
    end

    test "a client with no login: send their link first", %{conn: conn, nutritionist: n} do
      {:ok, %{user: managed}} = Mehungry.Professionals.create_managed_client(n.id, "Eleni")
      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{managed.id}")
      assert has_element?(view, "#get-claim-link", "Send their link")
      refute has_element?(view, "#next-step")
    end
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
end
