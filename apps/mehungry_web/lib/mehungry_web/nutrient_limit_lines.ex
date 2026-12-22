defmodule MehungryWeb.NutrientLimitLines do
  @moduledoc """
  A day's protein / sodium / potassium / phosphorus against the client's limits
  (worklist 8-G), worded once for the Plan and the printed plan:
  "Na ≥ 1,9 / 2,3 g (2 without data)". A total with foods missing data is a
  lower bound ("≥"), never a complete number; a day over a limit is flagged.
  """
  use Gettext, backend: MehungryWeb.Gettext

  alias Mehungry.Professionals.NutrientLimits

  @doc """
  `%{date => [%{text, over?, missing}]}` for `client_id`'s week from `monday`,
  or `%{}` when the file has no limits. `limits` is the file's
  `nutrient_limits`, `weight_kg` the weight protein per kg is counted on.
  `opts` go to `NutrientLimits.week_totals/4` (`:planned_by`).
  """
  def week(client_id, %Date{} = monday, limits, weight_kg, opts \\ []) do
    if NutrientLimits.active?(limits),
      do:
        lines(
          NutrientLimits.week_totals(client_id, monday, NutrientLimits.nutrients(), opts),
          limits,
          weight_kg
        ),
      else: %{}
  end

  @doc """
  `week/4` over the week's meals already formatted (`History.format_user_meals/3`),
  for a page that has them in hand.
  """
  def week_for_meals(meals, %Date{} = monday, limits, weight_kg) do
    if NutrientLimits.active?(limits),
      do: lines(NutrientLimits.week_totals_for_meals(meals, monday), limits, weight_kg),
      else: %{}
  end

  defp lines(week_totals, limits, weight_kg) do
    daily = NutrientLimits.daily(limits, weight_kg)

    Map.new(week_totals, fn {date, totals} ->
      lines =
        if Enum.all?(totals, fn {_k, t} -> t.amount == 0 and t.missing == 0 end),
          do: [],
          else: Enum.map(NutrientLimits.status(totals, daily), &line(&1, weight_kg))

      {date, lines}
    end)
  end

  @doc "The weight protein per kg is counted on: adjusted, else current."
  def weight(nil), do: nil
  def weight(intake), do: intake.adjusted_weight_kg || intake.weight_kg

  defp line(%{key: :carbs, amount: g, missing: missing, limit: {:min, min}, over?: over?}, _w) do
    text =
      gettext("Carbs %{bound}%{g} g / at least %{min} g",
        bound: bound(missing),
        g: round(g),
        min: MehungryWeb.NumFmt.num(min)
      )

    %{text: text <> missing_note(missing), over?: over?, missing: missing}
  end

  defp line(%{key: :protein, amount: g, missing: missing, limit: {lo, hi}, over?: over?}, weight) do
    per_kg = if is_number(weight) and weight > 0, do: g / weight

    text =
      case per_kg do
        nil ->
          gettext("Protein %{bound}%{g} g / %{lo}–%{hi} g",
            bound: bound(missing),
            g: round(g),
            lo: lo,
            hi: hi
          )

        p ->
          gettext("Protein %{bound}%{g} g (%{per_kg} g/kg) / %{lo}–%{hi} g",
            bound: bound(missing),
            g: round(g),
            per_kg: MehungryWeb.NumFmt.num(Float.round(p, 2)),
            lo: lo,
            hi: hi
          )
      end

    %{text: text <> missing_note(missing), over?: over?, missing: missing}
  end

  defp line(%{key: key, amount: mg, missing: missing, limit: limit, over?: over?}, _weight) do
    text =
      "#{symbol(key)} #{bound(missing)}#{grams(mg)} / #{grams(limit)} g" <> missing_note(missing)

    %{text: text, over?: over?, missing: missing}
  end

  defp symbol(:sodium), do: "Na"
  defp symbol(:potassium), do: "K"
  defp symbol(:phosphorus), do: "P"

  defp grams(mg), do: MehungryWeb.NumFmt.num(Float.round(mg / 1000, 1))

  defp bound(0), do: ""
  defp bound(_), do: "≥ "

  defp missing_note(0), do: ""

  defp missing_note(n),
    do: " " <> ngettext("(1 food without data)", "(%{count} foods without data)", n)
end
