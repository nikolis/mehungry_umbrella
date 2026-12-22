defmodule MehungryWeb.NutritionistLive.RenalLimitsTest do
  @moduledoc """
  Worklist 8-G (CKD 3–4): the renal phase pre-fills KDOQI 2020 limits for the
  nutritionist to adjust; each day's protein / sodium / potassium / phosphorus
  is shown against them on the Plan and the printout, over-limit days flagged,
  and missing data never read as 0 ("≥ …, n foods without data").
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{History, Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{NutrientLimits, TutorClientAssignment}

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
        full_name: "Renal Client"
      })

    {:ok, _} =
      Professionals.create_intake(%{
        professional_client_id: record.id,
        assessed_on: Date.utc_today(),
        height_m: 1.70,
        weight_kg: 70.0,
        sex: "male",
        age: 60,
        activity_level: "light"
      })

    %{conn: log_in_user(conn, pro), pro: pro, client: client, record: record}
  end

  # A food logged on its own, with per-100 g values (or none).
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

  defp salty do
    %{
      "Sodium" => %{"unit" => "mg", "amount" => 1500.0},
      "Potassium" => %{"unit" => "mg", "amount" => 300.0},
      "Phosphorus" => %{"unit" => "mg", "amount" => 200.0},
      "Protein" => %{"unit" => "g", "amount" => 20.0}
    }
  end

  describe "the limits" do
    test "KDOQI 2020 suggestions, with diabetes the higher protein range" do
      assert %{"protein_g_per_kg_max" => 0.6, "sodium_mg" => 2300} =
               NutrientLimits.suggested("renal_ckd", false)

      assert %{"protein_g_per_kg_min" => 0.6, "protein_g_per_kg_max" => 0.8} =
               NutrientLimits.suggested("renal_ckd", true)

      assert NutrientLimits.suggested("low_fodmap", false) == %{}
    end

    test "choosing the renal phase pre-fills them; limits already set are kept", %{
      record: record
    } do
      {:ok, record} = Professionals.set_dietary_phase(record, "renal_ckd")

      assert record.nutrient_limits == %{
               "protein_g_per_kg_min" => 0.55,
               "protein_g_per_kg_max" => 0.6,
               "sodium_mg" => 2300
             }

      {:ok, record} =
        Professionals.set_nutrient_limits(record, %{
          "sodium_mg" => "2000",
          "potassium_mg" => "2500"
        })

      {:ok, record} = Professionals.set_dietary_phase(record, nil)
      {:ok, record} = Professionals.set_dietary_phase(record, "renal_ckd")
      assert record.nutrient_limits == %{"sodium_mg" => 2000.0, "potassium_mg" => 2500.0}
    end

    test "protein per kg becomes grams on the client's weight" do
      assert %{protein: {39, 42}, sodium: 2300} =
               NutrientLimits.daily(
                 %{
                   "protein_g_per_kg_min" => 0.55,
                   "protein_g_per_kg_max" => 0.6,
                   "sodium_mg" => 2300
                 },
                 70.0
               )
    end
  end

  test "a day's totals count only what has data, and the gaps", %{client: client} do
    food(client, "Salty soup", 200.0, salty())
    food(client, "Home bread", 100.0, %{})

    monday = Date.beginning_of_week(Date.utc_today())
    totals = NutrientLimits.week_totals(client.id, monday)[Date.utc_today()]

    assert_in_delta totals.sodium.amount, 3000.0, 0.5
    assert totals.sodium.missing == 1
    assert_in_delta totals.protein.amount, 40.0, 0.1
  end

  test "the Plan and the printout show each day against the limits", %{
    conn: conn,
    client: client,
    record: record
  } do
    {:ok, _} = Professionals.set_dietary_phase(record, "renal_ckd")
    food(client, "Salty soup", 200.0, salty())
    food(client, "Home bread", 100.0, %{})
    today = Date.utc_today()

    {:ok, view, _html} =
      conn
      |> put_connect_params(%{"viewport" => %{"width" => 1440}})
      |> live(~p"/nutritionist/clients/#{client.id}/plan")

    cell = view |> element("#limits-#{today}") |> render()
    # 3,000 mg sodium known, one food without data: a lower bound, over 2,300.
    assert cell =~ "Na ≥ 3 / 2.3 g"
    assert cell =~ "(1 food without data)"
    assert cell =~ "text-status-crit"
    # 40 g protein on 70 kg: 0.57 g/kg, inside 39–42 g.
    assert cell =~ "Protein ≥ 40 g (0.57 g/kg) / 39–42 g"

    {:ok, _print, html} =
      live(
        conn,
        "/nutritionist/clients/#{client.id}/plan/print?lang=en&week=#{Date.to_iso8601(today)}"
      )

    assert html =~ "Na ≥ 3 / 2.3 g"
  end

  test "the client file offers the renal phase and saves the limits", %{
    conn: conn,
    client: client,
    record: record
  } do
    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}?tab=record")

    view |> form("#dietary-phase-form", phase: "renal_ckd") |> render_change()
    assert has_element?(view, "#nutrient-limits-form")

    view
    |> form("#nutrient-limits-form",
      limits: %{
        protein_g_per_kg_min: "0.6",
        protein_g_per_kg_max: "0.8",
        sodium_mg: "2000",
        potassium_mg: "2400",
        phosphorus_mg: ""
      }
    )
    |> render_submit()

    assert Repo.reload!(record).nutrient_limits == %{
             "protein_g_per_kg_min" => 0.6,
             "protein_g_per_kg_max" => 0.8,
             "sodium_mg" => 2000.0,
             "potassium_mg" => 2400.0
           }

    # Saved floats show as typed, not "2.0e3" (found by the tutorials, 2026-12-12).
    html = view |> element("#nutrient-limits-form") |> render()
    assert html =~ ~s(value="2000")
    assert html =~ ~s(value="0.6")
    refute html =~ "e3"
  end
end
