defmodule Mehungry.Professionals.DayMicronutrients do
  @moduledoc """
  A day's vitamins and minerals on the nutritionist's Plan, each against the
  client's daily reference (`Food.MicronutrientReference`: EFSA, else the EU
  NRV, none for children).

  Totals come from the calendar's own nutrient pipeline, the way the renal
  "Daily limits" row counts them (`NutrientLimits.meal_items/3`): a recipe's
  stored nutrients scaled to what is eaten, a food's own tree. **Missing data
  is never read as 0** — a food without a value for a nutrient is listed by
  name, and the total is a lower bound ("≥").

  Statuses, per nutrient:

    * `:no_data` — no food of the day has a value;
    * `:no_reference` — a child (amounts only);
    * `:over_upper` — above the EFSA upper limit (certain even with gaps);
    * `:met` — at or above the reference;
    * `:not_enough_data` — under 70% with more than a fifth of the foods
      lacking a value, so the shortfall may be the data's;
    * `:low` — under 70%; `:near` — 70–99%;
    * sodium (a limit, not a target): `:over_limit` / `:limit_ok`.
  """

  alias Mehungry.Food.MicronutrientReference, as: Reference
  alias Mehungry.Professionals
  alias Mehungry.Professionals.{NutrientLimits, Pregnancy}

  @low_pct 70
  @max_missing_share 0.2

  @doc """
  The reference for `client_id` as `professional_id` sees them: sex, age,
  pregnancy and breastfeeding from the current intake, thiamin/niacin on the
  client's calorie aim.
  """
  def reference_for_client(professional_id, client_id) do
    record = Professionals.get_client_record_by_user(professional_id, client_id)
    intake = record && Professionals.get_current_intake(record.id)

    Reference.for_person(%{
      sex: intake && intake.sex,
      age: intake && intake.age,
      pregnant?: Pregnancy.pregnant?(intake),
      breastfeeding?: (intake && intake.breastfeeding) == true,
      kcal: Professionals.client_calorie_target(professional_id, client_id)
    })
  end

  @doc """
  `%{date => day}` for meals grouped by date (calendar meals from
  `History.format_user_meals/2`, or a draft's `PlanDrafts.day_meals/1`). A
  day is `%{rows, low_count, foods}`; a row is
  `%{key, label, unit, group, amount, missing, missing_foods, reference,
  upper, pct, status}`. Dates without food are left out.
  """
  def days(meals_by_date, reference) do
    meals = meals_by_date |> Map.values() |> List.flatten()

    recipe_ids =
      for m <- meals,
          r <- Map.get(m, :recipe_user_meals, []),
          id = Map.get(r, :recipe_id),
          uniq: true,
          do: id

    gaps = NutrientLimits.recipes_missing(recipe_ids, Reference.tracked())

    meals_by_date
    |> Enum.map(fn {date, day_meals} ->
      items = Enum.flat_map(day_meals, &NutrientLimits.meal_items(&1, gaps, Reference.tracked()))
      {date, items}
    end)
    |> Enum.reject(fn {_date, items} -> items == [] end)
    |> Map.new(fn {date, items} -> {date, day(items, reference)} end)
  end

  @doc "Groups calendar meals (`start_dt`) by date, for `days/2`."
  def by_date(meals), do: Enum.group_by(meals, &NaiveDateTime.to_date(&1.start_dt))

  defp day(items, reference) do
    rows =
      for {key, label, unit, group} <- Reference.nutrients() do
        values = Enum.map(items, &{&1.title, Map.get(&1.amounts, key)})
        missing_foods = for {title, nil} <- values, do: title || "?"
        known = for {_title, v} when is_number(v) <- values, do: v
        ref = reference.values[key]
        amount = if known == [], do: nil, else: Enum.sum(known) * 1.0

        pct =
          if (is_number(amount) and ref) && ref.amount > 0,
            do: round(amount / ref.amount * 100)

        row = %{
          key: key,
          label: label,
          unit: unit,
          group: group,
          amount: amount,
          missing: length(missing_foods),
          missing_foods: Enum.uniq(missing_foods),
          reference: ref && ref.amount,
          upper: ref && ref.upper,
          pct: pct
        }

        Map.put(row, :status, status(row, length(items), reference.source))
      end

    %{rows: rows, low_count: Enum.count(rows, &(&1.status == :low)), foods: length(items)}
  end

  defp status(%{amount: nil}, _foods, _source), do: :no_data
  defp status(_row, _foods, :none), do: :no_reference
  defp status(%{reference: nil}, _foods, _source), do: :no_reference

  defp status(%{group: :limit, amount: amount, reference: limit}, _foods, _source),
    do: if(amount > limit, do: :over_limit, else: :limit_ok)

  defp status(%{amount: amount, upper: upper}, _foods, _source)
       when is_number(upper) and amount > upper,
       do: :over_upper

  defp status(%{pct: pct}, _foods, _source) when pct >= 100, do: :met

  defp status(%{pct: pct, missing: missing}, foods, _source) when pct < @low_pct do
    if foods > 0 and missing / foods > @max_missing_share, do: :not_enough_data, else: :low
  end

  defp status(_row, _foods, _source), do: :near
end
