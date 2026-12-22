defmodule MehungryWeb.NutritionistLive.ExchangeSheetTest do
  @moduledoc """
  Worklist 10-B: the exchange sheet prints what its counts add up to, leaves
  off per-meal columns that aren't filled in, warns before printing an almost
  empty week, and shows carbohydrate per meal in gestational diabetes.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{History, Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.TutorClientAssignment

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
        full_name: "Eleni S."
      })

    {:ok, _} =
      Professionals.create_intake(%{
        professional_client_id: record.id,
        assessed_on: Date.utc_today(),
        height_m: 1.65,
        weight_kg: 70.0,
        sex: "female",
        age: 32,
        activity_level: "light",
        target_kcal: 1900
      })

    # Fruit is a daily count that no meal was given (the reviewer's prm80).
    record =
      record
      |> Ecto.Changeset.change(
        exchange_plan: %{"starch" => 6, "fruit" => 3, "milk" => 2},
        exchange_meals: %{
          "breakfast" => %{"starch" => 2, "milk" => 1},
          "lunch" => %{"starch" => 4, "milk" => 1}
        }
      )
      |> Repo.update!()

    monday = Date.beginning_of_week(Date.utc_today())
    %{conn: log_in_user(conn, pro), client: client, record: record, monday: monday}
  end

  test "groups not given to meals" do
    assert Mehungry.Food.Exchanges.allocation_gaps(
             %{"starch" => 6, "fruit" => 3},
             %{"breakfast" => %{"starch" => 2}, "lunch" => %{"starch" => 4}}
           ) == ["fruit"]

    assert Mehungry.Food.Exchanges.allocation_gaps(%{"starch" => 6}, %{}) == []
  end

  test "the sheet prints what the counts add up to, and only the daily counts when split partly",
       %{conn: conn, client: client, monday: monday} do
    {:ok, view, html} =
      live(
        conn,
        ~p"/nutritionist/clients/#{client.id}/plan/print?week=#{Date.to_iso8601(monday)}&lang=en"
      )

    totals = Mehungry.Food.Exchanges.totals(%{"starch" => 6, "fruit" => 3, "milk" => 2})
    assert has_element?(view, "#print-exchange-energy", "About #{round(totals.kcal)} kcal")
    # The plan range is a screen note, never on the paper.
    assert has_element?(view, "#print-exchange-range.no-print")
    # Fruit isn't split: no per-meal columns, and the nutritionist is told.
    assert has_element?(view, "#print-exchange-gaps.no-print", "Fruit")
    refute html =~ ~s(scope="col" class="px-2 py-2 text-center")

    # An empty week: warned, and the exchanges can be printed alone.
    assert has_element?(view, "#plan-print-empty", "7 days have no meals")

    view |> element("#plan-print-exchanges-only") |> render_click()
    assert render(view) =~ "Only the exchanges are printed."
  end

  test "carbohydrate per meal in gestational diabetes", %{
    conn: conn,
    client: client,
    record: record,
    monday: monday
  } do
    {:ok, _} = Professionals.set_dietary_phase(record, "gestational_diabetes")

    {:ok, _} =
      History.create_user_meal(%{
        user_id: client.id,
        title: "Breakfast",
        meal_type: "breakfast",
        start_dt: NaiveDateTime.new!(monday, ~T[08:00:00]),
        free_food_user_meals: [
          %{
            name: "Oats",
            grams: 100.0,
            nutrients_per_100g: %{
              "Carbohydrate, by difference" => %{"unit" => "g", "amount" => 57.0}
            }
          }
        ]
      })

    {:ok, view, _html} =
      live(
        conn,
        ~p"/nutritionist/clients/#{client.id}/plan/print?week=#{Date.to_iso8601(monday)}&lang=en"
      )

    assert has_element?(view, "#plan-day-#{monday} th", "C 57 g")
  end

  test "the exchange editor compares the counts with the need in pregnancy" do
    html =
      render_component(
        &MehungryWeb.NutritionistLive.ClientDetailComponents.exchange_plan_panel/1,
        plan: %{"starch" => 6, "milk" => 2},
        meals: %{"breakfast" => %{"starch" => 2}},
        band: %{min: 1710, max: 2090},
        need: 2396
      )

    assert html =~ "the need in pregnancy is 2396"
    assert html =~ "Not split into meals yet"
  end
end
