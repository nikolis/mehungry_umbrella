defmodule Mehungry.Professionals.MacroTargets do
  @moduledoc """
  The macro split a nutritionist sets for a client (outside review C-8): protein,
  carbohydrate and fat as **% of energy**, stored on the intake beside
  `target_kcal` (`target_protein_pct` / `target_carbs_pct` / `target_fat_pct`,
  all three or none, summing to 100).

  Grams are never stored: they are worked out at the aim of the client's calorie
  range (`CalorieBand`), so they follow the range when the goal, the trimester
  or the TDEE moves. Pure functions over plain maps.

  These are **targets** — what the nutritionist aims a day at. The protein range
  and carbohydrate floor in `ProfessionalClient.nutrient_limits`
  (`NutrientLimits`) are **limits** and stay separate.
  """

  alias Mehungry.Food.MacroAdapter

  @keys [:protein, :carbs, :fat]
  # A day's macro reads "on target" within this share of the target grams.
  @tolerance 0.10

  @doc "The macro keys, in display order."
  def keys, do: @keys

  @doc """
  The split on an intake (or any map with the three `target_*_pct` keys):
  `%{protein_pct:, carbs_pct:, fat_pct:}`, or nil unless all three are set.
  """
  def split(%{target_protein_pct: p, target_carbs_pct: c, target_fat_pct: f})
      when is_integer(p) and is_integer(c) and is_integer(f),
      do: %{protein_pct: p, carbs_pct: c, fat_pct: f}

  def split(_), do: nil

  @doc """
  The day's targets for a `split` at the aim of `band` (a `CalorieBand` map or
  nil): `%{protein: %{pct:, g:}, carbs: %{pct:, g:}, fat: %{pct:, g:}, kcal:}`.
  Grams are whole numbers (4/4/9 kcal per gram); without a range to aim at
  `g` and `kcal` are nil. Nil when there is no split.
  """
  def daily(nil, _band), do: nil

  def daily(%{protein_pct: p, carbs_pct: c, fat_pct: f} = split, band) do
    grams =
      case band do
        %{aim: aim} when is_number(aim) and aim > 0 ->
          MacroAdapter.target_macros(Map.put(split, :kcal, aim))

        _ ->
          nil
      end

    %{
      protein: %{pct: p, g: grams && round(grams.protein_g)},
      carbs: %{pct: c, g: grams && round(grams.carbs_g)},
      fat: %{pct: f, g: grams && round(grams.fat_g)},
      kcal: grams && grams.kcal
    }
  end

  @doc """
  A planned day's macros (`%{protein_g:, carbs_g:, fat_g:}`) against the day's
  targets from `daily/2`: `[%{key:, amount_g:, target_g:, state: :under | :ok |
  :over}]` in the order protein, carbohydrate, fat. `:ok` is within ±10% of the
  target grams. `[]` when there are no targets in grams or no day.
  """
  def status(%{} = day, %{protein: %{g: pg}, carbs: %{g: cg}, fat: %{g: fg}})
      when is_integer(pg) and is_integer(cg) and is_integer(fg) do
    for {key, field, target} <- [
          {:protein, :protein_g, pg},
          {:carbs, :carbs_g, cg},
          {:fat, :fat_g, fg}
        ] do
      amount = amount(Map.get(day, field))
      %{key: key, amount_g: amount, target_g: target, state: state(amount, target)}
    end
  end

  def status(_day, _daily), do: []

  defp amount(n) when is_number(n), do: round(n)
  defp amount(_), do: 0

  defp state(amount, target) do
    cond do
      amount > target * (1 + @tolerance) -> :over
      amount < target * (1 - @tolerance) -> :under
      true -> :ok
    end
  end
end
