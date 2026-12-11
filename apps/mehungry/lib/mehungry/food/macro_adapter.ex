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

  Quantities are then rounded to something a cook can measure — and pulled
  back inside the 0.25×–3× bounds if rounding pushed them out — and the
  adapted macros are **recomputed from the rounded quantities** through the
  real pipeline, so the preview equals what a saved copy stores.

  ## Locked and edited amounts

  Some ingredients must not move (a pizza's dough), and a person may want an
  amount of their own. `adapt_recipe/3` takes `locked: [recipe_ingredient_id]`
  (kept at the original amount) and `quantities: %{recipe_ingredient_id =>
  amount}` (kept at that amount, 0 = leave it out). Those rows are fixed; the
  solver moves only the remaining drivers. Fixing every row solves nothing and
  just recalculates the macros — the live "edit an amount" path.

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
  @max_quantity 100_000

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
    "dinner" => 0.25,
    # 9-A: the gestational-diabetes bedtime snack, a snack's share.
    "bedtime_snack" => 0.10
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

  Options (see `parse_fixed/1`):
    * `:locked` — recipe-ingredient ids kept at their original amount
    * `:quantities` — `%{recipe_ingredient_id => amount}` kept at that amount
      (wins over `:locked`)

  Returns

      {:ok, %{recipe_id, servings, target, target_macros,
              original: macros, adapted: macros,
              ingredients: [%{recipe_ingredient_id, ingredient_id, name, unit,
                              measurement_unit_id, ingredient_portion_id,
                              component_name, old_quantity, new_quantity,
                              factor, old_grams_per_serving,
                              new_grams_per_serving, adjustable, locked,
                              changed}],
              fit: :exact | :close | :partial,
              notes: [:bounded_by_limits | :low_nutrient_coverage],
              nutrients: adapted_nutrient_tree}}

  or `{:error, :invalid_target | :invalid_quantity | :no_nutrient_data |
  :no_adjustable_ingredients}`. `adjustable` marks a macro driver (judged on
  the original amounts, locked or not); `locked` a row held by the options.
  """
  def adapt_recipe(recipe_or_id, target_params, opts \\ [])

  def adapt_recipe(id, target_params, opts) when is_integer(id) or is_binary(id) do
    case Repo.get(Recipe, id) do
      nil -> {:error, :not_found}
      recipe -> adapt_recipe(recipe, target_params, opts)
    end
  end

  def adapt_recipe(%Recipe{} = recipe, target_params, opts) do
    with {:ok, target} <- parse_target(target_params),
         {:ok, fixed} <- parse_fixed(opts) do
      recipe = load(recipe)
      servings = max(recipe.servings || 1, 1)
      rows = recipe |> build_rows() |> fix_rows(fixed)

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
      notes: notes(adapted_rows, factors),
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
      structured = structured(Enum.map(ris, &{&1, &1.quantity}))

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

  # Each recipe ingredient at `quantity`: its grams and scaled nutrients
  # through the real pipeline (one batched query).
  defp structured(ri_quantities) do
    ri_quantities
    |> Enum.map(fn {ri, quantity} ->
      %{
        ingredient_id: ri.ingredient_id,
        measurement_unit_id: ri.measurement_unit_id,
        ingredient_portion_id: ri.ingredient_portion_id,
        quantity: quantity
      }
    end)
    |> NutrientCalculation.map_ingredients_to_structured_form()
  end

  # ── Locked and edited rows ────────────────────────────────────────────────

  @doc """
  Reads the `:locked` and `:quantities` options into `%{recipe_ingredient_id
  => :original | amount}`. Ids and amounts may be integers, floats or numeric
  strings; an amount must be 0–#{@max_quantity}. `{:error, :invalid_quantity}`
  otherwise.
  """
  def parse_fixed(opts) do
    quantities = Keyword.get(opts, :quantities) || %{}
    locked = Keyword.get(opts, :locked) || []

    with true <- is_map(quantities) and is_list(locked),
         {:ok, ids} <- collect(locked, &parse_id/1),
         {:ok, amounts} <-
           collect(quantities, fn {k, v} ->
             with {:ok, id} <- parse_id(k), {:ok, q} <- parse_quantity(v), do: {:ok, {id, q}}
           end) do
      {:ok, Map.merge(Map.new(ids, &{&1, :original}), Map.new(amounts))}
    else
      _ -> {:error, :invalid_quantity}
    end
  end

  defp collect(enum, fun) do
    Enum.reduce_while(enum, {:ok, []}, fn x, {:ok, acc} ->
      case fun.(x) do
        {:ok, v} -> {:cont, {:ok, [v | acc]}}
        _ -> {:halt, :error}
      end
    end)
  end

  defp parse_id(id) when is_integer(id), do: {:ok, id}

  defp parse_id(id) when is_binary(id) do
    case Integer.parse(String.trim(id)) do
      {n, ""} -> {:ok, n}
      _ -> :error
    end
  end

  defp parse_id(_), do: :error

  defp parse_quantity(q) when is_number(q) and q >= 0 and q <= @max_quantity, do: {:ok, q * 1.0}

  defp parse_quantity(q) when is_binary(q) do
    case Float.parse(String.trim(q)) do
      {n, ""} -> parse_quantity(n)
      _ -> :error
    end
  end

  defp parse_quantity(_), do: :error

  # Marks each row `fixed: nil` (the solver may move it) or `fixed: %{quantity,
  # grams, nutrients, contrib}` — computed at the fixed amount through the
  # pipeline, not scaled from the original (which may be 0).
  defp fix_rows(rows, fixed) do
    amounts =
      for row <- rows, Map.has_key?(fixed, row.ri.id), into: %{} do
        case fixed[row.ri.id] do
          :original -> {row.ri.id, row.quantity}
          q -> {row.ri.id, q}
        end
      end

    recompute =
      Enum.filter(rows, &(Map.has_key?(amounts, &1.ri.id) and amounts[&1.ri.id] != &1.quantity))

    entries =
      if recompute == [],
        do: %{},
        else:
          recompute
          |> Enum.map(&{&1.ri, amounts[&1.ri.id]})
          |> structured()
          |> Enum.zip(recompute)
          |> Map.new(fn {entry, row} -> {row.ri.id, entry} end)

    Enum.map(rows, fn row ->
      fixed_row =
        case {Map.fetch(amounts, row.ri.id), Map.fetch(entries, row.ri.id)} do
          {:error, _} ->
            nil

          {{:ok, q}, {:ok, entry}} ->
            %{
              quantity: q,
              grams: entry.gram_weight * 1.0,
              nutrients: entry.nutrients,
              contrib: contribution(entry.nutrients)
            }

          {{:ok, q}, :error} ->
            %{quantity: q, grams: row.grams, nutrients: row.nutrients, contrib: row.contrib}
        end

      Map.put(row, :fixed, fixed_row)
    end)
  end

  # A row the solver may move: a driver nobody locked.
  defp variable?(row), do: row.adjustable and is_nil(row.fixed)

  defp start_contrib(%{fixed: %{contrib: contrib}}), do: contrib
  defp start_contrib(row), do: row.contrib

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

    totals =
      Map.new(@macros, fn m -> {m, rows |> Enum.map(&start_contrib(&1)[m]) |> Enum.sum()} end)

    sweep(rows, factors, totals, targets, denoms, 0)
  end

  defp sweep(_rows, factors, _totals, _targets, _denoms, @max_sweeps), do: factors

  defp sweep(rows, factors, totals, targets, denoms, n) do
    {factors, {totals, max_delta}} =
      rows
      |> Enum.zip(factors)
      |> Enum.map_reduce({totals, 0.0}, fn {row, s}, {totals, max_delta} ->
        if not variable?(row) do
          {s, {totals, max_delta}}
        else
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
        end
      end)

    if max_delta < @tolerance,
      do: factors,
      else: sweep(rows, factors, totals, targets, denoms, n + 1)
  end

  # ── Rounding + recompute ──────────────────────────────────────────────────

  defp apply_factor(%{fixed: %{} = fixed} = row, _factor) do
    Map.merge(row, %{
      new_quantity: fixed.quantity,
      new_grams: fixed.grams,
      new_nutrients: fixed.nutrients
    })
  end

  defp apply_factor(%{adjustable: false} = row, _factor) do
    Map.merge(row, %{
      new_quantity: row.quantity,
      new_grams: row.grams,
      new_nutrients: row.nutrients
    })
  end

  defp apply_factor(row, factor) do
    new_quantity = bounded_round(row.quantity * factor, row)
    new_grams = row.grams * new_quantity / row.quantity

    new_nutrients =
      if new_quantity == row.quantity,
        do: row.nutrients,
        else: NutrientCalculation.build_nutrient_list(row.ingredient, new_grams)

    Map.merge(row, %{
      new_quantity: new_quantity,
      new_grams: new_grams,
      new_nutrients: new_nutrients
    })
  end

  # Rounding can push a quantity past the bounds (0.25 slice × 3 = 0.75 rounds
  # to 1.0 in half steps — ×4). Pull it back to the nearest step inside them,
  # or keep the original amount when no step fits.
  defp bounded_round(q, row) do
    step = step_for(q, row.ri)
    rounded = step_round(q, step)
    lo = row.quantity * @min_factor
    hi = row.quantity * @max_factor

    cond do
      rounded > hi + 1.0e-9 -> inside(Float.floor(hi / step) * step, lo, hi, row)
      rounded < lo - 1.0e-9 -> inside(Float.ceil(lo / step) * step, lo, hi, row)
      true -> rounded
    end
  end

  defp inside(q, lo, hi, row) do
    if q > 0 and q >= lo - 1.0e-9 and q <= hi + 1.0e-9, do: q, else: row.quantity
  end

  @doc """
  Rounds an adapted quantity to something a cook can measure: steps of 5 from
  20 up (grams, ml), whole numbers from 5, quarters below that — and halves for
  a counted portion with no unit ("1 medium banana"). Never rounds to zero.
  """
  def round_quantity(q, ri), do: step_round(q, step_for(q, ri))

  defp step_for(_q, %{measurement_unit_id: nil, ingredient_portion_id: pid}) when not is_nil(pid),
    do: 0.5

  defp step_for(q, _ri) when q >= 20, do: 5.0
  defp step_for(q, _ri) when q >= 5, do: 1.0
  defp step_for(_q, _ri), do: 0.25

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
        variable?(row) and (abs(s - @min_factor) < 1.0e-6 or abs(s - @max_factor) < 1.0e-6)
      end)

    structured = Enum.map(rows, &%{gram_weight: &1.new_grams, nutrients: &1.new_nutrients})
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
      factor: Float.round(ratio(row.new_quantity, row.quantity), 2),
      # Grams one serving holds, before and after (nil without a gram weight):
      # the quantities above are for the whole recipe, a nutritionist reads grams.
      old_grams_per_serving: grams_per_serving(row.grams, servings),
      new_grams_per_serving: grams_per_serving(row.new_grams, servings),
      adjustable: row.adjustable,
      locked: not is_nil(row.fixed),
      changed: row.new_quantity != row.quantity
    }
  end

  # A row with no quantity (0 is allowed by the ingredient changeset) is never
  # adjustable, so it keeps its quantity: treat its factor as 1 instead of
  # dividing by zero.
  defp ratio(_new, old) when old == 0, do: 1.0
  defp ratio(new, old), do: new / old

  defp grams_per_serving(grams, servings) when is_number(grams) and grams > 0,
    do: round(grams / servings)

  defp grams_per_serving(_grams, _servings), do: nil

  # ═════════════════════════════════════════════════════════════════════════
  # Save as a copy
  # ═════════════════════════════════════════════════════════════════════════

  @doc """
  Saves the adapted recipe as a **private copy owned by `user_id`**. The
  adaptation is recomputed from `target_params` and the `:locked` /
  `:quantities` options (deterministic, so it is the one the preview showed —
  pass every row's amount in `:quantities` to store exactly what was on
  screen); the original recipe is never changed. An ingredient set to 0 is left
  out of the copy.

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
        adaptation.ingredients
        # Set to 0 by the person: "leave it out", not "0 g of it".
        |> Enum.reject(&(&1.new_quantity == 0 and &1.old_quantity > 0))
        |> Enum.map(fn i ->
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
