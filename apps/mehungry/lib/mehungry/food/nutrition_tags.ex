defmodule Mehungry.Food.NutritionTags do
  @moduledoc """
  The nutrition hashtags a recipe **earns from its numbers**: `#high-protein`,
  `#high-fiber`, `#low-carb`. Deterministic, read from the stored
  `recipes.nutrients` tree — no AI.

  The rules are relative to the recipe's energy, so they don't depend on the
  cooked weight (which we don't know):

    * **high-protein** — protein supplies ≥ 20% of the energy (protein g × 4
      kcal). The EU "high protein" claim, Reg (EC) 1924/2006 Annex.
    * **high-fiber** — ≥ 3 g fibre per 100 kcal. The EU "high fibre" claim, same
      Annex.
    * **low-carb** — net carbohydrate (carbohydrate − fibre) is ≤ 20 g per
      serving **and** supplies < 26% of the energy. There is no legal definition;
      this is ours, chosen to match common "low-carb" guidance (< 130 g/day on a
      2000-kcal diet, split over meals).

  ## Gates — no tag unless the numbers can be trusted

    * the recipe's nutrient-data coverage (`recipes.nutrient_coverage`, written by
      `Recipes.put_nutrient_info/2`) is at or above
      `NutrientClaims.coverage_floor/0`, the same floor the nutrient badges use;
    * the recipe has energy and macros at all;
    * for `low-carb`, the servings count is known (`NutrientClaims.servings_known?/1`).

  ## Claims are earned, never taken on trust

  Like the diet tags (`Food.DietClassifier`), these titles are guarded: a
  `#high-protein` written in a description that the numbers don't support is
  unlinked and removed by `Recipes.ensure_recipe_hashtags/1` (`unearned_claims/2`).
  `#keto` is guarded and **never** earned — it is a stricter, medical-adjacent
  claim we don't assert. A recipe whose nutrients have never been computed
  (`nutrient_coverage` is nil) is left alone until they are.
  """

  alias Mehungry.Food.NutrientClaims
  alias Mehungry.NutrientUtils

  @high_protein_energy_share 0.20
  @high_fiber_g_per_100_kcal 3.0
  @low_carb_net_g_per_serving 20.0
  @low_carb_energy_share 0.26

  # Hashtag title (downcased) => the claim it makes.
  @claims %{
    "high-protein" => :high_protein,
    "highprotein" => :high_protein,
    "high_protein" => :high_protein,
    "protein-rich" => :high_protein,
    "high-fiber" => :high_fiber,
    "high-fibre" => :high_fiber,
    "highfiber" => :high_fiber,
    "highfibre" => :high_fiber,
    "low-carb" => :low_carb,
    "lowcarb" => :low_carb,
    "low_carb" => :low_carb,
    "keto" => :keto,
    "ketogenic" => :keto
  }

  @titles %{high_protein: "high-protein", high_fiber: "high-fiber", low_carb: "low-carb"}

  @doc """
  The nutrition hashtag titles the recipe earns, e.g. `["high-protein",
  "low-carb"]`, or `[]`. Reads `:nutrients`, `:nutrient_coverage`, `:servings`.
  """
  def for_recipe(recipe) do
    earned = earned(recipe)
    for {claim, title} <- @titles, MapSet.member?(earned, claim), do: title
  end

  @doc """
  The claim a hashtag title makes (`"High-Protein"` => `:high_protein`), or `nil`.
  """
  def claim(title) when is_binary(title), do: Map.get(@claims, String.downcase(title))
  def claim(_), do: nil

  @doc """
  The subset of `titles` making a nutrition claim the recipe has not earned.
  Returns `[]` for a recipe whose nutrients were never computed
  (`nutrient_coverage` nil) — unknown is not the same as contradicted.
  """
  def unearned_claims(recipe, titles) do
    if is_nil(Map.get(recipe, :nutrient_coverage)) do
      []
    else
      earned = earned(recipe)

      Enum.filter(titles, fn title ->
        case claim(title) do
          nil -> false
          claim -> not MapSet.member?(earned, claim)
        end
      end)
    end
  end

  defp earned(recipe) do
    coverage = Map.get(recipe, :nutrient_coverage)
    nutrients = Map.get(recipe, :nutrients)

    if is_number(coverage) and coverage >= NutrientClaims.coverage_floor() and
         is_map(nutrients) and map_size(nutrients) > 0 do
      nutrients |> NutrientUtils.macro_summary() |> earned_from(recipe)
    else
      MapSet.new()
    end
  end

  defp earned_from(%{energy_kcal: energy} = m, recipe) when is_number(energy) and energy > 0 do
    net_carbs = max(m.carbs_g - m.fiber_g, 0.0)

    low_carb? =
      NutrientClaims.servings_known?(recipe) and
        net_carbs / recipe.servings <= @low_carb_net_g_per_serving and
        net_carbs * 4 / energy < @low_carb_energy_share

    [
      {:high_protein, m.protein_g * 4 / energy >= @high_protein_energy_share},
      {:high_fiber, m.fiber_g / energy * 100 >= @high_fiber_g_per_100_kcal},
      {:low_carb, low_carb?}
    ]
    |> Enum.filter(&elem(&1, 1))
    |> Enum.map(&elem(&1, 0))
    |> MapSet.new()
  end

  defp earned_from(_macros, _recipe), do: MapSet.new()
end
