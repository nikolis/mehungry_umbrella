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

  # Two weeks after the due date the pregnancy is taken as over (9-A).
  @after_due_days 14

  @doc """
  Whether the file is in pregnancy mode (9-A): **any** sign of it — weeks, a
  trimester, a due date not yet past, gestational diabetes ticked, or a sign
  from elsewhere on the file (`pregnancy_signal`: a linked gestational-diabetes
  condition). Missing weeks are asked for, never taken as "not pregnant".
  A due date more than two weeks past ends it.
  """
  def pregnant?(intake, today \\ Date.utc_today())

  def pregnant?(nil, _today), do: false

  def pregnant?(intake, %Date{} = today) do
    due = Map.get(intake, :due_date)

    cond do
      match?(%Date{}, due) and Date.diff(today, due) > @after_due_days -> false
      match?(%{pregnancy_weeks: w} when is_integer(w) and w > 0, intake) -> true
      Map.get(intake, :pregnancy_trimester) in [1, 2, 3] -> true
      match?(%Date{}, due) -> true
      Map.get(intake, :gestational_diabetes) == true -> true
      Map.get(intake, :pregnancy_signal) not in [nil, ""] -> true
      true -> false
    end
  end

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

  # Without weeks, the due date dates it: 40 weeks at the due date.
  def current_weeks(%{due_date: %Date{} = due}, %Date{} = today) do
    weeks = 40 - div(Date.diff(due, today) + 6, 7)
    weeks |> max(1) |> min(42)
  end

  def current_weeks(_intake, _today), do: nil

  @doc """
  The week of pregnancy on any `date`, before or after the assessment (9-A: the
  weight chart's IOM band runs back over earlier readings). From the weeks at
  `assessed_on`, else from the due date (40 weeks on it). nil before week 1 or
  without either.
  """
  def weeks_at(intake, %Date{} = date) do
    weeks =
      case intake do
        %{pregnancy_weeks: w, assessed_on: %Date{} = on} when is_integer(w) and w > 0 ->
          w + div(Date.diff(date, on), 7)

        %{due_date: %Date{} = due} ->
          40 - div(Date.diff(due, date) + 6, 7)

        _ ->
          nil
      end

    if is_integer(weeks) and weeks >= 1, do: min(weeks, 42)
  end

  @doc """
  The IOM 2009 weight range on `date`: the weight before pregnancy plus the
  expected gain for that week, `{lo_kg, hi_kg}` — or nil without the weight
  before, the height or the week (9-A).
  """
  def gain_band(intake, %Date{} = date) do
    pre = Map.get(intake, :pre_pregnancy_weight_kg)
    h = Map.get(intake, :height_m)
    weeks = weeks_at(intake, date)

    with true <- is_number(pre) and is_number(h) and h > 0,
         weeks when is_integer(weeks) <- weeks,
         class when not is_nil(class) <- bmi_class(pre / (h * h)) do
      {lo, hi} = expected_gain(class, weeks)
      {Float.round(pre + lo, 1), Float.round(pre + hi, 1)}
    else
      _ -> nil
    end
  end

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
    if pregnant?(intake, today) do
      weeks = current_weeks(intake, today)
      trimester = if weeks, do: trimester(weeks), else: Map.get(intake, :pregnancy_trimester)
      pre = Map.get(intake, :pre_pregnancy_weight_kg)
      h = Map.get(intake, :height_m)

      pre_bmi =
        # Rounded down, not to nearest (9-A): 68 kg at 1.65 m is 24.98, normal
        # weight; rounding to 25.0 classed it overweight and gave it the
        # overweight gain range. Down keeps the shown value in its class.
        if is_number(pre) and is_number(h) and h > 0, do: Float.floor(pre / (h * h), 1)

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
        gdm?:
          Map.get(intake, :gestational_diabetes) == true or
            Map.get(intake, :pregnancy_signal) == "gdm_condition",
        breastfeeding?: Map.get(intake, :breastfeeding) == true,
        # What the nutritionist still has to fill in (9-A): asked, not guessed.
        missing:
          Enum.reject(
            [
              (is_nil(weeks) and is_nil(trimester)) && :weeks,
              not is_number(pre) && :pre_pregnancy_weight
            ],
            &(&1 in [nil, false])
          ),
        goal_lose?: Map.get(intake, :goal_type) == "lose"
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
      if pregnant?(intake, today) do
        weeks = current_weeks(intake, today)
        trimester = if weeks, do: trimester(weeks), else: Map.get(intake, :pregnancy_trimester)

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
