defmodule Mehungry.Food.MacroAdapter do
  @moduledoc """
  Adapts a recipe to a person's macro target by changing the quantities of the
  ingredients that carry its protein, carbohydrate and fat.

  The target is **kcal per serving plus a protein / carbs / fat split in % of
  energy** (`%{kcal: 600, protein_pct: 40, carbs_pct: 30, fat_pct: 30}`). It is
  turned into grams per serving (protein and carbs 4 kcal/g, fat 9 kcal/g) and
  multiplied by the recipe's servings — servings never change.

  ## How the quantities are found

  The nutrient pipeline is linear in each ingredient's grams, so each
  ingredient's contribution to kcal / protein / carbs / fat at its current
  quantity is computed once (through the same `NutrientCalculation` code that
  writes `recipes.nutrients`), and the adapter solves for one scale factor per
  ingredient:

    * **Adjustable** ingredients are the macro drivers: at least
      5 g in the recipe, with nutrient data, and supplying at least 10% of
      the recipe's protein, carbs or fat. Spices, salt, herbs, a squeeze of
      lemon and ingredients without data keep their quantity.
    * Each factor stays within 0.25×–3× of the original.
    * The objective is a weighted least-squares fit of the relative error on
      kcal (weighted double), protein, carbs and fat, plus a small pull towards
      the original quantities, so the smallest change that hits the target wins
      and the answer is unique. It is solved by cyclic coordinate descent
      (exact one-dimensional steps, clamped to the bounds) — deterministic,
      no AI, no external solver.

  Quantities are then rounded to something a cook can measure, and the
  adapted macros are **recomputed from the rounded quantities** through the
  real pipeline, so the preview equals what a saved copy stores.

  `fit` tells how close the result is (every macro within 5% → `:exact`,
  within 15% → `:close`, otherwise `:partial` — e.g. a recipe with no protein
  source cannot become high-protein). See
  `docs/features/recipe_macro_adapter.md`.
  """

  import Ecto.Query, only: [from: 2]

  alias Mehungry.Food.{NutrientCalculation, Recipe, RecipeIngredient, Recipes}
  alias Mehungry.NutrientUtils
  alias Mehungry.Repo

  @min_factor 0.25
  @max_factor 3.0
  @min_adjustable_grams 5.0
  @min_driver_share 0.10
  @regularization 1.0e-4
  @max_sweeps 1000
  @tolerance 1.0e-9

  @macros [:kcal, :protein_g, :carbs_g, :fat_g]
  @weights %{kcal: 2.0, protein_g: 1.0, carbs_g: 1.0, fat_g: 1.0}
  # Per-serving floors for the relative error, so a 0% macro target does not
  # divide by zero and a tiny target is not judged on fractions of a gram.
  @floors %{kcal: 50.0, protein_g: 5.0, carbs_g: 5.0, fat_g: 3.0}

  @min_kcal 50
  @max_kcal 5000

  @type target :: %{kcal: number, protein_pct: number, carbs_pct: number, fat_pct: number}
  @type macros :: %{kcal: integer, protein_g: float, carbs_g: float, fat_g: float}

  @doc "The split prefilled when a recipe has no macros to start from (as `BlueprintMeal`)."
  def default_split, do: %{protein_pct: 30, carbs_pct: 40, fat_pct: 30}

  def min_factor, do: @min_factor
  def max_factor, do: @max_factor

  # ═════════════════════════════════════════════════════════════════════════
  # Target
  # ═════════════════════════════════════════════════════════════════════════

  @doc """
  Validates a target from form or JSON params (string or atom keys, numbers or
  numeric strings). kcal must be #{@min_kcal}–#{@max_kcal}; the three
  percentages 0–100 and summing to 100 (±1).
  """
  @spec parse_target(map) :: {:ok, target} | {:error, :invalid_target}
  def parse_target(params) when is_map(params) do
    with {:ok, kcal} <- number_param(params, :kcal),
         {:ok, p} <- number_param(params, :protein_pct),
         {:ok, c} <- number_param(params, :carbs_pct),
         {:ok, f} <- number_param(params, :fat_pct),
         true <- kcal >= @min_kcal and kcal <= @max_kcal,
         true <- Enum.all?([p, c, f], &(&1 >= 0 and &1 <= 100)),
         true <- abs(p + c + f - 100) <= 1 do
      {:ok, %{kcal: kcal, protein_pct: p, carbs_pct: c, fat_pct: f}}
    else
      _ -> {:error, :invalid_target}
    end
  end

  def parse_target(_), do: {:error, :invalid_target}

  defp number_param(params, key) do
    value = Map.get(params, key, Map.get(params, Atom.to_string(key)))

    case value do
      n when is_number(n) ->
        {:ok, n * 1.0}

      s when is_binary(s) ->
        case Float.parse(String.trim(s)) do
          {n, ""} -> {:ok, n}
          _ -> :error
        end

      _ ->
        :error
    end
  end

  @doc "A target's grams per serving: `%{kcal, protein_g, carbs_g, fat_g}`."
  @spec target_macros(target) :: macros
  def target_macros(%{kcal: kcal, protein_pct: p, carbs_pct: c, fat_pct: f}) do
    %{
      kcal: round(kcal),
      protein_g: Float.round(kcal * p / 100 / 4, 1),
      carbs_g: Float.round(kcal * c / 100 / 4, 1),
      fat_g: Float.round(kcal * f / 100 / 9, 1)
    }
  end

  # A standard five-meal split of the day's energy; an unsorted meal gets a third.
  @meal_shares %{
    "breakfast" => 0.25,
    "morning_snack" => 0.10,
    "lunch" => 0.30,
    "afternoon_snack" => 0.10,
    "dinner" => 0.25
  }

  @doc """
  The kcal one meal should carry out of a `daily` target, by meal type
  (breakfast 25%, snacks 10% each, lunch 30%, dinner 25%; unknown → a third),
  rounded to 10 kcal. Nil when there is no daily target.
  """
  def meal_kcal(daily, meal_type) when is_number(daily) and daily > 0 do
    share = Map.get(@meal_shares, meal_type, 1 / 3)
    round(daily * share / 10) * 10
  end

  def meal_kcal(_daily, _meal_type), do: nil

  @doc """
  The kcal per serving that makes a meal hit `meal_kcal` when `portions`
  servings of the recipe are eaten (the adapter's target is per serving),
  rounded to the kcal (shown as "450 ÷ 2 = 225", so it must divide exactly). Nil without a meal target; one serving when `portions`
  is missing or not positive. Nil too when that is below the adapter's minimum
  (50 kcal).
  """
  def per_serving_kcal(meal_kcal, portions) when is_number(meal_kcal) do
    portions = if is_number(portions) and portions > 0, do: portions, else: 1

    # Below what the adapter accepts there is no usable target (a 120 kcal
    # snack eaten as 3 portions): nil, so the shortcut isn't offered.
    case round(meal_kcal / portions) do
      kcal when kcal < @min_kcal -> nil
      kcal -> kcal
    end
  end

  def per_serving_kcal(_meal_kcal, _portions), do: nil

  @doc """
  A recipe's kcal and protein / carbs / fat (g, 1 decimal) per serving, from its
  stored `nutrients` — the adapter's "Original" column, also shown in the meal
  dialog's recipe picker so the two always agree. Zeros without nutrients.
  """
  def per_serving_macros(%{nutrients: nutrients, servings: servings}) do
    per_serving(nutrients || %{}, max(servings || 1, 1))
  end

  @doc """
  The target that describes a recipe as it is — its kcal per serving and its
  energy split — used to prefill the adapter's inputs. Falls back to
  `default_split/0` (and 500 kcal) when the recipe has no macros.
  """
  def suggested_target(%Recipe{} = recipe) do
    macros = per_serving_macros(recipe)
    split_energy = macros.protein_g * 4 + macros.carbs_g * 4 + macros.fat_g * 9

    if macros.kcal > 0 and split_energy > 0 do
      p = round(macros.protein_g * 4 / split_energy * 100)
      f = round(macros.fat_g * 9 / split_energy * 100)
      # Rounding can push protein + fat to 101% on a no-carb recipe: take the
      # extra point off fat so carbs is never negative and the split is 100.
      c = max(100 - p - f, 0)
      kcal = macros.kcal |> max(@min_kcal) |> min(@max_kcal)
      %{kcal: kcal, protein_pct: p, carbs_pct: c, fat_pct: 100 - p - c}
    else
      Map.put(default_split(), :kcal, 500)
    end
  end

  # ═════════════════════════════════════════════════════════════════════════
  # Adapt
  # ═════════════════════════════════════════════════════════════════════════

  @doc """
  Computes the adapted quantities for `recipe` (a `%Recipe{}` or an id) and a
  target (raw params, validated by `parse_target/1`). Read-only.

  Returns

      {:ok, %{recipe_id, servings, target, target_macros,
              original: macros, adapted: macros,
              ingredients: [%{recipe_ingredient_id, ingredient_id, name, unit,
                              measurement_unit_id, ingredient_portion_id,
                              component_name, old_quantity, new_quantity,
                              factor, old_grams_per_serving,
                              new_grams_per_serving, adjustable, changed}],
              fit: :exact | :close | :partial,
              notes: [:bounded_by_limits | :low_nutrient_coverage],
              nutrients: adapted_nutrient_tree}}

  or `{:error, :invalid_target | :no_nutrient_data | :no_adjustable_ingredients}`.
  """
  def adapt_recipe(recipe_or_id, target_params, opts \\ [])

  def adapt_recipe(id, target_params, opts) when is_integer(id) or is_binary(id) do
    case Repo.get(Recipe, id) do
      nil -> {:error, :not_found}
      recipe -> adapt_recipe(recipe, target_params, opts)
    end
  end

  def adapt_recipe(%Recipe{} = recipe, target_params, _opts) do
    with {:ok, target} <- parse_target(target_params) do
      recipe = load(recipe)
      servings = max(recipe.servings || 1, 1)
      rows = build_rows(recipe)

      cond do
        rows == [] or Enum.all?(rows, &(&1.nutrients == [])) ->
          {:error, :no_nutrient_data}

        not Enum.any?(rows, & &1.adjustable) ->
          {:error, :no_adjustable_ingredients}

        true ->
          {:ok, adapt(recipe, rows, target, servings)}
      end
    end
  end

  defp adapt(recipe, rows, target, servings) do
    target_macros = target_macros(target)
    whole_target = Map.new(@macros, &{&1, Map.fetch!(target_macros, &1) * servings * 1.0})
    denoms = Map.new(@macros, &{&1, max(whole_target[&1], @floors[&1] * servings)})

    factors = solve(rows, whole_target, denoms)

    adapted_rows =
      rows
      |> Enum.zip(factors)
      |> Enum.map(fn {row, factor} -> apply_factor(row, factor) end)

    original_tree = NutrientCalculation.nutrient_tree(Enum.map(rows, & &1.nutrients))
    adapted_tree = NutrientCalculation.nutrient_tree(Enum.map(adapted_rows, & &1.new_nutrients))
    adapted = per_serving(adapted_tree, servings)

    %{
      recipe_id: recipe.id,
      servings: servings,
      target: target,
      target_macros: target_macros,
      original: per_serving(original_tree, servings),
      adapted: adapted,
      ingredients: Enum.map(adapted_rows, &ingredient_view(&1, servings)),
      fit: fit(adapted, target_macros),
      notes: notes(rows, factors),
      nutrients: adapted_tree
    }
  end

  defp load(recipe) do
    Repo.preload(
      recipe,
      [
        recipe_ingredients:
          from(ri in RecipeIngredient,
            order_by: ri.id,
            preload: [:ingredient, :measurement_unit, :ingredient_portion]
          )
      ],
      force: true
    )
  end

  # One row per recipe ingredient: its grams, its scaled nutrient list and its
  # contribution to each macro at the current quantity (the linear coefficient).
  defp build_rows(%Recipe{recipe_ingredients: ris}) do
    ris = Enum.filter(ris, &(is_number(&1.quantity) and &1.ingredient_id))

    if ris == [] do
      []
    else
      structured =
        ris
        |> Enum.map(fn ri ->
          %{
            ingredient_id: ri.ingredient_id,
            measurement_unit_id: ri.measurement_unit_id,
            ingredient_portion_id: ri.ingredient_portion_id,
            quantity: ri.quantity
          }
        end)
        |> NutrientCalculation.map_ingredients_to_structured_form()

      rows =
        Enum.zip_with(ris, structured, fn ri, entry ->
          %{
            ri: ri,
            ingredient: entry.ingredient,
            quantity: ri.quantity * 1.0,
            grams: entry.gram_weight * 1.0,
            nutrients: entry.nutrients,
            contrib: contribution(entry.nutrients)
          }
        end)

      totals = sum_contrib(rows)
      Enum.map(rows, &Map.put(&1, :adjustable, adjustable?(&1, totals)))
    end
  end

  defp contribution([]), do: Map.new(@macros, &{&1, 0.0})

  defp contribution(nutrients) do
    summary = [nutrients] |> NutrientCalculation.nutrient_tree() |> NutrientUtils.macro_summary()

    %{
      kcal: summary.energy_kcal * 1.0,
      protein_g: summary.protein_g * 1.0,
      carbs_g: summary.carbs_g * 1.0,
      fat_g: summary.fat_g * 1.0
    }
  end

  defp sum_contrib(rows) do
    Map.new(@macros, fn m -> {m, rows |> Enum.map(& &1.contrib[m]) |> Enum.sum()} end)
  end

  # A macro driver: enough of it to matter, with data, and supplying a real
  # share of at least one of protein / carbs / fat.
  defp adjustable?(row, totals) do
    row.quantity > 0 and row.grams >= @min_adjustable_grams and row.nutrients != [] and
      Enum.any?([:protein_g, :carbs_g, :fat_g], fn m ->
        totals[m] > 0 and row.contrib[m] / totals[m] >= @min_driver_share
      end)
  end

  # ── Solver ────────────────────────────────────────────────────────────────
  #
  # minimise Σ_m w_m ((T_m(s) − t_m) / d_m)² + λ Σ_i (s_i − 1)²
  # where T_m(s) = Σ_i a_mi s_i (fixed rows keep s_i = 1),
  # subject to s_i ∈ [min_factor, max_factor] for the adjustable rows.
  #
  # The objective is a convex quadratic, so cyclic coordinate descent with the
  # exact 1-D minimiser (clamped to the box) converges to the global optimum.

  defp solve(rows, targets, denoms) do
    factors = Enum.map(rows, fn _ -> 1.0 end)
    totals = sum_contrib(rows)
    sweep(rows, factors, totals, targets, denoms, 0)
  end

  defp sweep(_rows, factors, _totals, _targets, _denoms, @max_sweeps), do: factors

  defp sweep(rows, factors, totals, targets, denoms, n) do
    {factors, {totals, max_delta}} =
      rows
      |> Enum.zip(factors)
      |> Enum.map_reduce({totals, 0.0}, fn
        {%{adjustable: false}, s}, acc ->
          {s, acc}

        {row, s}, {totals, max_delta} ->
          {g, h} =
            Enum.reduce(@macros, {2 * @regularization * (s - 1), 2 * @regularization}, fn m,
                                                                                          {g, h} ->
              a = row.contrib[m]
              k = 2 * @weights[m] / (denoms[m] * denoms[m])
              {g + k * (totals[m] - targets[m]) * a, h + k * a * a}
            end)

          new_s = (s - g / h) |> max(@min_factor) |> min(@max_factor)
          delta = new_s - s
          totals = Map.new(totals, fn {m, t} -> {m, t + row.contrib[m] * delta} end)
          {new_s, {totals, max(max_delta, abs(delta))}}
      end)

    if max_delta < @tolerance,
      do: factors,
      else: sweep(rows, factors, totals, targets, denoms, n + 1)
  end

  # ── Rounding + recompute ──────────────────────────────────────────────────

  defp apply_factor(%{adjustable: false} = row, _factor) do
    Map.merge(row, %{new_quantity: row.quantity, new_nutrients: row.nutrients})
  end

  defp apply_factor(row, factor) do
    new_quantity = round_quantity(row.quantity * factor, row.ri)

    new_nutrients =
      if new_quantity == row.quantity,
        do: row.nutrients,
        else:
          NutrientCalculation.build_nutrient_list(
            row.ingredient,
            row.grams * new_quantity / row.quantity
          )

    Map.merge(row, %{new_quantity: new_quantity, new_nutrients: new_nutrients})
  end

  @doc """
  Rounds an adapted quantity to something a cook can measure: steps of 5 from
  20 up (grams, ml), whole numbers from 5, quarters below that — and halves for
  a counted portion with no unit ("1 medium banana"). Never rounds to zero.
  """
  def round_quantity(q, %{measurement_unit_id: nil, ingredient_portion_id: pid})
      when not is_nil(pid),
      do: step_round(q, 0.5)

  def round_quantity(q, _ri) when q >= 20, do: step_round(q, 5.0)
  def round_quantity(q, _ri) when q >= 5, do: step_round(q, 1.0)
  def round_quantity(q, _ri), do: step_round(q, 0.25)

  defp step_round(q, step), do: max(Float.round(q / step) * step, step)

  defp per_serving(tree, servings) do
    summary = NutrientUtils.macro_summary(tree)

    %{
      kcal: round(summary.energy_kcal / servings),
      protein_g: Float.round(summary.protein_g / servings, 1),
      carbs_g: Float.round(summary.carbs_g / servings, 1),
      fat_g: Float.round(summary.fat_g / servings, 1)
    }
  end

  defp fit(adapted, target) do
    worst =
      @macros
      |> Enum.map(fn m -> abs(adapted[m] - target[m]) / max(target[m], @floors[m]) end)
      |> Enum.max()

    cond do
      worst <= 0.05 -> :exact
      worst <= 0.15 -> :close
      true -> :partial
    end
  end

  defp notes(rows, factors) do
    bounded? =
      rows
      |> Enum.zip(factors)
      |> Enum.any?(fn {row, s} ->
        row.adjustable and (abs(s - @min_factor) < 1.0e-6 or abs(s - @max_factor) < 1.0e-6)
      end)

    structured = Enum.map(rows, &%{gram_weight: &1.grams, nutrients: &1.nutrients})
    low_coverage? = NutrientCalculation.nutrient_data_coverage(structured) < 0.8

    Enum.reject(
      [bounded? && :bounded_by_limits, low_coverage? && :low_nutrient_coverage],
      &(&1 == false)
    )
  end

  defp ingredient_view(row, servings) do
    ri = row.ri

    %{
      recipe_ingredient_id: ri.id,
      ingredient_id: ri.ingredient_id,
      name: ri.ingredient && ri.ingredient.name,
      unit: RecipeIngredient.unit_label(ri),
      measurement_unit_id: ri.measurement_unit_id,
      ingredient_portion_id: ri.ingredient_portion_id,
      component_name: ri.component_name,
      ingredient_allias: ri.ingredient_allias,
      old_quantity: row.quantity,
      new_quantity: row.new_quantity,
      factor: Float.round(scale(row), 2),
      # Grams one serving holds, before and after (nil without a gram weight):
      # the quantities above are for the whole recipe, a nutritionist reads grams.
      old_grams_per_serving: grams_per_serving(row.grams, servings),
      new_grams_per_serving: grams_per_serving(row.grams * scale(row), servings),
      adjustable: row.adjustable,
      changed: row.new_quantity != row.quantity
    }
  end

  # How much an ingredient changed. A quantity of 0 ("salt to taste") never
  # changes (it is not adjustable) — and dividing by it crashed the adapter.
  defp scale(%{quantity: q, new_quantity: nq}) when is_number(q) and q > 0, do: nq / q
  defp scale(_row), do: 1.0

  defp grams_per_serving(grams, servings) when is_number(grams) and grams > 0,
    do: round(grams / servings)

  defp grams_per_serving(_grams, _servings), do: nil

  # ═════════════════════════════════════════════════════════════════════════
  # Save as a copy
  # ═════════════════════════════════════════════════════════════════════════

  @doc """
  Saves the adapted recipe as a **private copy owned by `user_id`**. The
  adaptation is recomputed from `target_params` (it is deterministic, so it is
  the same one the preview showed); the original recipe is never changed.

  The copy keeps the title (suffixed "(adapted)"), steps, photo, times,
  cuisine, servings and any licence/source credit, points back at the
  original through `adapted_from_recipe_id`, and goes through
  `Recipes.create_recipe/1` like any other recipe.

  Options:
    * `meal_only: true` — the copy exists only for one calendar meal (a
      nutritionist adapting a client's meal): it is left out of every recipe
      list (`Recipes.listable/1`) and stays visible to the owner's nutritionist.

  Returns `{:ok, copy, adaptation}` or `{:error, reason | changeset}`.
  """
  def save_adapted_copy(recipe_or_id, target_params, user_id, opts \\ []) do
    with {:ok, adaptation} <- adapt_recipe(recipe_or_id, target_params, opts),
         recipe = Repo.get!(Recipe, adaptation.recipe_id),
         {:ok, copy} <- create_copy(recipe, adaptation, user_id, opts) do
      {:ok, copy, adaptation}
    end
  end

  # `adapted_from_recipe_id` and `meal_only` are set here, server-side only
  # (never cast from params: a forged "adapted from" would show another
  # person's private recipe title), together with the copy in one transaction.
  defp create_copy(recipe, adaptation, user_id, opts) do
    Repo.transaction(fn ->
      # A meal-only copy is hidden from every list, so it skips the AI work a new
      # recipe gets; a copy saved to the person's recipes is a normal recipe of
      # theirs (searchable, planner-usable, translated).
      case Recipes.create_recipe(copy_attrs(recipe, adaptation, user_id),
             derived_copy: Keyword.get(opts, :meal_only, false)
           ) do
        {:ok, copy} ->
          copy
          |> Ecto.Changeset.change(
            adapted_from_recipe_id: recipe.id,
            meal_only: Keyword.get(opts, :meal_only, false)
          )
          |> Repo.update!()

        {:error, reason} ->
          Repo.rollback(reason)
      end
    end)
  end

  defp copy_attrs(recipe, adaptation, user_id) do
    %{
      "title" => copy_title(recipe.title, user_id),
      "user_id" => user_id,
      "private" => true,
      "language_name" => recipe.language_name || "En",
      "author" => recipe.author,
      "cousine" => recipe.cousine,
      "description" => recipe.description,
      "servings" => recipe.servings,
      "difficulty" => recipe.difficulty,
      "image_url" => recipe.image_url,
      "detail_image_url" => recipe.detail_image_url,
      "original_url" => recipe.original_url,
      "license" => recipe.license,
      "preperation_time_lower_limit" => recipe.preperation_time_lower_limit || 0,
      "preperation_time_upper_limit" => recipe.preperation_time_upper_limit,
      "cooking_time_lower_limit" => recipe.cooking_time_lower_limit || 0,
      "cooking_time_upper_limit" => recipe.cooking_time_upper_limit,
      "nutrients" => adaptation.nutrients,
      "steps" =>
        Enum.map(recipe.steps || [], fn step ->
          %{"title" => step.title, "description" => step.description, "index" => step.index}
        end),
      "recipe_ingredients" =>
        Enum.map(adaptation.ingredients, fn i ->
          %{
            "ingredient_id" => i.ingredient_id,
            "measurement_unit_id" => i.measurement_unit_id,
            "ingredient_portion_id" => i.ingredient_portion_id,
            "quantity" => i.new_quantity,
            "component_name" => i.component_name,
            "ingredient_allias" => i.ingredient_allias
          }
        end)
    }
  end

  @doc """
  The title of the recipe an adapted copy came from, or nil (not a copy, the
  original was deleted, or `viewer` may not see the original — a private
  recipe's title is not shown on a copy someone made public). For the
  "Adapted from …" note on the copy.
  """
  def adapted_from_title(recipe, viewer \\ nil)

  def adapted_from_title(%{adapted_from_recipe_id: id}, viewer) when is_integer(id) do
    # Only what the visibility check reads, not the whole row (nutrients,
    # embedding…).
    original =
      Repo.one(
        from r in Recipe,
          where: r.id == ^id,
          select: struct(r, [:id, :title, :private, :user_id, :meal_only])
      )

    if Recipes.can_view_recipe?(original, viewer), do: original.title, else: nil
  end

  def adapted_from_title(_recipe, _viewer), do: nil

  # Adapting a copy again starts from the original name, so the suffix never
  # stacks ("Pizza (adapted) (adapted)") — and strips every trailing suffix,
  # so names that already stacked before this rule heal on the next adapt.
  defp copy_title(title, user_id) do
    title = String.replace(title, ~r/(?: \(adapted(?: \d+)?\))+$/, "")
    base = "#{title} (adapted)"

    Stream.iterate(1, &(&1 + 1))
    |> Stream.map(fn
      1 -> base
      n -> "#{title} (adapted #{n})"
    end)
    |> Enum.find(fn candidate ->
      not Repo.exists?(from r in Recipe, where: r.user_id == ^user_id and r.title == ^candidate)
    end)
  end
end
