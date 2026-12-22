defmodule MehungryWeb.NutritionistLive.VitaminsMineralsTest do
  @moduledoc """
  The Plan's "Vitamins & minerals": a row under the week's totals counting
  each day's low nutrients, and a modal with the day's list against the
  client's EFSA reference — missing data named, never read as 0.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.{History, Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{PlanDraft, TutorClientAssignment}

  setup %{conn: conn} do
    pro = user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

    # The nutritionist sees the client's own meals only with their
    # health-data consent (D-3/D-7 follow-up).
    {:ok, _} =
      Mehungry.Professionals.grant_clinical_consent(
        client.id,
        Mehungry.Professionals.clinical_consent_version()
      )

    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: pro.id,
        user_id: client.id,
        full_name: "Eleni Client"
      })

    %{conn: log_in_user(conn, pro), pro: pro, client: client, record: record}
  end

  defp intake(record, attrs) do
    {:ok, _} =
      Professionals.create_intake(
        Map.merge(
          %{
            professional_client_id: record.id,
            assessed_on: Date.utc_today(),
            height_m: 1.65,
            weight_kg: 62.0,
            activity_level: "light"
          },
          attrs
        )
      )
  end

  defp food(client, name, grams, per_100g, date \\ Date.utc_today()) do
    {:ok, _} =
      History.create_user_meal(%{
        user_id: client.id,
        title: "Lunch",
        meal_type: "lunch",
        start_dt: NaiveDateTime.new!(date, ~T[12:00:00]),
        free_food_user_meals: [%{name: name, grams: grams, nutrients_per_100g: per_100g}]
      })
  end

  defp open(conn, client, path \\ nil) do
    {:ok, view, _html} =
      conn
      |> put_connect_params(%{"viewport" => %{"width" => 1440}})
      |> live(path || ~p"/nutritionist/clients/#{client.id}/plan")

    view
  end

  test "the row counts each day's low nutrients; the modal lists them", %{
    conn: conn,
    client: client,
    record: record
  } do
    intake(record, %{sex: "female", age: 30})

    food(client, "Orange", 100.0, %{
      "Vitamin C" => %{"unit" => "mg", "amount" => 40.0},
      "Calcium" => %{"unit" => "mg", "amount" => 40.0}
    })

    today = Date.utc_today()
    view = open(conn, client)

    cell = view |> element("#micros-#{today}") |> render()
    # Calcium 40 of 950 mg is low and in a woman's default focus; vitamin C
    # (40 of 95 mg) is low too but not in focus, so it isn't reported.
    assert cell =~ "Calcium low"
    refute cell =~ "Vitamin C"

    view |> element("#micros-#{today}") |> render_click()
    assert has_element?(view, "#day_micros_modal")
    html = view |> element("#day_micros_modal") |> render()

    assert html =~ "Compared with: EFSA reference, woman 25–49."
    vitamin_c = view |> element("#micro-vitamin_c") |> render()
    assert vitamin_c =~ "42%"
    # Out of focus: shown, but not in the warning colour.
    refute vitamin_c =~ "text-status-warn"
    assert view |> element("#micro-calcium") |> render() =~ "text-status-warn"
    # Iron: no food has a value — "No data", never 0%.
    iron = view |> element("#micro-iron") |> render()
    assert iron =~ "No data"
    refute iron =~ "0%"
    # The day's meal links to the meal editor.
    assert html =~ "Orange"
  end

  test "a food without data makes the total a lower bound and is named", %{
    conn: conn,
    client: client,
    record: record
  } do
    intake(record, %{sex: "male", age: 40})
    food(client, "Kiwi", 100.0, %{"Vitamin C" => %{"unit" => "mg", "amount" => 90.0}})
    food(client, "Home bread", 100.0, %{})

    view = open(conn, client)
    view |> element("#micros-#{Date.utc_today()}") |> render_click()

    row = view |> element("#micro-vitamin_c") |> render()
    assert row =~ "≥ 90"
    assert row =~ "1 food has no data"
    assert row =~ "Home bread"
  end

  test "pregnancy's default focus (folate, iron, calcium, vitamin D, B12) comes first", %{
    conn: conn,
    client: client,
    record: record
  } do
    intake(record, %{sex: "female", age: 32, pregnancy_weeks: 20})
    food(client, "Lentils", 200.0, %{"Folate" => %{"unit" => "µg", "amount" => 180.0}})

    view = open(conn, client)
    view |> element("#micros-#{Date.utc_today()}") |> render_click()
    html = view |> element("#day_micros_modal") |> render()

    assert html =~ "woman 25–49, pregnant"
    assert html =~ "Focus for this client"
    assert html =~ "Default for this client"
    # 360 µg of the 600 µg pregnancy reference.
    assert view |> element("#micro-folate") |> render() =~ "60%"
  end

  test "without a sex on the file the EU NRV is used, with a way to add it", %{
    conn: conn,
    client: client
  } do
    food(client, "Orange", 100.0, %{"Vitamin C" => %{"unit" => "mg", "amount" => 40.0}})

    view = open(conn, client)
    view |> element("#micros-#{Date.utc_today()}") |> render_click()
    html = view |> element("#day_micros_modal") |> render()

    assert html =~ "EU label reference (NRV), average adult"
    assert html =~ "Add sex and age for personal values"
    # 40 of the 80 mg NRV.
    assert view |> element("#micro-vitamin_c") |> render() =~ "50%"
  end

  test "a day only the pending draft fills opens as the draft", %{
    conn: conn,
    pro: pro,
    client: client,
    record: record
  } do
    intake(record, %{sex: "female", age: 30})
    mu = measurement_unit_fixture()
    ingredient = ingredient_fixture(%{name: "Chickpeas #{System.unique_integer()}"})

    recipe =
      recipe_fixture(client, %{
        title: "Chickpea soup",
        recipe_ingredients: [
          %{ingredient_id: ingredient.id, measurement_unit_id: mu.id, quantity: 100}
        ]
      })

    week = Date.add(Date.beginning_of_week(Date.utc_today()), 7)

    Repo.insert!(%PlanDraft{
      professional_id: pro.id,
      client_id: client.id,
      start_date: week,
      status: "pending",
      mode: "fill_gaps",
      summary: "Draft",
      entries: [
        %{
          "day_index" => 1,
          "meal_type" => "lunch",
          "items" => [%{"recipe_id" => recipe.id, "servings" => 1}]
        }
      ]
    })

    view = open(conn, client, "/nutritionist/clients/#{client.id}/plan/#{Date.to_iso8601(week)}")

    assert view |> element("#micros-#{week}") |> render() =~ "Draft"

    view |> element("#micros-#{week}") |> render_click()
    assert has_element?(view, "#day_micros_modal-draft", "AI draft — not approved yet")
    assert view |> element("#day_micros_modal") |> render() =~ "Chickpea soup"
  end

  test "‹ › step through the week and closing hides the modal", %{
    conn: conn,
    client: client,
    record: record
  } do
    intake(record, %{sex: "female", age: 30})
    monday = Date.beginning_of_week(Date.utc_today())
    food(client, "Orange", 100.0, %{"Vitamin C" => %{"unit" => "mg", "amount" => 40.0}}, monday)

    view = open(conn, client)
    view |> element("#micros-#{monday}") |> render_click()
    assert view |> element("#day_micros_modal") |> render() =~ "Orange"

    render_click(view, "micros_open", %{"date" => Date.to_iso8601(Date.add(monday, 1))})
    assert view |> element("#day_micros_modal") |> render() =~ "No meals on this day."

    render_click(view, "micros_close", %{})
    refute has_element?(view, "#day_micros_modal")
  end

  test "the client file's limits replace EFSA and are marked as the nutritionist's", %{
    conn: conn,
    client: client,
    record: record
  } do
    intake(record, %{sex: "male", age: 60})
    {:ok, record} = Professionals.set_dietary_phase(record, "renal_ckd")

    {:ok, _} =
      Professionals.set_nutrient_limits(record, %{"sodium_mg" => "2000", "potassium_mg" => "2000"})

    food(client, "Banana", 600.0, %{"Potassium" => %{"unit" => "mg", "amount" => 360.0}})

    view = open(conn, client)
    assert view |> element("#micros-#{Date.utc_today()}") |> render() =~ "1 over a limit"

    view |> element("#micros-#{Date.utc_today()}") |> render_click()

    assert view |> element("#day_micros_modal-client-limits") |> render() =~
             "Potassium, Sodium: your limits from the client file (Kidney disease (CKD 3–4)), in place of EFSA."

    potassium = view |> element("#micro-potassium") |> render()
    assert potassium =~ "your limit"
    assert potassium =~ "of 2000 mg"
    assert potassium =~ "Above the limit"
  end

  test "the nutritionist stars the nutrients to watch; only those are reported as low", %{
    conn: conn,
    client: client,
    record: record
  } do
    intake(record, %{sex: "female", age: 30})

    food(client, "Orange", 100.0, %{
      "Vitamin C" => %{"unit" => "mg", "amount" => 40.0},
      "Calcium" => %{"unit" => "mg", "amount" => 40.0}
    })

    today = Date.utc_today()
    view = open(conn, client)
    view |> element("#micros-#{today}") |> render_click()

    # Unstar calcium, star vitamin C: now vitamin C is the low one.
    view |> element("#micro-calcium button[phx-click=micros_focus]") |> render_click()
    view |> element("#micro-vitamin_c button[phx-click=micros_focus]") |> render_click()

    assert Repo.reload!(record).focus_micronutrients ==
             ~w(iron folate vitamin_d magnesium vitamin_c)

    assert view |> element("#micros-#{today}") |> render() =~ "Vitamin C low"
    assert view |> element("#day_micros_modal-focus-note") |> render() =~ "Chosen by you"

    # No cap: a sixth and seventh can be added.
    view |> element("#micro-zinc button[phx-click=micros_focus]") |> render_click()
    view |> element("#micro-selenium button[phx-click=micros_focus]") |> render_click()

    assert Repo.reload!(record).focus_micronutrients ==
             ~w(iron folate vitamin_d magnesium vitamin_c zinc selenium)

    # Back to the defaults.
    view |> element("#day_micros_modal-focus-note button", "Use defaults") |> render_click()
    assert Repo.reload!(record).focus_micronutrients == nil
    assert view |> element("#micros-#{today}") |> render() =~ "Calcium low"
  end
end
