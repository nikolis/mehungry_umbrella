defmodule Mehungry.Professionals.Paediatrics do
  @moduledoc """
  Children's numbers (worklist 8-F, decided 2026-12-10). Below 18 a client is
  not given adult figures:

    * **Growth:** BMI-for-age as a WHO z-score and category — the WHO Child
      Growth Standards 2006 for 2–5 years, the WHO Growth Reference 2007 for
      5–19 years (LMS tables in `priv/growth/who_bmi_for_age.json`, taken from
      WHO's own tables; see the file's `source`). Scores beyond ±3 use WHO's
      restricted method (the distance between SD2 and SD3 carries on), as WHO's
      own tables do.
    * **Energy:** the IOM 2005 Estimated Energy Requirement (by age, sex, size and
      activity, with the energy for growth), not adult BMR / TDEE.
    * **No automatic deficit:** a child's plan range comes only from a target the
      nutritionist typed (`CalorieBand`), and an AI draft needs one.
    * **Below 2 years** nothing is computed: the platform does not support
      infants (`stage/1` → `:unsupported`).

  Pure: no Ecto. Ages are whole years (the intake's `age`) unless a date of
  birth gives months.
  """

  @adult_age 18
  @min_age 2

  @lms_path Path.expand("../../../priv/growth/who_bmi_for_age.json", __DIR__)
  @external_resource @lms_path
  @lms @lms_path
       |> File.read!()
       |> Jason.decode!()
       |> Map.fetch!("lms")
       |> Map.new(fn {sex, months} ->
         {sex, Map.new(months, fn {m, [l, mm, s]} -> {String.to_integer(m), {l, mm, s}} end)}
       end)

  @doc "Paediatric rules apply below this age (years)."
  def adult_age, do: @adult_age

  @doc """
  `:adult` (18+), `:child` (2–17), `:unsupported` (under 2) or `:unknown` (no
  age). Under 2 nothing is computed.
  """
  def stage(age) when is_number(age) and age >= @adult_age, do: :adult
  def stage(age) when is_number(age) and age >= @min_age, do: :child
  def stage(age) when is_number(age) and age >= 0, do: :unsupported
  def stage(_), do: :unknown

  @doc "Whether paediatric rules apply (under 18, any age known)."
  def paediatric?(age), do: stage(age) in [:child, :unsupported]

  @doc """
  Age in completed months on `on`: from `date_of_birth` when known, else the
  whole-year `age` × 12 (the start of that year of age). nil without either.
  """
  def age_months(%Date{} = dob, %Date{} = on, _age) do
    months = (on.year - dob.year) * 12 + (on.month - dob.month)
    if on.day < dob.day, do: months - 1, else: months
  end

  def age_months(_dob, _on, age) when is_integer(age) and age >= 0, do: age * 12
  def age_months(_dob, _on, _age), do: nil

  @doc """
  A client's growth picture on `on` from an intake-like map (`age`, `sex`,
  `bmi`) and their `date_of_birth` (or nil): `%{stage:, months:, bmi_for_age:}`
  — `bmi_for_age` only for a child (see `bmi_for_age/3`). nil intake → nil.
  """
  def growth(nil, _dob, _on), do: nil

  def growth(intake, dob, %Date{} = on) do
    age = Map.get(intake, :age)
    stage = stage(age)
    months = if stage in [:child, :unsupported], do: age_months(dob, on, age)

    %{
      stage: stage,
      months: months,
      bmi_for_age:
        if(stage == :child,
          do: bmi_for_age(Map.get(intake, :sex), months, exact_bmi(intake))
        )
    }
  end

  # The z-score is read from the exact BMI where weight and height are known:
  # the stored one is rounded down for the adult classes (9-A follow-up).
  defp exact_bmi(intake) do
    w = Map.get(intake, :weight_kg)
    h = Map.get(intake, :height_m)

    if is_number(w) and is_number(h) and h > 0,
      do: w / (h * h),
      else: Map.get(intake, :bmi)
  end

  @doc """
  BMI-for-age: `%{z:, category:, reference:}` for a child of `sex`
  ("male" / "female") at `months` (24–228), or nil.

  Categories (WHO): 5–19 years — `:severe_thinness` (z < −3), `:thinness`
  (< −2), `:normal`, `:overweight` (> +1), `:obesity` (> +2); 2–5 years —
  `:severe_thinness`, `:thinness`, `:normal`, `:risk_of_overweight` (> +1),
  `:overweight` (> +2), `:obesity` (> +3). `reference`: `:who_2006` | `:who_2007`.
  """
  def bmi_for_age(sex, months, bmi)
      when sex in ["male", "female"] and is_integer(months) and is_number(bmi) and bmi > 0 do
    case get_in(@lms, [sex, months]) do
      nil ->
        nil

      lms ->
        z = z_score(bmi, lms)
        under_5? = months <= 60

        %{
          # (+ 0.0: a median child reads 0.0, not -0.0)
          z: Float.round(z, 2) + 0.0,
          category: category(z, under_5?),
          reference: if(under_5?, do: :who_2006, else: :who_2007)
        }
    end
  end

  def bmi_for_age(_sex, _months, _bmi), do: nil

  # LMS z-score; beyond ±3, WHO's restricted method.
  defp z_score(x, {l, m, s}) do
    z = (:math.pow(x / m, l) - 1) / (l * s)

    cond do
      z > 3 ->
        sd3 = at_z(3, l, m, s)
        3 + (x - sd3) / (sd3 - at_z(2, l, m, s))

      z < -3 ->
        sd3 = at_z(-3, l, m, s)
        -3 - (sd3 - x) / (at_z(-2, l, m, s) - sd3)

      true ->
        z
    end
  end

  defp at_z(z, l, m, s), do: m * :math.pow(1 + l * s * z, 1 / l)

  defp category(z, _) when z < -3, do: :severe_thinness
  defp category(z, _) when z < -2, do: :thinness
  defp category(z, false) when z > 2, do: :obesity
  defp category(z, false) when z > 1, do: :overweight
  defp category(z, true) when z > 3, do: :obesity
  defp category(z, true) when z > 2, do: :overweight
  defp category(z, true) when z > 1, do: :risk_of_overweight
  defp category(_z, _), do: :normal

  # IOM 2005 physical-activity coefficients for 3–18 years, by the app's activity
  # levels mapped onto IOM's PAL bands (sedentary < 1.4, low active 1.4–1.59,
  # active 1.6–1.89, very active ≥ 1.9) through each level's factor:
  # sedentary 1.2 and light 1.375 → sedentary; moderate 1.55 → low active;
  # active 1.725 → active; very active 1.9 → very active.
  @pa %{
    "male" => %{
      "sedentary" => 1.0,
      "light" => 1.0,
      "moderate" => 1.13,
      "active" => 1.26,
      "very_active" => 1.42
    },
    "female" => %{
      "sedentary" => 1.0,
      "light" => 1.0,
      "moderate" => 1.16,
      "active" => 1.31,
      "very_active" => 1.56
    }
  }

  @doc """
  Estimated Energy Requirement (kcal/day), IOM 2005, for a child of 2–17 years,
  rounded; nil outside that age or without sex / height / weight (and, from 3
  years, an activity level).

    * 2 years (24–35 months): `89 × kg − 100 + 20`
    * boys 3–8: `88.5 − 61.9 × age + PA × (26.7 × kg + 903 × m) + 20`
    * girls 3–8: `135.3 − 30.8 × age + PA × (10.0 × kg + 934 × m) + 20`
    * 9–17: the same, with 25 kcal for growth instead of 20.
  """
  def eer_kcal(sex, age, height_m, weight_kg, activity_level)

  def eer_kcal(sex, 2, _height_m, weight_kg, _activity)
      when sex in ["male", "female"] and is_number(weight_kg) and weight_kg > 0,
      do: round(89 * weight_kg - 100 + 20)

  def eer_kcal(sex, age, height_m, weight_kg, activity)
      when sex in ["male", "female"] and is_number(age) and age >= 3 and age < @adult_age and
             is_number(height_m) and height_m > 0 and is_number(weight_kg) and weight_kg > 0 do
    case get_in(@pa, [sex, activity]) do
      nil ->
        nil

      pa ->
        growth = if age < 9, do: 20, else: 25

        base =
          case sex do
            "male" -> 88.5 - 61.9 * age + pa * (26.7 * weight_kg + 903 * height_m)
            "female" -> 135.3 - 30.8 * age + pa * (10.0 * weight_kg + 934 * height_m)
          end

        round(base + growth)
    end
  end

  def eer_kcal(_, _, _, _, _), do: nil

  # IOM 2005 physical-activity coefficients for the overweight equations.
  @pa_overweight %{
    "male" => %{
      "sedentary" => 1.0,
      "light" => 1.0,
      "moderate" => 1.12,
      "active" => 1.24,
      "very_active" => 1.45
    },
    "female" => %{
      "sedentary" => 1.0,
      "light" => 1.0,
      "moderate" => 1.18,
      "active" => 1.35,
      "very_active" => 1.60
    }
  }

  @doc """
  Which IOM 2005 equation applies to a child (10-C): `:overweight` when
  BMI-for-age is above +1 z (WHO overweight; IOM's ≥ 85th percentile), else
  `:normal`. Age in whole years stands in for months here.
  """
  def eer_equation(sex, age, bmi) when is_number(age) and age >= 3 and age < @adult_age do
    case bmi_for_age(sex, trunc(age) * 12 + 6, bmi) do
      %{z: z} when z > 1 -> :overweight
      _ -> :normal
    end
  end

  def eer_equation(_sex, _age, _bmi), do: :normal

  @doc """
  Energy for weight maintenance in an overweight child of 3–18 (IOM 2005,
  10-C), rounded; nil without sex / height / weight / activity:

    * boys: `114 − 50.9 × age + PA × (19.5 × kg + 1161.4 × m)`
    * girls: `389 − 41.2 × age + PA × (15.0 × kg + 701.6 × m)`
  """
  def eer_overweight_kcal(sex, age, height_m, weight_kg, activity)
      when sex in ["male", "female"] and is_number(age) and age >= 3 and age < @adult_age and
             is_number(height_m) and height_m > 0 and is_number(weight_kg) and weight_kg > 0 do
    case get_in(@pa_overweight, [sex, activity]) do
      nil ->
        nil

      pa ->
        case sex do
          "male" -> round(114 - 50.9 * age + pa * (19.5 * weight_kg + 1161.4 * height_m))
          "female" -> round(389 - 41.2 * age + pa * (15.0 * weight_kg + 701.6 * height_m))
        end
    end
  end

  def eer_overweight_kcal(_, _, _, _, _), do: nil
end
