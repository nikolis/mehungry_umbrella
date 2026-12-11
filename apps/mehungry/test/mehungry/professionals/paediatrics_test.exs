defmodule Mehungry.Professionals.PaediatricsTest do
  @moduledoc """
  Worklist 8-F: children get WHO BMI-for-age and the IOM 2005 EER, never adult
  numbers or a computed deficit. Reference values are WHO's own (the SD columns
  of the tables the LMS data was taken from).
  """
  use ExUnit.Case, async: true

  alias Mehungry.Professionals.{Anthropometrics, CalorieBand, Paediatrics}

  describe "BMI-for-age" do
    test "WHO 2007: the SD lines of WHO's table give their z-scores" do
      # Boys, 120 months: SD0 16.443, SD2 21.4, SD4neg 11.815, SD4 30.746.
      assert %{z: z0, category: :normal, reference: :who_2007} =
               Paediatrics.bmi_for_age("male", 120, 16.443)

      assert_in_delta z0, 0.0, 0.01
      assert_in_delta Paediatrics.bmi_for_age("male", 120, 21.4).z, 2.0, 0.01
      # Beyond ±3, WHO's restricted method reproduces their SD4 / SD4neg.
      assert_in_delta Paediatrics.bmi_for_age("male", 120, 30.746).z, 4.0, 0.01
      assert_in_delta Paediatrics.bmi_for_age("male", 120, 11.815).z, -4.0, 0.01
      # Girls, 96 months: SD2 20.561.
      assert_in_delta Paediatrics.bmi_for_age("female", 96, 20.561).z, 2.0, 0.01
    end

    test "the 10-year-old from the review (140 cm, 45 kg) is obese, not 'normal weight'" do
      bmi = Anthropometrics.bmi(1.40, 45)
      assert %{z: z, category: :obesity} = Paediatrics.bmi_for_age("male", 120, bmi)
      assert_in_delta z, 2.4, 0.05
    end

    test "WHO 2006 under 5, with its own categories" do
      # Boys, 36 months: SD2 18.354, SD1 16.903.
      assert %{reference: :who_2006, category: :overweight} =
               Paediatrics.bmi_for_age("male", 36, 18.4)

      assert %{category: :risk_of_overweight} = Paediatrics.bmi_for_age("male", 36, 17.5)
    end

    test "nothing outside 2–19 years or without sex" do
      assert Paediatrics.bmi_for_age("male", 20, 16.0) == nil
      assert Paediatrics.bmi_for_age("male", 229, 22.0) == nil
      assert Paediatrics.bmi_for_age(nil, 120, 22.0) == nil
    end
  end

  test "age in months: from the date of birth, else the whole years" do
    assert Paediatrics.age_months(~D[2016-06-15], ~D[2026-12-11], 10) == 125
    assert Paediatrics.age_months(~D[2016-12-12], ~D[2026-12-11], 9) == 119
    assert Paediatrics.age_months(nil, ~D[2026-12-11], 10) == 120
  end

  test "stages" do
    assert Paediatrics.stage(18) == :adult
    assert Paediatrics.stage(10) == :child
    assert Paediatrics.stage(1) == :unsupported
    assert Paediatrics.stage(nil) == :unknown
  end

  describe "IOM 2005 EER" do
    test "a 10-year-old boy, moderately active" do
      # 88.5 − 61.9×10 + 1.13 × (26.7×45 + 903×1.40) + 25
      assert Paediatrics.eer_kcal("male", 10, 1.40, 45, "moderate") == 2281
      # The same boy is obese for his age (10-C): IOM's overweight equation,
      # weight maintenance, is what the file uses.
      assert Paediatrics.eer_equation("male", 10, 45 / (1.40 * 1.40)) == :overweight
      assert Paediatrics.eer_overweight_kcal("male", 10, 1.40, 45, "moderate") == 2409
      assert Paediatrics.eer_equation("male", 10, 17.0) == :normal
    end

    test "girls 3–8 add 20 kcal for growth" do
      # 135.3 − 30.8×6 + 1.0 × (10×20 + 934×1.15) + 20
      assert Paediatrics.eer_kcal("female", 6, 1.15, 20, "sedentary") == 1245
    end

    test "2 years: 89 × kg − 100 + 20" do
      assert Paediatrics.eer_kcal("female", 2, 0.88, 12, nil) == 988
    end

    test "nil for adults, infants or without an activity level" do
      assert Paediatrics.eer_kcal("male", 18, 1.8, 70, "moderate") == nil
      assert Paediatrics.eer_kcal("male", 1, 0.75, 10, "moderate") == nil
      assert Paediatrics.eer_kcal("male", 10, 1.4, 45, nil) == nil
    end
  end

  describe "the rest of the platform reads them" do
    test "a child gets EER and no adult BMR; under 2, nothing" do
      child =
        Anthropometrics.compute(%{
          height_m: 1.40,
          weight_kg: 45,
          sex: "male",
          age: 10,
          activity_level: "moderate"
        })

      # 45 / 1.4² = 22.96, stored rounded down (the z-score reads the exact value).
      assert child == %{bmi: 22.9, tdee_kcal: 2409}

      assert Anthropometrics.compute(%{height_m: 0.75, weight_kg: 10, sex: "male", age: 1}) ==
               %{}
    end

    test "a stored adult BMR / TDEE on a child's intake is re-derived" do
      intake = %{
        age: 10,
        sex: "male",
        height_m: 1.40,
        weight_kg: 45.0,
        activity_level: "moderate",
        bmi: 23.0,
        bmr_kcal: 1280,
        tdee_kcal: 1984,
        assessed_on: ~D[2026-12-01]
      }

      assert %{bmr_kcal: nil, tdee_kcal: 2409} =
               Anthropometrics.current(intake, [], ~D[2026-12-11])
    end

    test "a child's plan range comes only from a typed target" do
      assert CalorieBand.band(%{age: 10, tdee_kcal: 2281, goal_type: "lose"}) == nil
      assert CalorieBand.band(%{age: 10, tdee_kcal: 2281}, 1500) == nil

      assert %{aim: 1900, basis: :prescribed} =
               CalorieBand.band(%{age: 10, tdee_kcal: 2281, target_kcal: 1900})

      # Adults are unchanged.
      assert %{basis: :goal_lose} =
               CalorieBand.band(%{age: 40, tdee_kcal: 2000, goal_type: "lose"})
    end
  end
end
