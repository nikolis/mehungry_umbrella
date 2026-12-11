defmodule Mehungry.Professionals.Anthropometrics do
  @moduledoc """
  Pure anthropometric / energy-expenditure calculator for a `ClientIntake`.

  No Ecto, no side effects — just the formulas a nutritionist applies at every
  intake, plus the `<select>` vocabularies that drive them (so the forms and the
  math share one source of truth):

    * **BMI** = `weight_kg / height_m²`
    * **BMR** (basal metabolic rate) via Mifflin–St Jeor
    * **TDEE** (total daily energy expenditure) = `BMR × activity factor`

  Every function returns `nil` when its inputs are missing or out of range, so
  callers can fill only what they can compute.
  """

  alias Mehungry.Professionals.Paediatrics

  @sexes [{"male", "Male"}, {"female", "Female"}]

  # {value, label, activity factor}
  @activity_levels [
    {"sedentary", "Sedentary (little/no exercise)", 1.2},
    {"light", "Lightly active (1–3 days/wk)", 1.375},
    {"moderate", "Moderately active (3–5 days/wk)", 1.55},
    {"active", "Active (6–7 days/wk)", 1.725},
    {"very_active", "Very active (hard exercise/physical job)", 1.9}
  ]

  @doc "Allowed `sex` values with display labels, for the picker and validation."
  def sexes, do: @sexes

  @doc "Allowed `activity_level` values with labels + factors, for the picker and validation."
  def activity_levels, do: @activity_levels

  @doc "Valid `sex` string values."
  def sex_values, do: Enum.map(@sexes, &elem(&1, 0))

  @doc "Valid `activity_level` string values."
  def activity_values, do: Enum.map(@activity_levels, &elem(&1, 0))

  @doc "Display label for a stored `activity_level` value (`nil` → `nil`)."
  def activity_label(level) do
    Enum.find_value(@activity_levels, fn {value, label, _f} ->
      if value == level, do: label
    end)
  end

  @doc "Display label for a stored `sex` value (`nil` → `nil`)."
  def sex_label(sex) do
    Enum.find_value(@sexes, fn {value, label} -> if value == sex, do: label end)
  end

  # The plausible human range BMI/BMR are computed for (5-A). Outside it the
  # input is a typo or a wrong unit (165 typed as metres), so no figure is
  # derived rather than an absurd one.
  @height_m_range {0.5, 2.5}
  @weight_kg_range {2.0, 400.0}

  @doc "Lowest height (m) accepted as a real measurement."
  def min_height_m, do: elem(@height_m_range, 0)
  @doc "Highest height (m) accepted as a real measurement."
  def max_height_m, do: elem(@height_m_range, 1)
  @doc "Lowest weight (kg) accepted as a real measurement."
  def min_weight_kg, do: elem(@weight_kg_range, 0)
  @doc "Highest weight (kg) accepted as a real measurement."
  def max_weight_kg, do: elem(@weight_kg_range, 1)

  @doc """
  The error for a weight outside the plausible range (7-I): it states the range
  instead of "enter the weight in kg", which reads wrong when the value was in kg.
  """
  def weight_range_message, do: "outside the plausible range (2–400 kg)"

  @doc "Whether `kg` is a plausible body weight (the same range the forms enforce)."
  def plausible_weight?(kg) when is_number(kg),
    do: kg >= min_weight_kg() and kg <= max_weight_kg()

  def plausible_weight?(_), do: false

  defp plausible?(height_m, weight_kg) do
    {hmin, hmax} = @height_m_range
    {wmin, wmax} = @weight_kg_range
    height_m >= hmin and height_m <= hmax and weight_kg >= wmin and weight_kg <= wmax
  end

  @doc """
  Body Mass Index from height (m) and weight (kg), rounded **down** to 1 dp,
  so the value shown stays in its WHO class: 24.96 is 24.9, healthy weight —
  rounding to nearest made it "25,0 Overweight" (9-A follow-up). `nil` if
  either input is missing or outside the plausible human range.
  """
  def bmi(height_m, weight_kg)
      when is_number(height_m) and is_number(weight_kg) and height_m > 0 and weight_kg > 0 do
    if plausible?(height_m, weight_kg),
      do: Float.floor(weight_kg / (height_m * height_m), 1),
      else: nil
  end

  def bmi(_, _), do: nil

  @doc """
  The WHO adult BMI class: `:underweight` (< 18.5), `:normal` (18.5–24.9),
  `:overweight` (25–29.9), `:obese_1` (30–34.9), `:obese_2` (35–39.9),
  `:obese_3` (≥ 40); nil without a BMI.
  """
  def bmi_class(bmi) when is_number(bmi) do
    cond do
      bmi < 18.5 -> :underweight
      bmi < 25 -> :normal
      bmi < 30 -> :overweight
      bmi < 35 -> :obese_1
      bmi < 40 -> :obese_2
      true -> :obese_3
    end
  end

  def bmi_class(_), do: nil

  @doc """
  Waist-to-hip ratio (waist ÷ hip circumference, both cm), to two decimals; nil
  unless both are measured. Hip is the visit's `glutes_cm` (P2-06).
  """
  def waist_hip_ratio(waist, hip)
      when is_number(waist) and is_number(hip) and hip > 0,
      do: Float.round(waist / hip, 2)

  def waist_hip_ratio(_waist, _hip), do: nil

  @doc """
  Basal metabolic rate (kcal/day) via Mifflin–St Jeor, rounded to a whole kcal.

      10 * kg + 6.25 * cm − 5 * age + (5 for male | −161 for female)

  `nil` unless sex is `"male"`/`"female"`, age is positive and height/weight are
  in the plausible human range.
  """
  def bmr_kcal(sex, age, height_m, weight_kg)
      when sex in ["male", "female"] and is_number(age) and is_number(height_m) and
             is_number(weight_kg) and age > 0 and height_m > 0 and weight_kg > 0 do
    if plausible?(height_m, weight_kg) do
      base = 10 * weight_kg + 6.25 * (height_m * 100) - 5 * age
      adjusted = base + sex_offset(sex)
      round(adjusted)
    end
  end

  def bmr_kcal(_, _, _, _), do: nil

  @doc """
  Total daily energy expenditure (kcal/day) = `bmr × activity factor`, rounded.
  `nil` if `bmr` is missing or the activity level is unknown.
  """
  def tdee_kcal(bmr, activity_level) when is_number(bmr) do
    case activity_factor(activity_level) do
      nil -> nil
      factor -> round(bmr * factor)
    end
  end

  def tdee_kcal(_, _), do: nil

  @doc """
  Derive `%{bmi:, bmr_kcal:, tdee_kcal:}` from an input map, including **only**
  the keys it could actually compute. Accepts string or atom keys for
  `height_m`, `weight_kg`, `sex`, `age`, `activity_level`.

  A child (2–17, 8-F) gets no adult BMR: `tdee_kcal` holds the IOM 2005
  Estimated Energy Requirement (`Paediatrics.eer_kcal/5`) and BMI is read as
  BMI-for-age by the caller. Under 2 nothing is computed.
  """
  def compute(attrs) when is_map(attrs) do
    height_m = numeric(fetch(attrs, :height_m))
    weight_kg = numeric(fetch(attrs, :weight_kg))
    sex = fetch(attrs, :sex)
    age = numeric(fetch(attrs, :age))
    activity = fetch(attrs, :activity_level)

    figures =
      case Paediatrics.stage(age) do
        :unsupported ->
          %{}

        :child ->
          # An overweight child gets IOM's weight-maintenance equation (10-C),
          # not the normal-weight one with energy for growth.
          exact =
            if is_number(height_m) and is_number(weight_kg) and height_m > 0,
              do: weight_kg / (height_m * height_m)

          tdee =
            case Paediatrics.eer_equation(sex, age, exact) do
              :overweight ->
                Paediatrics.eer_overweight_kcal(sex, trunc(age), height_m, weight_kg, activity)

              :normal ->
                Paediatrics.eer_kcal(sex, trunc(age), height_m, weight_kg, activity)
            end

          %{bmi: bmi(height_m, weight_kg), tdee_kcal: tdee}

        _adult_or_unknown ->
          bmr = bmr_kcal(sex, age, height_m, weight_kg)
          %{bmi: bmi(height_m, weight_kg), bmr_kcal: bmr, tdee_kcal: tdee_kcal(bmr, activity)}
      end

    figures
    |> Enum.reject(fn {_k, v} -> is_nil(v) end)
    |> Map.new()
  end

  @doc """
  The client's **current** body figures: `intake` (a `ClientIntake`, or `nil`)
  with `weight_kg` / `bmi` / `bmr_kcal` / `tdee_kcal` brought up to date from
  the newest visit that measured weight on or after the intake's `assessed_on`.

  The intake is the assessment; later visits re-weigh the client. Without this,
  the client file showed the intake's BMI next to the newest visit's weight
  (BMI 30.7 on the card, 28.2 on the trend). Height, sex, age and activity
  level still come from the intake; a value the visit recorded (`bmi`,
  `bmr_kcal`) wins over one derived here. TDEE is re-derived from the new BMR
  and the intake's activity level, falling back to the intake's own TDEE.

  Visits dated after `today` are ignored — a measurement logged ahead of an
  upcoming appointment must not read as the latest. `nil` intake → `nil`.
  """
  def current(nil, _visits, _today), do: nil

  def current(%{age: age} = intake, visits, %Date{} = today)
      when is_integer(age) and age < 18 do
    # A child's figures are always re-derived (8-F): any adult BMR / TDEE an
    # older intake stored is dropped, and energy follows the newest weight.
    visit = latest_measured_visit(visits, Map.get(intake, :assessed_on), today)
    weight = (visit && visit.weight_kg) || intake.weight_kg

    derived =
      compute(%{
        height_m: intake.height_m,
        weight_kg: weight,
        sex: intake.sex,
        age: age,
        activity_level: intake.activity_level
      })

    %{
      intake
      | weight_kg: weight,
        bmi: derived[:bmi],
        bmr_kcal: nil,
        tdee_kcal: derived[:tdee_kcal]
    }
  end

  def current(intake, visits, %Date{} = today) do
    case latest_measured_visit(visits, Map.get(intake, :assessed_on), today) do
      nil ->
        intake

      visit ->
        derived =
          compute(%{
            height_m: intake.height_m,
            weight_kg: visit.weight_kg,
            sex: intake.sex,
            age: intake.age
          })

        bmr = Map.get(visit, :bmr_kcal) || derived[:bmr_kcal] || intake.bmr_kcal

        %{
          intake
          | weight_kg: visit.weight_kg,
            bmi: Map.get(visit, :bmi) || derived[:bmi] || intake.bmi,
            bmr_kcal: bmr,
            tdee_kcal: tdee_kcal(bmr, intake.activity_level) || intake.tdee_kcal
        }
    end
  end

  defp latest_measured_visit(visits, since, today) do
    visits
    |> Enum.filter(fn v ->
      is_number(v.weight_kg) and match?(%Date{}, v.visit_date) and
        Date.compare(v.visit_date, today) != :gt and
        (is_nil(since) or Date.compare(v.visit_date, since) != :lt)
    end)
    # Two visits on one date (10-D): the later one — by visit number, then by
    # when it was saved — whatever order the list came in. The Overview read
    # the list newest-first and the Plan oldest-first, and took different visits.
    |> Enum.max_by(&visit_order/1, fn -> nil end)
  end

  defp visit_order(v) do
    {Date.to_gregorian_days(v.visit_date), Map.get(v, :visit_number) || 0,
     case Map.get(v, :inserted_at) do
       %NaiveDateTime{} = at -> NaiveDateTime.to_gregorian_seconds(at) |> elem(0)
       _ -> 0
     end}
  end

  defp sex_offset("male"), do: 5
  defp sex_offset("female"), do: -161

  defp activity_factor(level) do
    Enum.find_value(@activity_levels, fn {value, _label, factor} ->
      if value == level, do: factor
    end)
  end

  defp fetch(attrs, key) do
    Map.get(attrs, key) || Map.get(attrs, to_string(key))
  end

  # Accepts numbers or parseable strings (form params arrive as strings); blank/garbage → nil.
  defp numeric(n) when is_number(n), do: n

  defp numeric(s) when is_binary(s) do
    case Float.parse(String.trim(s)) do
      {f, _} -> f
      :error -> nil
    end
  end

  defp numeric(_), do: nil
end
