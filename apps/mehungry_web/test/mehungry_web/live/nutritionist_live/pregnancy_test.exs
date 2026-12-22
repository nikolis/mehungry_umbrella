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

  describe "pre-pregnancy BMI class (9-A)" do
    test "a BMI just under 25 is normal weight, not overweight" do
      # Client 83: 68 kg at 1.65 m = 24.98.
      intake = %{pregnancy_weeks: 26, pre_pregnancy_weight_kg: 68.0, height_m: 1.65}
      status = Pregnancy.status(intake, 78.5, Date.utc_today())

      assert status.pre_bmi == 24.9
      assert status.bmi_class == :normal
      # Normal-weight range: 11.5–16 kg in total.
      assert status.total == {11.5, 16.0}
    end
  end

  describe "the IOM gain band on the weight chart (9-A)" do
    test "the week and the range on any date, before or after the assessment" do
      intake = %{
        pregnancy_weeks: 26,
        assessed_on: ~D[2026-12-11],
        pre_pregnancy_weight_kg: 62.0,
        height_m: 1.65
      }

      assert Pregnancy.weeks_at(intake, ~D[2026-12-11]) == 26
      assert Pregnancy.weeks_at(intake, ~D[2026-11-13]) == 22
      # 62 kg at 1.65 m: normal. Week 23: +4.0–7.0 kg.
      assert Pregnancy.gain_band(intake, ~D[2026-11-20]) == {66.0, 69.0}
      # Before conception: no band.
      assert Pregnancy.gain_band(intake, ~D[2026-01-01]) == nil
    end

    test "the chart draws it, with no adult band and no ideal-weight goal" do
      context = %{
        height_m: 1.65,
        ideal_weight_kg: 60.0,
        pregnant: true,
        pregnancy: %{
          pregnancy_weeks: 26,
          assessed_on: ~D[2026-12-11],
          pre_pregnancy_weight_kg: 62.0,
          height_m: 1.65
        }
      }

      history = [
        %{date: ~D[2026-10-16], source: :visit, weight_kg: 64.0},
        %{date: ~D[2026-12-11], source: :visit, weight_kg: 68.0}
      ]

      svg =
        history
        |> MehungryWeb.MeasurementChart.chart_svg("weight_kg", context)
        |> Phoenix.HTML.safe_to_string()

      assert svg =~ ~s(id="iom-band")
      refute svg =~ "healthy range"
      refute svg =~ "goal"
      assert :iom_band in MehungryWeb.MeasurementChart.legend_items(context, "weight_kg")
      refute :goal in MehungryWeb.MeasurementChart.legend_items(context, "weight_kg")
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

    test "the printable record classifies by the BMI before pregnancy (9-A)", %{
      conn: conn,
      record: record
    } do
      {:ok, view, _html} = live(conn, ~p"/nutritionist/records/#{record.id}")
      html = render(view)

      # 62 kg at 1.65 m before → 22.77, shown 22.7 (rounded down), normal;
      # today's 68 kg is not classified.
      assert html =~ "BMI before pregnancy"
      assert html =~ "22.7"
      assert html =~ "Healthy weight"
      refute html =~ "Overweight"
      assert html =~ "Need in pregnancy"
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

    test "nothing clinical on the client's paper; food safety on every copy (10-A)", %{
      conn: conn,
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

      week = Date.to_iso8601(Date.beginning_of_week(today))

      # The nutritionist sees the limit line and a warning, on screen only.
      {:ok, view, _html} =
        live(conn, ~p"/nutritionist/clients/#{client.id}/plan/print?week=#{week}&lang=en")

      assert has_element?(view, "#plan-print-limits", "1 day outside the limits")
      assert has_element?(view, ~s([id^="plan-limits-"].no-print))
      assert has_element?(view, "#pregnancy-food-safety", "Food safety in pregnancy")

      # The client's own copy: no limit line, the food-safety block.
      client_conn = log_in_user(build_conn(), client)

      {:ok, _} =
        Professionals.grant_clinical_consent(client.id, Professionals.clinical_consent_version())

      {:ok, mine, _html} = live(client_conn, "/en/my-nutritionist/plan?week=#{week}")
      refute has_element?(mine, ~s([id^="plan-limits-"]))
      refute has_element?(mine, "#plan-print-limits")
      assert has_element?(mine, "#pregnancy-food-safety")

      {:ok, hub, _html} = live(client_conn, "/en/my-nutritionist")
      assert has_element?(hub, "#pregnancy-food-safety", "Liver")
    end

    test "deli meats and liver are spotted for pregnancy" do
      alias Mehungry.Professionals.PregnancyFoodSafety
      assert PregnancyFoodSafety.unsafe?(["Γαλοπούλα, φέτες"])
      assert PregnancyFoodSafety.unsafe?(["Ham, sliced"])
      assert PregnancyFoodSafety.unsafe?(["Μοσχαρίσιο συκώτι"])
      refute PregnancyFoodSafety.unsafe?(["Chicken breast, roasted", "Γαλοπούλα ψητή"])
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

  describe "one pregnancy switch (9-A)" do
    test "any sign of pregnancy switches it on; a due date dates it and ends it" do
      today = ~D[2026-12-11]
      assert Pregnancy.pregnant?(%{gestational_diabetes: true}, today)
      assert Pregnancy.pregnant?(%{pregnancy_signal: "gdm_condition"}, today)
      refute Pregnancy.pregnant?(%{}, today)

      # 40 weeks at the due date: due in 14 weeks → week 26.
      due = %{due_date: Date.add(today, 98)}
      assert Pregnancy.pregnant?(due, today)
      assert Pregnancy.current_weeks(due, today) == 26

      # Two weeks after the due date the file leaves pregnancy mode.
      refute Pregnancy.pregnant?(%{due_date: Date.add(today, -15), pregnancy_weeks: 30}, today)

      # Without weeks the status asks for them.
      assert %{weeks: nil, missing: [:weeks, :pre_pregnancy_weight]} =
               Pregnancy.status(
                 %{gestational_diabetes: true, pregnancy_trimester: nil},
                 70.0,
                 today
               )
    end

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
          full_name: "Eleni (ΔΚ)"
        })

      # Client 83's case: overweight by today's weight, a "lose" goal, no
      # pregnancy fields filled in.
      {:ok, _} =
        Professionals.create_intake(%{
          professional_client_id: record.id,
          assessed_on: Date.utc_today(),
          height_m: 1.65,
          weight_kg: 78.5,
          sex: "female",
          age: 32,
          activity_level: "light",
          goal_type: "lose"
        })

      %{conn: log_in_user(conn, pro), client: client, record: record}
    end

    test "a linked gestational-diabetes condition puts the file in pregnancy mode", %{
      conn: conn,
      client: client,
      record: record
    } do
      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")
      assert render(view) =~ "Overweight"
      refute has_element?(view, "#pregnancy-card")

      gdm =
        Mehungry.Repo.insert!(%Mehungry.Health.Condition{
          name: "Gestational Diabetes Mellitus",
          icd10_code: "O24.4"
        })

      Professionals.add_client_condition(record.id, gdm.id)
      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")

      assert has_element?(view, "#pregnancy-card", "Pregnant")
      assert has_element?(view, "#pregnancy-weeks-missing")
      assert has_element?(view, "#pregnancy-goal-warning")
      assert has_element?(view, "#apply-gdm-phase")
      refute render(view) =~ "Overweight"
      assert render(view) =~ "kcal in pregnancy"
      # The plan range is not a weight-loss range.
      refute render(view) =~ "· lose"
    end

    test "ticking gestational diabetes on an assessment shows the condition without a reload",
         %{conn: conn, client: client} do
      gdm =
        Mehungry.Repo.insert!(%Mehungry.Health.Condition{
          name: "Gestational Diabetes Mellitus",
          icd10_code: "O24.4"
        })

      chip = "button[phx-click=remove_condition][phx-value-id='#{gdm.id}']"
      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}?tab=record")
      refute has_element?(view, chip)

      view |> element("button", "New assessment") |> render_click()

      view
      |> form("#intake-form", intake: %{pregnancy_weeks: "26", gestational_diabetes: "true"})
      |> render_submit()

      # Same LiveView, no remount (found by the workspace tutorials, 2026-12-12).
      assert has_element?(view, chip)
    end

    test "a typed target below the pregnancy need is warned about in words", %{
      conn: conn,
      client: client,
      record: record
    } do
      intake = Professionals.get_latest_intake(record.id)

      {:ok, _} =
        Professionals.update_intake(intake, %{
          pregnancy_weeks: 26,
          pre_pregnancy_weight_kg: 68.0,
          target_kcal: 1900
        })

      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")
      assert has_element?(view, "#pregnancy-target-warning", "below the energy need in pregnancy")
      # The breakdown shows with a target too.
      assert has_element?(view, "#pregnancy-energy", "+ 340")
    end

    test "ΔΚ finds gestational diabetes" do
      conditions = [
        %{
          id: 1,
          name: "Gestational Diabetes Mellitus",
          base_name: nil,
          icd10_code: "O24.4",
          synonyms: []
        }
      ]

      assert [%{id: 1}] = Mehungry.Health.ClinicalConditions.search(conditions, "ΔΚ")
    end
  end

  describe "the client says they're pregnant (9-A step 5)" do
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
          full_name: "Client 79"
        })

      {:ok, _} =
        Professionals.create_intake(%{
          professional_client_id: record.id,
          assessed_on: Date.utc_today(),
          height_m: 1.65,
          weight_kg: 70.0,
          sex: "female",
          age: 30,
          activity_level: "light",
          goal_type: "lose"
        })

      {:ok, choice} =
        Mehungry.Onboarding.create_question(%{
          scope: "client",
          professional_id: pro.id,
          prompt_en: "Are you pregnant or breastfeeding?",
          question_type: "single_choice",
          source_key: "pregnancy",
          options: [
            %{key: "no", label_en: "No"},
            %{key: "pregnant", label_en: "Pregnant"},
            %{key: "breastfeeding", label_en: "Breastfeeding"}
          ]
        })

      {:ok, weeks} =
        Mehungry.Onboarding.create_question(%{
          scope: "client",
          professional_id: pro.id,
          prompt_en: "If you are pregnant: how many weeks?",
          question_type: "value",
          value_kind: "number",
          source_key: "pregnancy_weeks"
        })

      Mehungry.Onboarding.upsert_answers(
        "professional_client",
        record.id,
        %{
          to_string(choice.id) => %{"selected_options" => ["pregnant"]},
          to_string(weeks.id) => %{"value_text" => "26"}
        },
        [choice, weeks]
      )

      %{conn: log_in_user(conn, pro), client: client, record: record}
    end

    test "with consent, the answer is a suggestion and puts the file in pregnancy mode", %{
      conn: conn,
      client: client,
      record: record
    } do
      # Without clinical-data consent nothing is read.
      {:ok, _} = Professionals.withdraw_clinical_consent(client.id)
      assert Professionals.reported_pregnancy(record.id) == nil

      {:ok, _} =
        Professionals.grant_clinical_consent(client.id, Professionals.clinical_consent_version())

      assert %{status: "pregnant", weeks: 26} = Professionals.reported_pregnancy(record.id)

      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")
      assert has_element?(view, "#reported-pregnancy", "pregnant, 26 weeks")
      assert has_element?(view, "#pregnancy-card")
      assert has_element?(view, "#pregnancy-goal-warning")

      # Fill in: the intake form opens on the Record tab with the weeks in it.
      view |> element("#fill-reported-pregnancy") |> render_click()
      assert_patch(view, ~p"/nutritionist/clients/#{client.id}?tab=record")
      assert has_element?(view, ~s(input[name="intake[pregnancy_weeks]"][value="26"]))
    end

    test "a dismissed answer is no longer suggested or used", %{
      conn: conn,
      client: client,
      record: record
    } do
      {:ok, _} =
        Professionals.grant_clinical_consent(client.id, Professionals.clinical_consent_version())

      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")
      view |> element("#dismiss-reported-pregnancy") |> render_click()

      refute has_element?(view, "#reported-pregnancy")
      refute has_element?(view, "#pregnancy-card")
      assert Professionals.reported_pregnancy(record.id) == nil
    end

    test "a fresh template carries the pregnancy questions" do
      :ok = Mehungry.Onboarding.seed_defaults()
      keys = "client_default" |> Mehungry.Onboarding.list_questions() |> Enum.map(& &1.source_key)
      assert "pregnancy" in keys
      assert "pregnancy_weeks" in keys
    end
  end

  describe "the bedtime snack for gestational diabetes (9-A step 7)" do
    test "a sixth meal type, planned only in the GDM phase" do
      alias Mehungry.History.MealType
      alias Mehungry.AI.Agents.MealPlanCore

      assert MealType.values() == ~w(breakfast morning_snack lunch afternoon_snack dinner)
      assert "bedtime_snack" in MealType.all()
      assert MealType.valid?("bedtime_snack")
      assert MealType.from_slot("Before Bed") == "bedtime_snack"
      assert MealType.with_bedtime(false) == MealType.values()

      assert "Before Bed" in MealPlanCore.slots_for_phase("gestational_diabetes")
      refute "Before Bed" in MealPlanCore.slots_for_phase(nil)
      assert Mehungry.Food.MealRoles.slot_roles("Before Bed") != []
    end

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
          full_name: "Eleni (ΔΚ)"
        })

      conn =
        conn
        |> log_in_user(pro)
        |> Phoenix.LiveViewTest.put_connect_params(%{"viewport" => %{"width" => 1280}})

      %{conn: conn, client: client, record: record}
    end

    test "the Plan grid has the row only on the GDM phase", %{
      conn: conn,
      client: client,
      record: record
    } do
      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}/plan")
      refute render(view) =~ "Before Bed"

      {:ok, _} = Professionals.set_dietary_phase(record, "gestational_diabetes")
      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}/plan")
      assert render(view) =~ "Before Bed"
    end

    test "a meal already in the slot shows without the phase", %{conn: conn, client: client} do
      {:ok, _} =
        History.create_user_meal(%{
          user_id: client.id,
          title: "Before Bed",
          meal_type: "bedtime_snack",
          # Today, not tomorrow: on a Sunday tomorrow is next week, off the grid.
          start_dt: NaiveDateTime.new!(Date.utc_today(), ~T[22:00:00]),
          free_food_user_meals: [%{name: "Yogurt", grams: 150.0, nutrients_per_100g: %{}}]
        })

      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}/plan")
      assert render(view) =~ "Before Bed"
    end
  end

  describe "pregnancy and GDM as one fact (10-C)" do
    test "ticking gestational diabetes on the intake links the condition" do
      pro = user_fixture()
      client = user_fixture()

      {:ok, record} =
        Professionals.create_client_record(%{
          professional_id: pro.id,
          user_id: client.id,
          full_name: "A"
        })

      gdm =
        Repo.insert!(%Mehungry.Health.Condition{
          name: "Gestational Diabetes Mellitus",
          icd10_code: "O24.4"
        })

      {:ok, _} =
        Professionals.create_intake(%{
          professional_client_id: record.id,
          assessed_on: Date.utc_today(),
          pregnancy_weeks: 26,
          gestational_diabetes: true
        })

      assert gdm.id in Enum.map(Professionals.list_client_conditions(record.id), & &1.id)
    end

    test "the IOM band is drawn when the readings share a date; no BMI card in pregnancy" do
      context = %{
        height_m: 1.65,
        pregnant: true,
        pregnancy: %{
          pregnancy_weeks: 26,
          assessed_on: ~D[2026-12-11],
          pre_pregnancy_weight_kg: 68.0,
          height_m: 1.65
        }
      }

      history = [
        %{date: ~D[2026-12-11], source: :intake, weight_kg: 78.5, bmi: 28.8},
        %{date: ~D[2026-12-11], source: :visit, weight_kg: 78.6, bmi: 28.8}
      ]

      svg =
        history
        |> MehungryWeb.MeasurementChart.chart_svg("weight_kg", context)
        |> Phoenix.HTML.safe_to_string()

      assert svg =~ ~s(<rect id="iom-band")
      refute Enum.any?(MehungryWeb.MeasurementChart.cards(history, context), &(&1.key == "bmi"))
    end

    test "the child's energy says which IOM equation" do
      assert Mehungry.Professionals.Paediatrics.eer_equation("female", 10, 25.0) == :overweight
    end
  end
end
