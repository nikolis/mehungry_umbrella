defmodule Mehungry.Professionals.AnthropometricsTest do
  use ExUnit.Case, async: true

  alias Mehungry.Professionals.Anthropometrics

  describe "bmi/2" do
    test "computes weight / height² rounded to 1dp" do
      assert Anthropometrics.bmi(1.70, 72.0) == 24.9
    end

    test "nil when an input is missing or non-positive" do
      assert Anthropometrics.bmi(nil, 72.0) == nil
      assert Anthropometrics.bmi(1.70, nil) == nil
      assert Anthropometrics.bmi(0.0, 72.0) == nil
    end
  end

  describe "bmr_kcal/4 (Mifflin–St Jeor)" do
    test "male: 10*kg + 6.25*cm − 5*age + 5" do
      # 800 + 1125 − 150 + 5 = 1780
      assert Anthropometrics.bmr_kcal("male", 30, 1.80, 80.0) == 1780
    end

    test "female: 10*kg + 6.25*cm − 5*age − 161" do
      # 720 + 1062.5 − 170 − 161 = 1451.5 → 1452
      assert Anthropometrics.bmr_kcal("female", 34, 1.70, 72.0) == 1452
    end

    test "nil when sex unknown or an input missing" do
      assert Anthropometrics.bmr_kcal("other", 30, 1.80, 80.0) == nil
      assert Anthropometrics.bmr_kcal("male", nil, 1.80, 80.0) == nil
      assert Anthropometrics.bmr_kcal("male", 30, nil, 80.0) == nil
    end
  end

  describe "tdee_kcal/2" do
    test "multiplies BMR by the activity factor for every level" do
      assert Anthropometrics.tdee_kcal(1780, "sedentary") == 2136
      assert Anthropometrics.tdee_kcal(1780, "light") == round(1780 * 1.375)
      assert Anthropometrics.tdee_kcal(1780, "moderate") == round(1780 * 1.55)
      assert Anthropometrics.tdee_kcal(1780, "active") == round(1780 * 1.725)
      assert Anthropometrics.tdee_kcal(1780, "very_active") == round(1780 * 1.9)
    end

    test "nil when BMR missing or activity level unknown" do
      assert Anthropometrics.tdee_kcal(nil, "moderate") == nil
      assert Anthropometrics.tdee_kcal(1780, "bogus") == nil
      assert Anthropometrics.tdee_kcal(1780, nil) == nil
    end
  end

  describe "bmi/2 rounds down (9-A follow-up)" do
    test "a BMI just under 25 stays healthy weight" do
      # 68 kg at 1.65 m = 24.98: shown 24.9, never "25,0 Overweight".
      assert Anthropometrics.bmi(1.65, 68.0) == 24.9
      assert Anthropometrics.bmi_class(Anthropometrics.bmi(1.65, 68.0)) == :normal
    end
  end

  describe "compute/1" do
    test "returns all three when inputs suffice (string or atom keys)" do
      assert Anthropometrics.compute(%{
               height_m: 1.80,
               weight_kg: 80.0,
               sex: "male",
               age: 30,
               activity_level: "sedentary"
             }) == %{bmi: 24.6, bmr_kcal: 1780, tdee_kcal: 2136}

      # string keys + string numbers (form params)
      assert Anthropometrics.compute(%{
               "height_m" => "1.80",
               "weight_kg" => "80",
               "sex" => "male",
               "age" => "30",
               "activity_level" => "sedentary"
             }) == %{bmi: 24.6, bmr_kcal: 1780, tdee_kcal: 2136}
    end

    test "omits keys it cannot compute" do
      # only height+weight → BMI only
      assert Anthropometrics.compute(%{height_m: 1.80, weight_kg: 80.0}) == %{bmi: 24.6}

      # BMR present but no activity → no TDEE
      assert Anthropometrics.compute(%{height_m: 1.80, weight_kg: 80.0, sex: "male", age: 30}) ==
               %{bmi: 24.6, bmr_kcal: 1780}

      assert Anthropometrics.compute(%{}) == %{}
    end
  end

  describe "current/3" do
    alias Mehungry.Professionals.{ClientIntake, ConsultationNote}

    @today ~D[2026-06-15]

    defp intake do
      %ClientIntake{
        assessed_on: ~D[2026-01-10],
        height_m: 1.70,
        sex: "female",
        age: 34,
        activity_level: "moderate",
        weight_kg: 89.0,
        bmi: Anthropometrics.bmi(1.70, 89.0),
        bmr_kcal: Anthropometrics.bmr_kcal("female", 34, 1.70, 89.0),
        tdee_kcal: 2500
      }
    end

    defp visit(date, weight, extra \\ []),
      do: struct(%ConsultationNote{visit_date: date, weight_kg: weight}, extra)

    test "nil intake stays nil" do
      assert Anthropometrics.current(nil, [visit(~D[2026-03-01], 80.0)], @today) == nil
    end

    test "without a later measured visit the intake is returned as recorded" do
      i = intake()
      assert Anthropometrics.current(i, [], @today) == i
      # Before the assessment, or with no weight: not newer figures.
      assert Anthropometrics.current(i, [visit(~D[2026-01-01], 70.0)], @today) == i
      assert Anthropometrics.current(i, [visit(~D[2026-03-01], nil)], @today) == i
    end

    test "the newest measured visit since the intake updates weight, BMI, BMR and TDEE" do
      current =
        Anthropometrics.current(
          intake(),
          [visit(~D[2026-02-01], 85.0), visit(~D[2026-03-01], 80.0)],
          @today
        )

      bmr = Anthropometrics.bmr_kcal("female", 34, 1.70, 80.0)
      assert current.weight_kg == 80.0
      assert current.bmi == Anthropometrics.bmi(1.70, 80.0)
      assert current.bmr_kcal == bmr
      assert current.tdee_kcal == Anthropometrics.tdee_kcal(bmr, "moderate")
      # The assessment itself is untouched.
      assert current.height_m == 1.70
      assert current.assessed_on == ~D[2026-01-10]
    end

    test "values the visit recorded win over derived ones" do
      current =
        Anthropometrics.current(
          intake(),
          [visit(~D[2026-03-01], 80.0, bmi: 27.0, bmr_kcal: 1500)],
          @today
        )

      assert current.bmi == 27.0
      assert current.bmr_kcal == 1500
      assert current.tdee_kcal == Anthropometrics.tdee_kcal(1500, "moderate")
    end

    test "a visit dated after today is ignored" do
      current =
        Anthropometrics.current(
          intake(),
          [visit(~D[2026-03-01], 80.0), visit(~D[2026-06-16], 60.0)],
          @today
        )

      assert current.weight_kg == 80.0
    end
  end
end
