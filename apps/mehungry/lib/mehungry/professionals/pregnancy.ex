defmodule Mehungry.Professionals.Pregnancy do
  @moduledoc """
  The pregnancy record on an intake (worklist 8-G, decided 2026-12-10) and what
  follows from it. Pure: no Ecto.

    * **Where she is:** weeks at the assessment, carried forward by the days
      since (`current_weeks/2`); or only the trimester when weeks aren't known.
    * **Weight gain** against the **IOM 2009** recommendations for a singleton
      pregnancy by **pre-pregnancy BMI**: underweight (< 18.5) 12.5–18 kg in
      total, then 0.44–0.58 kg a week in the 2nd and 3rd trimesters; normal
      (18.5–24.9) 11.5–16 kg, 0.35–0.50; overweight (25–29.9) 7–11.5 kg,
      0.23–0.33; obese (≥ 30) 5–9 kg, 0.17–0.27. The expected gain at a week is
      0.5–2 kg spread over the first trimester (to week 13), then the weekly
      rates — so the range for "now" is what the curve says, not the total.
    * **No weight-loss range:** a pregnant client's plan range never comes from
      a "lose" goal (`CalorieBand`).
    * **Energy:** IOM 2005 additions to the non-pregnant estimate — +0 kcal in
      the 1st trimester, +340 in the 2nd, +452 in the 3rd; breastfeeding
      (0–6 months) +330.
    * **Gestational diabetes:** at least 175 g carbohydrate a day (ADA), spread
      over 3 meals and 2–3 snacks — the `gestational_diabetes` phase and its
      `carbs_g_min` limit carry it on the plan.
  """

  @first_trimester_weeks 13

  # {BMI class, total {lo, hi} kg, 2nd/3rd-trimester weekly {lo, hi} kg}
  @iom_2009 [
    {:underweight, {12.5, 18.0}, {0.44, 0.58}},
    {:normal, {11.5, 16.0}, {0.35, 0.50}},
    {:overweight, {7.0, 11.5}, {0.23, 0.33}},
    {:obese, {5.0, 9.0}, {0.17, 0.27}}
  ]

  @doc "Daily carbohydrate floor in gestational diabetes (ADA), grams."
  def gdm_carbs_g_min, do: 175

  @doc "Whether the intake records a pregnancy (weeks or trimester)."
  def pregnant?(%{pregnancy_weeks: w}) when is_integer(w) and w > 0, do: true
  def pregnant?(%{pregnancy_trimester: t}) when t in [1, 2, 3], do: true
  def pregnant?(_), do: false

  @doc """
  Weeks on `today`: the weeks recorded at `assessed_on` plus the whole weeks
  since (at most 42). nil without weeks.
  """
  def current_weeks(%{pregnancy_weeks: w} = intake, %Date{} = today)
      when is_integer(w) and w > 0 do
    since =
      case Map.get(intake, :assessed_on) do
        %Date{} = d -> max(div(Date.diff(today, d), 7), 0)
        _ -> 0
      end

    min(w + since, 42)
  end

  def current_weeks(_intake, _today), do: nil

  @doc "The trimester (1–3) for a week."
  def trimester(weeks) when is_integer(weeks) and weeks <= @first_trimester_weeks, do: 1
  def trimester(weeks) when is_integer(weeks) and weeks < 28, do: 2
  def trimester(weeks) when is_integer(weeks), do: 3

  @doc "Pre-pregnancy BMI class for IOM 2009 (`:underweight` … `:obese`)."
  def bmi_class(bmi) when is_number(bmi) and bmi < 18.5, do: :underweight
  def bmi_class(bmi) when is_number(bmi) and bmi < 25, do: :normal
  def bmi_class(bmi) when is_number(bmi) and bmi < 30, do: :overweight
  def bmi_class(bmi) when is_number(bmi), do: :obese
  def bmi_class(_), do: nil

  @doc """
  The IOM 2009 expected gain at `weeks` for a pre-pregnancy BMI class:
  `{lo_kg, hi_kg}`, rounded to 0.1.
  """
  def expected_gain(class, weeks) when is_integer(weeks) do
    {_, _total, {rate_lo, rate_hi}} = Enum.find(@iom_2009, &(elem(&1, 0) == class))

    {lo, hi} =
      if weeks <= @first_trimester_weeks do
        {0.5 * weeks / @first_trimester_weeks, 2.0 * weeks / @first_trimester_weeks}
      else
        extra = weeks - @first_trimester_weeks
        {0.5 + extra * rate_lo, 2.0 + extra * rate_hi}
      end

    {Float.round(lo, 1), Float.round(hi, 1)}
  end

  @doc "The IOM 2009 total gain range for a pre-pregnancy BMI class."
  def total_gain(class) do
    {_, total, _} = Enum.find(@iom_2009, &(elem(&1, 0) == class))
    total
  end

  @doc """
  The pregnancy picture on `today` from an intake (and the client's current
  weight `weight_kg`), or nil when no pregnancy is recorded:

      %{weeks, trimester, pre_bmi, bmi_class, gain_kg, expected: {lo, hi},
        total: {lo, hi}, gain_status: :below | :within | :above | nil,
        gdm?, breastfeeding?}

  Gain fields are nil without a pre-pregnancy weight, height or current weight.
  """
  def status(intake, weight_kg, %Date{} = today) do
    if pregnant?(intake) do
      weeks = current_weeks(intake, today)
      trimester = if weeks, do: trimester(weeks), else: intake.pregnancy_trimester
      pre = intake.pre_pregnancy_weight_kg
      h = intake.height_m

      pre_bmi =
        if is_number(pre) and is_number(h) and h > 0, do: Float.round(pre / (h * h), 1)

      class = bmi_class(pre_bmi)
      gain = if is_number(pre) and is_number(weight_kg), do: Float.round(weight_kg - pre, 1)
      expected = if class && weeks, do: expected_gain(class, weeks)

      %{
        weeks: weeks,
        trimester: trimester,
        pre_bmi: pre_bmi,
        bmi_class: class,
        gain_kg: gain,
        expected: expected,
        total: class && total_gain(class),
        gain_status: gain_status(gain, expected),
        gdm?: Map.get(intake, :gestational_diabetes) == true,
        breastfeeding?: Map.get(intake, :breastfeeding) == true
      }
    end
  end

  defp gain_status(gain, {lo, hi}) when is_number(gain) do
    cond do
      gain < lo -> :below
      gain > hi -> :above
      true -> :within
    end
  end

  defp gain_status(_gain, _expected), do: nil

  @doc """
  kcal a day added to the non-pregnant estimate (IOM 2005): by trimester
  (0 / 340 / 452), plus 330 while breastfeeding.
  """
  def extra_kcal(intake, %Date{} = today) do
    pregnancy =
      if pregnant?(intake) do
        weeks = current_weeks(intake, today)
        trimester = if weeks, do: trimester(weeks), else: intake.pregnancy_trimester

        case trimester do
          2 -> 340
          3 -> 452
          _ -> 0
        end
      else
        0
      end

    lactation = if Map.get(intake, :breastfeeding) == true, do: 330, else: 0
    pregnancy + lactation
  end
end
