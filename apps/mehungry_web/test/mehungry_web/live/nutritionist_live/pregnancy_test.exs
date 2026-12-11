defmodule MehungryWeb.NutritionistLive.PregnancyTest do
  @moduledoc """
  Worklist 8-G (pregnancy and gestational diabetes): the intake records the
  pregnancy; weight gain is followed against IOM 2009 by pre-pregnancy BMI; no
  weight-loss range; the IOM extra energy is in the range; GDM keeps at least
  175 g carbohydrate a day on the Plan.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{History, Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{CalorieBand, NutrientLimits, Pregnancy, TutorClientAssignment}

  describe "IOM 2009" do
    test "expected gain by pre-pregnancy BMI and week" do
      # First trimester: 0.5–2 kg spread over 13 weeks.
      assert Pregnancy.expected_gain(:normal, 13) == {0.5, 2.0}
      # Normal BMI at 23 weeks: 0.5 + 10 × 0.35, 2 + 10 × 0.50.
      assert Pregnancy.expected_gain(:normal, 23) == {4.0, 7.0}
      # Obese: 0.17–0.27 kg a week after the first trimester.
      assert Pregnancy.expected_gain(:obese, 23) == {2.2, 4.7}
      assert Pregnancy.total_gain(:underweight) == {12.5, 18.0}
    end

    test "the week moves on from the assessment; trimesters" do
      intake = %{pregnancy_weeks: 20, assessed_on: ~D[2026-11-13]}
      assert Pregnancy.current_weeks(intake, ~D[2026-12-11]) == 24
      assert Pregnancy.trimester(12) == 1
      assert Pregnancy.trimester(24) == 2
      assert Pregnancy.trimester(30) == 3
    end
  end

  describe "the plan range" do
    test "no weight-loss range in pregnancy, and the trimester's extra energy" do
      today = Date.utc_today()

      intake = %{
        age: 30,
        tdee_kcal: 2000,
        goal_type: "lose",
        pregnancy_weeks: 24,
        assessed_on: today
      }

      # 2nd trimester: +340 → 2340, a "lose" goal reads as healthy gain (±10%).
      assert %{aim: 2340, min: 2106, max: 2574, basis: :goal_pregnancy} = CalorieBand.band(intake)
      # Not pregnant: the deficit is kept.
      assert %{basis: :goal_lose, aim: 1700} =
               CalorieBand.band(%{age: 30, tdee_kcal: 2000, goal_type: "lose"})

      # Breastfeeding adds 330 (a deficit is still allowed).
      assert %{aim: 1981} =
               CalorieBand.band(%{
                 age: 30,
                 tdee_kcal: 2000,
                 goal_type: "lose",
                 breastfeeding: true
               })
    end
  end

  describe "the client file" do
    setup %{conn: conn} do
      pro = user_fixture()
      {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
      client = user_fixture()
      Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

      {:ok, record} =
        Professionals.create_client_record(%{
          professional_id: pro.id,
          user_id: client.id,
          full_name: "Maria (GDM)"
        })

      {:ok, _} =
        Professionals.create_intake(%{
          professional_client_id: record.id,
          assessed_on: Date.utc_today(),
          height_m: 1.65,
          weight_kg: 68.0,
          pre_pregnancy_weight_kg: 62.0,
          pregnancy_weeks: 24,
          gestational_diabetes: true,
          sex: "female",
          age: 31,
          activity_level: "light",
          goal_type: "lose"
        })

      %{conn: log_in_user(conn, pro), client: client, record: record}
    end

    test "shows the week, the gain against IOM 2009 and offers the GDM phase", %{
      conn: conn,
      client: client,
      record: record
    } do
      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")

      assert has_element?(view, "#pregnancy-card", "Week 24")
      # 62 kg at 1.65 m → BMI 22.8 (normal): about 4.4–7.5 kg by week 24; +6 kg is within.
      assert has_element?(view, "#pregnancy-gain", "Gained +6 kg")
      assert render(view) =~ "Within the range"
      refute render(view) =~ "· lose"

      view |> element("#apply-gdm-phase") |> render_click()
      # Applied: the card no longer offers it.
      refute has_element?(view, "#apply-gdm-phase")
      record = Repo.reload!(record)
      assert record.dietary_phase == "gestational_diabetes"
      assert record.nutrient_limits == %{"carbs_g_min" => 175}
    end

    test "a GDM day under 175 g carbohydrate is flagged; with gaps it is not", %{
      client: client,
      record: record
    } do
      {:ok, _} = Professionals.set_dietary_phase(record, "gestational_diabetes")
      today = Date.utc_today()

      {:ok, _} =
        History.create_user_meal(%{
          user_id: client.id,
          title: "Lunch",
          meal_type: "lunch",
          start_dt: NaiveDateTime.new!(today, ~T[12:00:00]),
          free_food_user_meals: [
            %{
              name: "Rice",
              grams: 200.0,
              nutrients_per_100g: %{
                "Carbohydrate, by difference" => %{"unit" => "g", "amount" => 28.0}
              }
            }
          ]
        })

      monday = Date.beginning_of_week(today)
      limits = Repo.reload!(record).nutrient_limits
      lines = MehungryWeb.NutrientLimitLines.week(client.id, monday, limits, 62.0)[today]

      assert [%{over?: true, text: text}] =
               Enum.filter(lines, &(&1.text =~ "Carbs"))

      assert text =~ "Carbs 56 g / at least 175 g"

      # A food without data: the total is a lower bound, so not flagged as under.
      {:ok, _} =
        History.create_user_meal(%{
          user_id: client.id,
          title: "Dinner",
          meal_type: "dinner",
          start_dt: NaiveDateTime.new!(today, ~T[19:00:00]),
          free_food_user_meals: [%{name: "Pie", grams: 200.0, nutrients_per_100g: %{}}]
        })

      [carbs] =
        MehungryWeb.NutrientLimitLines.week(client.id, monday, limits, 62.0)[today]
        |> Enum.filter(&(&1.text =~ "Carbs"))

      refute carbs.over?
      assert carbs.text =~ "≥ 56 g"
      assert NutrientLimits.suggested("gestational_diabetes", false) == %{"carbs_g_min" => 175}
    end

    test "the intake form records a pregnancy, and a new assessment carries it", %{
      conn: conn,
      client: client,
      record: record
    } do
      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}?tab=record")
      html = view |> element("button", "New assessment") |> render_click()
      assert html =~ "Pregnancy and breastfeeding"
      assert html =~ ~s(name="intake[pregnancy_weeks]")

      view
      |> form("#intake-form",
        intake: %{pregnancy_weeks: "26", breastfeeding: "false", pre_pregnancy_weight_kg: "61,5"}
      )
      |> render_submit()

      # Both assessments are dated today: find the new one by its weeks.
      saved = Enum.find(Professionals.list_intakes(record.id), &(&1.pregnancy_weeks == 26))
      assert saved.pre_pregnancy_weight_kg == 61.5
      # Carried forward from the first assessment.
      assert saved.gestational_diabetes == true
    end
  end
end
