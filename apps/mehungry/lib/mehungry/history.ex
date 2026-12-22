defmodule Mehungry.History do
  @moduledoc """
  The History context.
  """

  import Ecto.Query, warn: false
  require Logger
  alias Mehungry.History.ConsumeRecipeUserMeal
  alias Mehungry.History
  alias Mehungry.History.IngredientUserMeal
  alias Mehungry.Food.NutrientCalculation
  alias Mehungry.Food.Localization
  alias Mehungry.Repo

  alias Mehungry.History.UserMeal

  @doc """
  Returns the list of history_user_meals.

  ## Examples

      iex> list_history_user_meals()
      [%UserMeal{}, ...]

  """
  def list_history_user_meals do
    Repo.all(UserMeal)
    |> Repo.preload(
      recipe_user_meals: [
        recipe: [
          recipe_ingredients: [
            :measurement_unit,
            :ingredient_portion,
            ingredient: [:category, :ingredient_translation, :ingredient_nutrients]
          ]
        ]
      ]
    )
  end

  alias History.RecipeUserMeal

  @doc """
  How many portions of `recipe_id` the meal `user_meal_id` has the person eat
  (`consume_portions`), or nil when the recipe is not on that meal.
  """
  def portions_eaten(user_meal_id, recipe_id) do
    from(rum in RecipeUserMeal,
      where: rum.user_meal_id == ^user_meal_id and rum.recipe_id == ^recipe_id,
      select: rum.consume_portions,
      limit: 1
    )
    |> Repo.one()
  end

  def get_available_portions_for_user_meal(recipe_user_meal_id) do
    result =
      from(cum in ConsumeRecipeUserMeal,
        join: rum in RecipeUserMeal,
        on: rum.id == ^recipe_user_meal_id,
        where: cum.user_meal_id == rum.user_meal_id
      )
      |> Repo.aggregate(:sum, :consume_portions)

    recipe_user_meal =
      from(rum in RecipeUserMeal, where: rum.id == ^recipe_user_meal_id)
      |> Repo.one()

    result =
      case result do
        nil ->
          0

        anything_else ->
          anything_else
      end

    recipe_user_meal.cooking_portions - (result + recipe_user_meal.consume_portions)
  end

  # TODO use the date_time to only show incomplete meals to show user warning
  def list_incomplete_user_meals2(user_id, _date_time) do
    query =
      from(rum in RecipeUserMeal,
        join: um in UserMeal,
        on: um.id == rum.user_meal_id,
        left_join: cum in ConsumeRecipeUserMeal,
        on: cum.user_meal_id == um.id,
        where: um.user_id == ^user_id and rum.cooking_portions > rum.consume_portions,
        having:
          (is_nil(cum.consume_portions) and rum.consume_portions < rum.cooking_portions) or
            sum(cum.consume_portions) + rum.consume_portions < rum.cooking_portions,
        group_by: [cum.id, rum.id, um.id]
      )

    Repo.all(query)
    |> Repo.preload([:user_meal, :recipe])
  end

  def list_history_user_meals_for_user(user_id) do
    query =
      from(meal in UserMeal,
        where: meal.user_id == ^user_id
      )

    Repo.all(query)
    |> preload_calendar_meals()
  end

  @doc """
  The calendar's loader: a user's `UserMeal`s whose `start_dt` falls in the
  inclusive `start_date..end_date` span (one visible week), preloaded only as
  deeply as `format_user_meals/1` needs to render the grid. Recipe cards read the
  stored `recipe.nutrients` jsonb (so `recipe_ingredients` is not loaded), and
  ingredient cards read the stored `ingredient_user_meals.nutrients` jsonb (so the
  deep `ingredient_nutrients`/`ingredient_portions` tree is not loaded).

  Replaces the unbounded `list_history_user_meals_for_user/1` on the calendar
  surfaces — the calendar only ever shows one week, so loading the user's entire
  history on every mount/mutation was the dominant source of slowness.

  Distinct from `list_user_meals_in_range/3`, which keeps the heavy preloads its
  blueprint-compatibility consumer needs.

  `opts[:planned_by]` (a professional's user id) keeps only the meals that
  person planned and the client never changed (`planned_untouched?/2`) — what a
  nutritionist sees of a client who has not given health-data consent.
  """
  def list_calendar_user_meals(user_id, %Date{} = start_date, %Date{} = end_date, opts \\ []) do
    range_start = NaiveDateTime.new!(start_date, ~T[00:00:00])
    range_end = NaiveDateTime.new!(end_date, ~T[23:59:59])

    query =
      from(meal in UserMeal,
        where:
          meal.user_id == ^user_id and meal.start_dt >= ^range_start and
            meal.start_dt <= ^range_end
      )

    query
    |> scope_meals(opts)
    |> Repo.all()
    |> preload_calendar_meals()
  end

  @doc """
  Whether `meal` is one `professional_id` planned and the client never changed
  (`added_by_id` is the professional and `client_changed_at` is empty) — the
  only meals a nutritionist sees or touches on the calendar of a client who has
  not given health-data consent. The in-memory twin of the `:planned_by` option
  the range loaders take.
  """
  def planned_untouched?(%UserMeal{} = meal, professional_id) when is_integer(professional_id),
    do: meal.added_by_id == professional_id and is_nil(meal.client_changed_at)

  def planned_untouched?(_meal, _professional_id), do: false

  # `planned_by: professional_id` narrows a meal query to that person's
  # untouched meals (`planned_untouched?/2`); anything else leaves it as is.
  defp scope_meals(query, opts) do
    case Keyword.get(opts, :planned_by) do
      pid when is_integer(pid) ->
        from(m in query, where: m.added_by_id == ^pid and is_nil(m.client_changed_at))

      _ ->
        query
    end
  end

  # The light preload set the calendar surfaces need: recipe cards read the stored
  # `recipe.nutrients` jsonb (no `recipe_ingredients`), ingredient cards read the
  # stored `ingredient_user_meals.nutrients` jsonb (no deep `ingredient_nutrients`
  # tree) plus the name/unit for display. Shared by `list_calendar_user_meals/3`
  # and the single-arg / single-day `list_history_user_meals_for_user` loaders.
  defp preload_calendar_meals(meals) do
    Repo.preload(meals,
      # `:consume_recipe_user_meals` feeds the serialized recipe's `consumed` flag
      # (spec §9); without it the association is NotLoaded and `consumed` is always
      # false on the single-day / calendar surfaces.
      recipe_user_meals: [:recipe, :consume_recipe_user_meals],
      ingredient_user_meals: [:measurement_unit, :ingredient_portion, :ingredient],
      free_food_user_meals: []
    )
  end

  @doc """
  An ingredient with what `ingredient_row_kcal/2` needs preloaded (portions and
  nutrients). Nil when it does not exist. Callers cache it per ingredient.
  """
  def load_ingredient_for_nutrients(ingredient_id) do
    Mehungry.Food.Ingredient
    |> Repo.get(ingredient_id)
    |> Repo.preload([:ingredient_portions, ingredient_nutrients: [nutrient: :measurement_unit]])
  end

  @doc """
  The kcal an unsaved ingredient row adds to the day (quantity × unit of a
  preloaded `ingredient`), rounded, through the same gram-weight and nutrient
  path the calendar totals use (`scaled_ingredient_nutrient_tree/2` +
  `NutrientUtils.macro_summary/1`), so the preview matches the saved total.
  Nil when the row has no quantity or unit yet, or the food has no energy data.
  """
  def ingredient_row_kcal(ingredient, %IngredientUserMeal{} = row) do
    with %{} <- ingredient,
         q when is_number(q) and q > 0 <- row.quantity,
         true <- not is_nil(row.measurement_unit_id) or not is_nil(row.ingredient_portion_id),
         tree when map_size(tree) > 0 <-
           scaled_ingredient_nutrient_tree(
             %{row | ingredient: ingredient},
             NutrientCalculation.gram_unit_ids()
           ),
         kcal when is_number(kcal) and kcal > 0 <-
           Mehungry.NutrientUtils.macro_summary(tree).energy_kcal do
      round(kcal)
    else
      _ -> nil
    end
  end

  @doc """
  The hierarchical nutrient map for a logged ingredient meal, in the **same**
  structured shape as a recipe's `recipe.nutrients` (via
  `NutrientCalculation.ingredient_nutrient_tree/2`). Treating a directly-logged
  ingredient as a one-ingredient recipe keeps the calendar's daily summary
  (`NutrientUtils.summarize_meals_nutrients/1`) and cards consistent between the
  two meal kinds.

  Resolves the ingredient's total grams from the chosen portion/unit + quantity
  (reusing the recipe nutrition engine) so a logged "2 medium banana" contributes
  twice a banana's nutrients rather than a flat per-100g figure. Pass `gram_ids`
  (from `NutrientCalculation.gram_unit_ids/0`) so the caller resolves the
  gram-unit set once for a whole calendar instead of per row.

  `ingredient_user_meal` must have `:ingredient` preloaded with
  `:ingredient_portions` and `ingredient_nutrients: [nutrient: :measurement_unit]`.
  """
  def scaled_ingredient_nutrient_tree(ingredient_user_meal, gram_ids) do
    ingredient = ingredient_user_meal.ingredient

    gram_weight =
      NutrientCalculation.calculate_gram_weight(
        ingredient,
        ingredient_user_meal.measurement_unit_id,
        ingredient_user_meal.ingredient_portion_id,
        ingredient_user_meal.quantity,
        gram_ids
      )

    NutrientCalculation.ingredient_nutrient_tree(ingredient, gram_weight)
  end

  @doc """
  The nutrient map for an arbitrary "free food" entry, in the **same** shape as a
  recipe's/ingredient's tree so the daily summary merges all three kinds
  uniformly. The food's client-supplied per-100g nutrients are scaled by its
  resolved `grams` (`NutrientUtils.per_100g_to_tree/2`, factor = grams / 100).
  """
  def scaled_free_food_nutrient_tree(free_food_user_meal) do
    Mehungry.NutrientUtils.per_100g_to_tree(
      free_food_user_meal.nutrients_per_100g,
      free_food_user_meal.grams
    )
  end

  @doc """
  The **single, shared** calendar view-model: shapes raw `UserMeal`s (preloaded
  via `list_history_user_meals_for_user/1,2,3`) into the display + nutrient form
  the calendar consumes. Recipe meals carry the recipe's stored `nutrients` map
  (scaled to the consumed fraction inside `NutrientUtils.summarize_meals_nutrients/1`);
  directly-logged ingredient meals carry the scaled nutrient tree as `recipe.nutrients`
  so the summariser merges both kinds uniformly.

  Reused verbatim by the consumer calendar (`CalendarLive.Index`), the
  nutritionist client calendar (`NutritionistLive.ClientCalendar`) and the mobile
  REST daily-nutrition endpoint (`Api.V1.MealController.nutrition`) — keep it the
  one source of truth rather than re-deriving the shape per surface.
  """
  def format_user_meals(meals, locale \\ nil, opts \\ []) when is_list(meals) do
    ctx =
      meals
      |> translation_context(locale, opts)
      |> Map.put(:icons, ingredient_icon_map(meals))

    Enum.map(meals, &format_user_meal(&1, ctx))
  end

  @doc """
  Per-day nutrition totals from the user's logged meals in the inclusive
  `start_date..end_date` span, ascending by date — the data series behind the
  profile progress tab's nutrition overlay chart.

  Days with no logged meals are **skipped** (no zero entries), so a plotted line
  bridges the gap instead of dipping. One `list_calendar_user_meals/3` range
  fetch (denormalized-jsonb nutrients, ~constant query count regardless of span),
  shaped by `format_user_meals/1` and aggregated per day with the exact calendar
  pipeline (`NutrientUtils.summarize_meals_nutrients/1` →
  `nutrition_series_summary/1`) so the numbers always match the calendar's.

  Returns `[%{date: ~D[...], energy_kcal:, protein_g:, carbs_g:, sugars_g:,
  fiber_g:, total_fat_g:, polyunsaturated_fat_g:, monounsaturated_fat_g:,
  trans_fat_g:}]`. Locale-independent (numbers only).
  """
  def daily_nutrition_history(user_id, %Date{} = start_date, %Date{} = end_date) do
    user_id
    |> list_calendar_user_meals(start_date, end_date)
    |> format_user_meals()
    |> Enum.group_by(&NaiveDateTime.to_date(&1.start_dt))
    |> Enum.map(fn {date, meals} ->
      meals
      |> Mehungry.NutrientUtils.summarize_meals_nutrients()
      |> Mehungry.NutrientUtils.nutrition_series_summary()
      |> Map.put(:date, date)
    end)
    |> Enum.sort_by(& &1.date, Date)
  end

  # A batched `%{ingredient_id => emoji}` for every logged ingredient in the set,
  # so the calendar cards show a species-aware icon without an N+1 (see
  # `Mehungry.Food.ingredient_icons/1`). Locale-independent — the emoji derives
  # from the English base name / species override, not the display title.
  defp ingredient_icon_map(meals) do
    ingredient_ids =
      Enum.uniq(for m <- meals, ium <- m.ingredient_user_meals, do: ium.ingredient_id)

    Mehungry.Food.ingredient_icons(ingredient_ids)
  end

  # Batched translation lookups for the whole meal set — ingredient display
  # names, measurement-unit labels, and recipe titles — so localizing the
  # view-model costs three queries, not N+1. A no-op (empty maps) for the source
  # locale, keeping the English path exactly as before.
  defp translation_context(_meals, locale, _opts) when locale in [nil, "en", "En"],
    do: %{ingredients: %{}, units: %{}, recipes: %{}, portions: %{}, grams_per_unit: nil}

  # `workspace: true` (the nutritionist's Plan and printouts, 7-C) also takes a
  # food's AI-draft translation while it waits for verification.
  defp translation_context(meals, locale, opts) do
    # A locale maps to several translation codes (canonical ISO + legacy alias,
    # e.g. "el" + "Gr"); ingredient/unit rows are stored under the ISO code today
    # but legacy "Gr" rows may still exist, so read both (ISO wins on conflict) —
    # the same resolution `load_recipe_translations_map/2` does for recipes.
    codes = Mehungry.Languages.Locale.data_codes(locale)

    ingredient_ids =
      Enum.uniq(for m <- meals, ium <- m.ingredient_user_meals, do: ium.ingredient_id)

    unit_ids =
      Enum.uniq(
        for m <- meals,
            ium <- m.ingredient_user_meals,
            not is_nil(ium.measurement_unit_id),
            do: ium.measurement_unit_id
      )

    recipe_ids = Enum.uniq(for m <- meals, rum <- m.recipe_user_meals, do: rum.recipe_id)

    %{
      ingredients:
        if(opts[:workspace],
          do: Localization.workspace_ingredient_names(ingredient_ids, locale),
          else: merge_by_codes(codes, &Localization.ingredient_display_names(ingredient_ids, &1))
        ),
      units: merge_by_codes(codes, &Localization.get_unit_translations_map(unit_ids, &1)),
      recipes: Localization.load_recipe_translations_map(recipe_ids, locale),
      portions:
        Localization.portion_display_names(
          Enum.uniq(
            for m <- meals,
                ium <- m.ingredient_user_meals,
                not is_nil(ium.ingredient_portion_id),
                do: ium.ingredient_portion_id
          ),
          locale
        ),
      # The workspace (Plan, printouts, the client's calendar) writes a unit
      # with no name in this language as grams (9-C): "1 slice" and "150
      # medium whole ( - " dia)" on a Greek printout.
      grams_per_unit: if(opts[:workspace], do: grams_per_unit(meals))
    }
  end

  # `%{{ingredient_id, measurement_unit_id | {:portion, id}} => grams}` for one
  # of each row's unit, from the food's portions. Gram rows are left out.
  defp grams_per_unit(meals) do
    rows = for m <- meals, ium <- m.ingredient_user_meals, do: ium
    gram_ids = NutrientCalculation.gram_unit_ids()

    by_portion =
      for %{ingredient_portion: %{gram_weight: g} = p} = ium <- rows,
          is_number(g),
          into: %{},
          do: {{ium.ingredient_id, {:portion, p.id}}, g / max(p.amount || 1.0, 1.0e-9)}

    unit_rows =
      for ium <- rows,
          is_nil(ium.ingredient_portion_id),
          not is_nil(ium.measurement_unit_id),
          not MapSet.member?(gram_ids, ium.measurement_unit_id),
          do: {ium.ingredient_id, ium.measurement_unit_id}

    by_unit =
      case unit_rows do
        [] ->
          %{}

        pairs ->
          {ingredient_ids, unit_ids} =
            {Enum.map(pairs, &elem(&1, 0)), Enum.map(pairs, &elem(&1, 1))}

          from(p in Mehungry.Food.IngredientPortion,
            where:
              p.ingredient_id in ^Enum.uniq(ingredient_ids) and
                p.measurement_unit_id in ^Enum.uniq(unit_ids) and not is_nil(p.gram_weight),
            select: {p.ingredient_id, p.measurement_unit_id, p.gram_weight, p.amount}
          )
          |> Repo.all()
          |> Enum.reduce(%{}, fn {i, u, g, a}, acc ->
            Map.put_new(acc, {i, u}, g / max(a || 1.0, 1.0e-9))
          end)
      end

    Map.merge(by_portion, by_unit)
  end

  # Merges a per-code translation map across a locale's codes, with the canonical
  # (first/ISO) code winning on conflict.
  defp merge_by_codes(codes, fun) do
    codes
    |> Enum.reverse()
    |> Enum.reduce(%{}, fn code, acc -> Map.merge(acc, fun.(code)) end)
  end

  defp format_user_meal(meal, ctx) do
    %{
      id: meal.id,
      start_dt: meal.start_dt,
      end: meal.end_dt,
      title: meal.title,
      meal_type: meal.meal_type,
      added_by_id: meal.added_by_id,
      client_changed_at: meal.client_changed_at,
      meal_group_id: meal.meal_group_id,
      ingredient_user_meals:
        Enum.map(meal.ingredient_user_meals, fn y ->
          %{
            # The `IngredientUserMeal` row id — routes the "View ingredient"
            # detail modal. Distinct from `recipe.id` (the ingredient id) and
            # from the mangled `"#{id}-#{meal.id}"` DOM id below.
            user_meal_id: y.id,
            title: Map.get(ctx.ingredients, y.ingredient_id) || y.ingredient.name,
            icon: Map.get(ctx.icons, y.ingredient_id),
            portions: elem(localized_amount(y, ctx), 0),
            measurement_unit: elem(localized_amount(y, ctx), 1),
            primary_size: 6,
            img_url: nil,
            # What the nutritionist planned here, when the client swapped it
            # for an equivalent (D-11); nil otherwise.
            swapped_from: y.swapped_from,
            recipe: %{
              id: y.ingredient.id,
              # Read the denormalized tree stored at write time (see
              # `put_ingredient_user_meal_nutrients/1`). Empty until the row is
              # written/backfilled — never recompute here (the deep nutrient
              # preload is no longer loaded on the calendar surface).
              nutrients: y.nutrients || %{},
              primary_size: 5
            }
          }
        end),
      recipe_user_meals:
        Enum.map(meal.recipe_user_meals, fn y ->
          %{
            title: localized_recipe_title(y.recipe, Map.get(ctx.recipes, y.recipe.id)),
            consume_portions: y.consume_portions,
            cooking_portions: y.cooking_portions,
            # Eats food cooked at another meal (an AI plan's leftover dinner).
            leftover: y.cooking == false,
            servings: y.recipe.servings,
            recipe_nutrients: y.recipe.nutrients,
            img_url: y.recipe.image_url,
            primary_size: y.recipe.primary_nutrients_size,
            recipe_id: y.recipe.id
          }
        end),
      free_food_user_meals:
        Enum.map(free_food_user_meals(meal), fn y ->
          %{
            id: y.id,
            title: y.name,
            grams: y.grams,
            portion_name: y.portion_name,
            portion_grams: y.portion_grams,
            portions: y.portions,
            primary_size: 6,
            img_url: nil,
            recipe: %{
              id: y.id,
              nutrients: scaled_free_food_nutrient_tree(y),
              primary_size: 5
            }
          }
        end)
    }
  end

  # `{quantity, unit}` as shown: the unit's own name in this language (unit or
  # portion translation); else, on workspace surfaces in a translated
  # language, the amount in grams; else the English label (9-C).
  defp localized_amount(y, ctx) do
    units = ctx.units
    portions = Map.get(ctx, :portions, %{})
    grams = Map.get(ctx, :grams_per_unit)

    cond do
      is_binary(units[y.measurement_unit_id]) ->
        {y.quantity, units[y.measurement_unit_id]}

      y.ingredient_portion_id && is_binary(portions[y.ingredient_portion_id]) ->
        {y.quantity, portions[y.ingredient_portion_id]}

      is_map(grams) and is_number(y.quantity) and is_number(grams[gram_key(y)]) ->
        {round(y.quantity * grams[gram_key(y)]), "g"}

      true ->
        {y.quantity, localized_unit_label(y, units)}
    end
  end

  defp gram_key(%{ingredient_portion_id: id} = y) when not is_nil(id),
    do: {y.ingredient_id, {:portion, id}}

  defp gram_key(y), do: {y.ingredient_id, y.measurement_unit_id}

  # The localized measurement-unit label for a logged ingredient, falling back to
  # the English `RecipeIngredient.unit_label/1` (which also handles description-only
  # portions) when no translation exists for the unit.
  defp localized_unit_label(ingredient_user_meal, unit_map) do
    case Map.get(unit_map, ingredient_user_meal.measurement_unit_id) do
      name when is_binary(name) and name != "" -> name
      _ -> Mehungry.Food.RecipeIngredient.unit_label(ingredient_user_meal)
    end
  end

  # The translated recipe title when a translation with a non-blank title exists,
  # otherwise the recipe's own (source-language) title.
  defp localized_recipe_title(_recipe, %Mehungry.AI.Bot.RecipeTranslation{title: title})
       when is_binary(title) and title != "",
       do: title

  defp localized_recipe_title(recipe, _translation), do: recipe.title

  # `free_food_user_meals` was added after the calendar shipped; tolerate meals
  # whose association isn't loaded (older preload paths) by treating them as none.
  defp free_food_user_meals(%{free_food_user_meals: %Ecto.Association.NotLoaded{}}), do: []
  defp free_food_user_meals(%{free_food_user_meals: ffms}) when is_list(ffms), do: ffms
  defp free_food_user_meals(_), do: []

  def list_history_user_meals_for_user(user_id, date) do
    {:ok, day_start} = NaiveDateTime.from_iso8601(date <> " 00:00:00")
    day_end = NaiveDateTime.add(day_start, 1, :day)

    query =
      from(meal in UserMeal,
        where:
          meal.user_id == ^user_id and meal.start_dt >= ^day_start and
            meal.start_dt < ^day_end
      )

    Repo.all(query)
    |> preload_calendar_meals()
  end

  def list_history_user_meals_for_user(user_id, start_dt, end_dt) do
    end_dt = NaiveDateTime.add(end_dt, 24, :hour)

    query =
      from(meal in UserMeal,
        where:
          meal.user_id == ^user_id and ^start_dt <= meal.start_dt and
            (^end_dt >= meal.end_dt or is_nil(meal.end_dt))
      )

    Repo.all(query)
    |> Repo.preload(
      recipe_user_meals: [
        recipe: [
          recipe_ingredients: [
            :measurement_unit,
            :ingredient_portion,
            ingredient: [:category, :ingredient_translation]
          ]
        ]
      ]
    )
  end

  @doc """
  A user's `UserMeal`s whose `start_dt` falls on any day in the inclusive
  `start_date..end_date` span, preloaded deeply enough for blueprint
  compatibility analysis: each recipe's `recipe_ingredients` (with `ingredient`,
  for compound resolution) plus each logged ingredient's `ingredient` (with
  `ingredient_portions` + `ingredient_nutrients: [nutrient: :measurement_unit]`,
  which `MealBlueprints.PlanCompatibility` reads to compute calories).

  Used by `Mehungry.MealBlueprints.calendar_progress/3` to measure a calendar
  week against a blueprint's targets. `opts[:planned_by]` as in
  `list_calendar_user_meals/4`.
  """
  def list_user_meals_in_range(user_id, %Date{} = start_date, %Date{} = end_date, opts \\ []) do
    range_start = NaiveDateTime.new!(start_date, ~T[00:00:00])
    range_end = NaiveDateTime.new!(end_date, ~T[23:59:59])

    query =
      from(meal in UserMeal,
        where:
          meal.user_id == ^user_id and meal.start_dt >= ^range_start and
            meal.start_dt <= ^range_end
      )

    query
    |> scope_meals(opts)
    |> Repo.all()
    |> Repo.preload(
      recipe_user_meals: [
        # Needed so the serialized recipe's `consumed` flag (spec §9) reflects
        # whether the user ticked it — without this the association is NotLoaded
        # and `consumed` always renders false.
        :consume_recipe_user_meals,
        recipe: [
          recipe_ingredients: [
            :measurement_unit,
            :ingredient_portion,
            ingredient: [:category, :ingredient_translation]
          ]
        ]
      ],
      ingredient_user_meals: [
        :measurement_unit,
        ingredient_portion: :measurement_unit,
        ingredient: [
          :category,
          :ingredient_translation,
          :ingredient_portions,
          ingredient_nutrients: [nutrient: :measurement_unit]
        ]
      ],
      free_food_user_meals: []
    )
  end

  @doc """
  Gets a single user_meal.

  Raises `Ecto.NoResultsError` if the User meal does not exist.

  ## Examples

      iex> get_user_meal!(123)
      %UserMeal{}

      iex> get_user_meal!(456)
      ** (Ecto.NoResultsError)

  """
  def get_user_meal!(id) do
    Repo.get!(UserMeal, id)
    |> Repo.preload(
      recipe_user_meals: [
        recipe: [
          recipe_ingredients: [
            :measurement_unit,
            :ingredient_portion,
            ingredient: [:category, :ingredient_translation]
          ]
        ]
      ]
    )
  end

  @doc """
  A blank `UserMeal` with its form associations preloaded to empty lists, so the
  meal-create form (`CalendarLive.Index` `:new`) renders association fields
  instead of `Ecto.Association.NotLoaded`. Keeps that preload shape in the context
  alongside `get_user_meal!/1` rather than in the web layer.
  """
  def blank_user_meal do
    struct(UserMeal)
    |> Repo.preload(
      recipe_user_meals: [
        recipe: [
          recipe_ingredients: [
            :measurement_unit,
            :ingredient_portion,
            ingredient: [:category, :ingredient_translation]
          ]
        ]
      ],
      ingredient_user_meals: [:ingredient, :measurement_unit]
    )
  end

  @doc """
  Gets a single user_meal owned by `user_id`.

  Scopes the lookup by owner so a meal id belonging to another user raises
  `Ecto.NoResultsError` instead of leaking/mutating that user's data.
  """
  def get_user_meal!(user_id, id) do
    from(m in UserMeal, where: m.id == ^id and m.user_id == ^user_id)
    |> Repo.one!()
    |> Repo.preload(
      recipe_user_meals: [
        recipe: [
          recipe_ingredients: [
            :measurement_unit,
            :ingredient_portion,
            ingredient: [:category, :ingredient_translation]
          ]
        ]
      ]
    )
  end

  def get_user_meal_raw!(id) do
    Repo.get!(UserMeal, id)
    |> Repo.preload(
      consume_recipe_user_meals: [recipe_user_meal: :recipe],
      recipe_user_meals: [
        :recipe
      ],
      ingredient_user_meals: [
        :ingredient
      ],
      # Symmetric with the owner-scoped arity above — keep free food loaded so the
      # edit changeset's `cast_assoc(:free_food_user_meals, on_replace: :delete)`
      # can diff existing rows instead of raising on a NotLoaded association.
      free_food_user_meals: []
    )
  end

  @doc """
  `user_id`'s meal `id` without any association loaded, or nil — for a
  guard (whose is it, which day, which group) that reads no items.
  """
  def get_user_meal(user_id, id) do
    Repo.one(from(m in UserMeal, where: m.id == ^id and m.user_id == ^user_id))
  end

  @doc """
  Gets a single user_meal owned by `user_id`, with the raw associations used by
  the edit form. Scoped by owner (see `get_user_meal!/2`).
  """
  def get_user_meal_raw!(user_id, id) do
    from(m in UserMeal, where: m.id == ^id and m.user_id == ^user_id)
    |> Repo.one!()
    |> Repo.preload(
      consume_recipe_user_meals: [recipe_user_meal: :recipe],
      recipe_user_meals: [
        :recipe
      ],
      ingredient_user_meals: [
        :ingredient
      ],
      # Must be loaded so `cast_assoc(:free_food_user_meals, on_replace: :delete)`
      # in the edit changeset can diff against existing rows — otherwise updating
      # a meal whose body carries `free_food_user_meals` raises (NotLoaded) → 500.
      free_food_user_meals: []
    )
  end

  @doc """
  Creates a user_meal. `opts[:added_by]` records who put it on the calendar
  (the person or their nutritionist).

  ## Examples

      iex> create_user_meal(%{field: value})
      {:ok, %UserMeal{}}

      iex> create_user_meal(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  @doc """
  PubSub topic carrying "this user's calendar meals changed" pokes.
  """
  def meals_topic(user_id), do: "user_meals:#{user_id}"

  @doc """
  Points a calendar meal's recipe at another recipe — used when a recipe is
  adapted to the person's macros (`Food.MacroAdapter`) and the adapted copy
  should be what this meal serves. Portions are kept. Scoped to `user_id`'s
  meal; refuses a past day and a meal already marked as eaten. Returns
  `{:ok, rows_updated}` or `{:error, :not_found | :past_day | :eaten}`.
  """
  def replace_meal_recipe(user_id, user_meal_id, old_recipe_id, new_recipe_id) do
    meal = Repo.one(from m in UserMeal, where: m.id == ^user_meal_id and m.user_id == ^user_id)

    cond do
      is_nil(meal) ->
        {:error, :not_found}

      # Past days are read-only, and a meal the person already marked as eaten
      # is a record (the adapter may have been opened before either happened).
      Date.compare(NaiveDateTime.to_date(meal.start_dt), Date.utc_today()) == :lt ->
        {:error, :past_day}

      Repo.exists?(from c in ConsumeRecipeUserMeal, where: c.user_meal_id == ^meal.id) ->
        {:error, :eaten}

      true ->
        {count, _} =
          from(rum in RecipeUserMeal,
            where: rum.user_meal_id == ^meal.id and rum.recipe_id == ^old_recipe_id
          )
          |> Repo.update_all(set: [recipe_id: new_recipe_id])

        if count > 0 do
          # Changed on its own: the day leaves its group (see `update_user_meal/2`).
          from(m in UserMeal, where: m.id == ^meal.id)
          |> Repo.update_all(set: [meal_group_id: nil])

          broadcast_meals_changed(user_id)
          {:ok, count}
        else
          {:error, :not_found}
        end
    end
  end

  @doc """
  `user_id`'s logged food `id` with its ingredient, unit and meal, or nil —
  the owner-scoped lookup for anything acting on one food of a meal (the
  calendar "View ingredient" modal, a swap).
  """
  def get_user_ingredient_user_meal(user_id, id) do
    from(ium in IngredientUserMeal,
      join: m in assoc(ium, :user_meal),
      where: ium.id == ^id and m.user_id == ^user_id,
      preload: [:ingredient, :measurement_unit, user_meal: m]
    )
    |> Repo.one()
  end

  @doc """
  Puts another food in place of one on `user_id`'s meal (outside review D-11):
  `%{ingredient_id, grams, swapped_from}` — the new food in grams, and what was
  planned (kept from an earlier swap, so repeated swaps count from the
  original). The meal leaves its group and is marked as changed by the client.
  Refuses a past day. `{:ok, row}` or `{:error, :not_found | :past_day}`.
  Callers check that the food is allowed (`Professionals.ClientSwaps`).
  """
  def swap_ingredient_item(user_id, ium_id, %{
        ingredient_id: ingredient_id,
        grams: grams,
        swapped_from: swapped_from
      }) do
    with {:ok, ium} <- swappable_row(user_id, ium_id) do
      now = utc_now()

      Repo.transaction(fn ->
        row =
          ium
          |> Ecto.Changeset.change(
            ingredient_id: ingredient_id,
            quantity: grams * 1.0,
            measurement_unit_id: gram_unit_id!(),
            ingredient_portion_id: nil,
            swapped_from: ium.swapped_from || swapped_from,
            swapped_at: now
          )
          |> Repo.update!()

        from(m in UserMeal, where: m.id == ^ium.user_meal_id)
        |> Repo.update_all(set: [client_changed_at: now, meal_group_id: nil])

        row
      end)
      |> after_swap(user_id)
    end
  end

  @doc """
  Puts the planned food back on a swapped row (D-11): the original food,
  amount, unit and portion; the swap record is cleared. The meal leaves its
  group; it stays marked as changed by the client (other edits may have done
  that). `{:error, :not_found}` when the row was not swapped.
  """
  def unswap_ingredient_item(user_id, ium_id) do
    with {:ok, ium} <- swappable_row(user_id, ium_id),
         %{"ingredient_id" => ingredient_id} = orig when is_integer(ingredient_id) <-
           ium.swapped_from || :not_swapped do
      Repo.transaction(fn ->
        row =
          ium
          |> Ecto.Changeset.change(
            ingredient_id: ingredient_id,
            quantity: orig["quantity"] * 1.0,
            measurement_unit_id: orig["measurement_unit_id"],
            ingredient_portion_id: orig["ingredient_portion_id"],
            swapped_from: nil,
            swapped_at: nil
          )
          |> Repo.update!()

        from(m in UserMeal, where: m.id == ^ium.user_meal_id)
        |> Repo.update_all(set: [meal_group_id: nil])

        row
      end)
      |> after_swap(user_id)
    else
      {:error, _} = error -> error
      _ -> {:error, :not_found}
    end
  end

  defp swappable_row(user_id, ium_id) do
    case get_user_ingredient_user_meal(user_id, ium_id) do
      nil ->
        {:error, :not_found}

      ium ->
        if Date.compare(NaiveDateTime.to_date(ium.user_meal.start_dt), Date.utc_today()) == :lt,
          do: {:error, :past_day},
          else: {:ok, ium}
    end
  end

  defp after_swap({:ok, row}, user_id) do
    put_ingredient_user_meal_nutrients(row.user_meal_id)
    broadcast_meals_changed(user_id)
    {:ok, row}
  end

  defp after_swap(other, _user_id), do: other

  defp gram_unit_id! do
    case Mehungry.Food.get_measurement_unit_by_name("gram") do
      [unit | _] -> unit.id
      [] -> raise "no gram measurement unit"
    end
  end

  @doc """
  Tell a user's connected clients that their calendar meals were changed **by
  someone or something other than the screen they are looking at** — a
  nutritionist drafting or editing their week, an AI plan landing. The message is
  a poke (`{:meals_changed, user_id}`), not the data: `MehungryWeb.UserChannel`
  relays it to the mobile app as `"meals_changed"`, which refetches.

  Called once per bulk write, never per meal, and not for a user's own REST
  writes (that client already has the result).
  """
  def broadcast_meals_changed(user_id) do
    Phoenix.PubSub.broadcast(Mehungry.PubSub, meals_topic(user_id), {:meals_changed, user_id})
  end

  def create_user_meal(attrs \\ %{}, opts \\ []) do
    %UserMeal{
      added_by_id: Keyword.get(opts, :added_by),
      meal_group_id: Keyword.get(opts, :meal_group_id)
    }
    |> UserMeal.changeset(attrs)
    |> Repo.insert()
    |> maybe_put_ingredient_nutrients()
  end

  @doc """
  Records `added_by_id` on meals created without it (an approved AI draft is
  written by the generator, then stamped with the nutritionist who approved it).
  """
  def mark_added_by(meal_ids, added_by_id) when is_list(meal_ids) do
    from(m in UserMeal, where: m.id in ^meal_ids)
    |> Repo.update_all(set: [added_by_id: added_by_id])
  end

  @doc """
  Creates the same meal (`attrs`, as for `create_user_meal/2`) on each of
  `dates`, at midnight — the nutritionist's "add to Lunch on Mon, Wed, Fri".
  Each day gets its own independent meal next to whatever is already there;
  nothing is merged or replaced. One transaction: every day or none.

  Refuses an empty list and any date before today (past days are read-only).
  `opts[:added_by]` is recorded on every meal. Tells the person's connected
  apps once.

  Returns `{:ok, [%UserMeal{}]}`, `{:error, :no_days}`, `{:error, :past_day}`
  or `{:error, %Ecto.Changeset{}}` (the first day's failure — the same attrs
  fail the same way on every day).
  """
  def create_user_meal_on_days(attrs, dates, opts \\ [])

  def create_user_meal_on_days(_attrs, [], _opts), do: {:error, :no_days}

  def create_user_meal_on_days(attrs, dates, opts) when is_list(dates) do
    dates = dates |> Enum.uniq() |> Enum.sort(Date)
    today = Date.utc_today()

    if Enum.any?(dates, &(Date.compare(&1, today) == :lt)) do
      {:error, :past_day}
    else
      result =
        Repo.transaction(fn ->
          Enum.map(dates, fn date ->
            case create_user_meal(put_start_dt(attrs, date), Keyword.delete(opts, :broadcast)) do
              {:ok, meal} -> meal
              {:error, changeset} -> Repo.rollback(changeset)
            end
          end)
        end)

      # Not when part of a bigger transaction (`MealGroups.update/5`): that
      # caller tells the apps once, after it commits.
      with true <- Keyword.get(opts, :broadcast, true),
           {:ok, [%UserMeal{user_id: user_id} | _]} <- result,
           do: broadcast_meals_changed(user_id)

      result
    end
  end

  # Same key style as the caller's attrs (form params are string-keyed).
  defp put_start_dt(attrs, date),
    do: Mehungry.Utils.put_map(attrs, :start_dt, NaiveDateTime.new!(date, ~T[00:00:00]))

  @doc """
  Clones an existing meal (owned by `user_id`) onto `target_date`, copying its
  recipe / ingredient / free-food children verbatim and keeping the same
  `meal_type`, `title`, and time-of-day. The "log again" shortcut for repetitive
  eaters — re-logging a meal is one tap instead of rebuilding it by hand.

  Returns `{:ok, %UserMeal{}}` or `{:error, changeset}`; raises
  `Ecto.NoResultsError` if the meal isn't the user's.
  """
  def duplicate_user_meal(user_id, meal_id, %Date{} = target_date, opts \\ []) do
    source =
      from(m in UserMeal, where: m.id == ^meal_id and m.user_id == ^user_id)
      |> Repo.one!()
      |> Repo.preload([:recipe_user_meals, :ingredient_user_meals, :free_food_user_meals])

    create_user_meal(
      %{
        user_id: user_id,
        title: source.title,
        meal_type: source.meal_type,
        start_dt: move_to_date(source.start_dt, target_date),
        end_dt: move_to_date(source.end_dt, target_date),
        recipe_user_meals:
          Enum.map(source.recipe_user_meals, fn r ->
            %{
              recipe_id: r.recipe_id,
              cooking: r.cooking,
              cooking_portions: r.cooking_portions,
              consume_portions: r.consume_portions
            }
          end),
        ingredient_user_meals:
          Enum.map(source.ingredient_user_meals, fn i ->
            %{
              ingredient_id: i.ingredient_id,
              quantity: i.quantity,
              measurement_unit_id: i.measurement_unit_id,
              ingredient_portion_id: i.ingredient_portion_id
            }
          end),
        free_food_user_meals:
          Enum.map(source.free_food_user_meals, fn f ->
            %{
              name: f.name,
              grams: f.grams,
              nutrients_per_100g: f.nutrients_per_100g,
              portion_name: f.portion_name,
              portion_grams: f.portion_grams,
              portions: f.portions
            }
          end)
      },
      opts
    )
  end

  @doc """
  Copies the 7 days starting `from` onto the 7 days starting `to`, meal by meal
  (`duplicate_user_meal/3`, so recipes, ingredients and free foods come along;
  each meal keeps its weekday and time). The nutritionist's "Copy last week"
  (worklist P2-05).

  `mode` is what to do when the target week already has meals: `:fill_gaps`
  copies a meal only onto a day that has no meal of the same type yet;
  `:replace_week` clears the target week first.

  Returns `{:ok, %{copied: n, skipped: n, deleted: n}}` and tells the user's
  connected apps once (`broadcast_meals_changed/1`).
  """
  def copy_week(user_id, %Date{} = from, %Date{} = to, mode \\ :fill_gaps, opts \\ []),
    do: copy_days(user_id, from, to, 7, mode, Keyword.put_new(opts, :keep_groups, true))

  @doc """
  Copies the `days` days starting `from` onto the `days` days starting `to`,
  meal by meal — `copy_week/4` with any length (`1` is the client calendar's
  "Copy day"). `mode` as in `copy_week/4` (`:replace_week` clears only the
  target days). `opts[:added_by]` is recorded on the copies
  (`create_user_meal/2`). `opts[:planned_by]` (`list_calendar_user_meals/4`)
  copies only that person's untouched meals and, in `:replace_week`, clears
  only those; a target slot held by any other meal is skipped, never
  overwritten. Target days before today are never changed. Returns
  `copy_week/4`'s value, or `{:error, :overlap}` (copying onto itself),
  `{:error, :past_day}` (every target day is over) or `{:error, :copy_failed}`
  (a database error; nothing was changed).
  """
  def copy_days(user_id, %Date{} = from, %Date{} = to, days, mode \\ :fill_gaps, opts \\ [])
      when is_integer(days) and days > 0 do
    today = Date.utc_today()
    from_end = Date.add(from, days - 1)
    to_end = Date.add(to, days - 1)

    cond do
      # Onto itself: replace would delete the very meals it copies.
      Date.compare(to, from_end) != :gt and Date.compare(to_end, from) != :lt ->
        {:error, :overlap}

      # Past days are read-only, whichever screen asks.
      Date.compare(to_end, today) == :lt ->
        {:error, :past_day}

      true ->
        do_copy_days(user_id, from, to, days, mode, opts, today)
    end
  end

  defp do_copy_days(user_id, from, to, days, mode, opts, today) do
    offset = Date.diff(to, from)
    to_end = Date.add(to, days - 1)
    # Target days before today are left exactly as they are.
    first_open = Enum.max([to, today], Date)

    # One transaction: a copy cut short (a crash, a deploy) used to leave half
    # a day copied — and, in replace mode, the old meals already deleted. A
    # database error part-way leaves nothing changed (and is reported, not
    # raised).
    result =
      try do
        Repo.transaction(fn ->
          scope = Keyword.take(opts, [:planned_by])
          source = meals_in_range(user_id, from, Date.add(from, days - 1), scope)

          deleted =
            if mode == :replace_week,
              do:
                delete_user_meals_in_date_range(
                  user_id,
                  first_open,
                  to_end,
                  [keep_eaten: true] ++ scope
                ),
              else: 0

          taken =
            user_id
            |> meals_in_range(first_open, to_end)
            |> MapSet.new(&{NaiveDateTime.to_date(&1.start_dt), &1.meal_type})

          # A copied week keeps its groups, each as a new group of its own
          # (never joining last week's); a single copied day is ordinary.
          keep_groups = Keyword.get(opts, :keep_groups, false)
          copy_opts = Keyword.drop(opts, [:keep_groups, :planned_by])

          {copied, skipped, _groups} =
            Enum.reduce(source, {0, 0, %{}}, fn meal, {copied, skipped, groups} ->
              date = meal.start_dt |> NaiveDateTime.to_date() |> Date.add(offset)

              {group_id, groups} =
                case meal.meal_group_id do
                  gid when is_binary(gid) and keep_groups ->
                    new = Map.get_lazy(groups, gid, &Ecto.UUID.generate/0)
                    {new, Map.put(groups, gid, new)}

                  _ ->
                    {nil, groups}
                end

              cond do
                Date.compare(date, today) == :lt ->
                  {copied, skipped + 1, groups}

                MapSet.member?(taken, {date, meal.meal_type}) ->
                  {copied, skipped + 1, groups}

                match?(
                  {:ok, _},
                  duplicate_user_meal(
                    user_id,
                    meal.id,
                    date,
                    Keyword.put(copy_opts, :meal_group_id, group_id)
                  )
                ) ->
                  {copied + 1, skipped, groups}

                true ->
                  {copied, skipped + 1, groups}
              end
            end)

          {copied, skipped, deleted}
        end)
      rescue
        _ in [
          Ecto.ConstraintError,
          Ecto.NoResultsError,
          Postgrex.Error,
          DBConnection.ConnectionError
        ] ->
          {:error, :copy_failed}
      end

    case result do
      {:ok, {copied, skipped, deleted}} ->
        if copied + deleted > 0, do: broadcast_meals_changed(user_id)
        {:ok, %{copied: copied, skipped: skipped, deleted: deleted}}

      {:error, _} ->
        {:error, :copy_failed}
    end
  end

  @doc """
  A client's week as a printable plan (worklist Phase 4, the meal-plan PDF):
  seven days from `monday`, each with its meals grouped by meal type in
  calendar order and the day's totals. Built on the calendar's own view-model
  (`list_calendar_user_meals/3` → `format_user_meals/2`, localized to `locale`)
  and nutrient pipeline, so names and numbers match what the calendar shows.

  Items are data, not text (the web layer words them):
  `%{kind: :recipe, title, servings, leftover}`,
  `%{kind: :ingredient, title, quantity, unit}`,
  `%{kind: :food, title, grams, portion_name, portions}`.
  Totals: `%{energy_kcal, protein_g, carbs_g, total_fat_g}` (nil for an empty day).
  `opts[:planned_by]` as in `list_calendar_user_meals/4`; the other options go
  to `format_user_meals/3`.
  """
  def week_plan(user_id, %Date{} = monday, locale \\ nil, opts \\ []) do
    {scope, opts} = Keyword.split(opts, [:planned_by])

    meals =
      user_id
      |> list_calendar_user_meals(monday, Date.add(monday, 6), scope)
      |> format_user_meals(locale, opts)
      |> Enum.group_by(&NaiveDateTime.to_date(&1.start_dt))

    order = Map.new(Enum.with_index(Mehungry.History.MealType.all()))

    for offset <- 0..6 do
      date = Date.add(monday, offset)
      day_meals = Map.get(meals, date, [])

      slots =
        day_meals
        |> Enum.group_by(& &1.meal_type)
        |> Enum.sort_by(fn {type, _} -> Map.get(order, type, 99) end)
        |> Enum.map(fn {type, ms} ->
          # Per-meal totals too (10-B: carbohydrate per meal in GDM).
          %{meal_type: type, items: Enum.flat_map(ms, &plan_items/1), totals: plan_totals(ms)}
        end)

      %{date: date, slots: slots, totals: plan_totals(day_meals)}
    end
  end

  @doc """
  Queues Greek (or other `locale`) names for the foods and recipes on
  `user_id`'s week from `monday` that have no translation yet (worklist 5-C) —
  called when a nutritionist prints or opens a client's plan in that language,
  so those names reach the admin translation hub first. Ingredient names still
  show only once an admin verifies them; recipe drafts show at once. No-op in
  English.
  """
  def request_week_translations(_user_id, _monday, locale) when locale in [nil, "en"],
    do: :ok

  def request_week_translations(user_id, %Date{} = monday, locale) do
    user_id
    |> meals_in_range(monday, Date.add(monday, 6))
    |> Repo.preload([:recipe_user_meals, :ingredient_user_meals])
    |> request_translations_for_meals(locale)
  end

  @doc """
  `request_week_translations/3` for meals already loaded with their
  `recipe_user_meals` and `ingredient_user_meals` (e.g. by
  `list_calendar_user_meals/3`), without fetching the week again.
  """
  def request_translations_for_meals(_meals, locale) when locale in [nil, "en"], do: :ok

  def request_translations_for_meals(meals, locale) when is_list(meals) do
    ingredient_ids = for m <- meals, i <- m.ingredient_user_meals, uniq: true, do: i.ingredient_id
    recipe_ids = for m <- meals, r <- m.recipe_user_meals, uniq: true, do: r.recipe_id

    Mehungry.Languages.Translations.request_missing("ingredients", locale, ingredient_ids)
    Mehungry.Languages.Translations.request_missing("recipes", locale, recipe_ids)
    :ok
  end

  # Each item carries its meal and `ref` (`{:recipe | :ingredient | :food, id}`),
  # the key `Professionals.CalendarAllergens.marks_for/4` marks it by (7-B).
  defp plan_items(meal) do
    recipes =
      Enum.map(meal.recipe_user_meals, fn r ->
        %{
          kind: :recipe,
          meal_id: meal.id,
          ref: {:recipe, r.recipe_id},
          title: r.title,
          servings: r.consume_portions,
          leftover: r.leftover
        }
      end)

    ingredients =
      Enum.map(meal.ingredient_user_meals, fn i ->
        %{
          kind: :ingredient,
          meal_id: meal.id,
          ref: {:ingredient, i.recipe.id},
          title: i.title,
          quantity: i.portions,
          unit: i.measurement_unit
        }
      end)

    foods =
      Enum.map(meal.free_food_user_meals, fn f ->
        %{
          kind: :food,
          meal_id: meal.id,
          ref: {:food, f.id},
          title: f.title,
          grams: f.grams,
          portion_name: f.portion_name,
          portions: f.portions
        }
      end)

    case recipes ++ ingredients ++ foods do
      [] ->
        [
          %{
            kind: :food,
            meal_id: meal.id,
            ref: nil,
            title: meal.title,
            grams: nil,
            portion_name: nil,
            portions: nil
          }
        ]

      items ->
        items
    end
  end

  defp plan_totals([]), do: nil

  defp plan_totals(day_meals) do
    day_meals
    |> Mehungry.NutrientUtils.summarize_meals_nutrients()
    |> Mehungry.NutrientUtils.nutrition_series_summary()
    |> Map.take([:energy_kcal, :protein_g, :carbs_g, :total_fat_g])
  end

  @doc """
  A light summary of the 7 days starting `monday` for a quick read of a week:
  `[%{date: Date, items: [%{meal_id, meal_type, title}]}]`, one entry per day. A
  meal's title is its recipes, else its ingredients, else its free foods, else
  the meal's own title — in `locale` when given (the nutritionist's workspace:
  foods still AI drafts count, 7-C). `opts[:planned_by]` as in
  `list_calendar_user_meals/4`.
  """
  def week_summary(user_id, %Date{} = monday, locale \\ nil, opts \\ []) do
    meals =
      user_id
      |> meals_in_range(monday, Date.add(monday, 6), opts)
      |> Repo.preload(
        recipe_user_meals: :recipe,
        ingredient_user_meals: :ingredient,
        free_food_user_meals: []
      )

    names = summary_names(meals, locale)
    meals = Enum.group_by(meals, &NaiveDateTime.to_date(&1.start_dt))

    for offset <- 0..6 do
      date = Date.add(monday, offset)

      %{
        date: date,
        items:
          meals
          |> Map.get(date, [])
          |> Enum.map(
            &%{meal_id: &1.id, meal_type: &1.meal_type, title: summary_title(&1, names)}
          )
      }
    end
  end

  # Recipe titles and food names in `locale`, for the nutritionist's week glance
  # (7-C): recipe translations, foods verified or still AI drafts.
  defp summary_names(_meals, locale) when locale in [nil, "en", "En"],
    do: %{recipes: %{}, ingredients: %{}}

  defp summary_names(meals, locale) do
    recipe_ids = for m <- meals, r <- m.recipe_user_meals, uniq: true, do: r.recipe_id
    ingredient_ids = for m <- meals, i <- m.ingredient_user_meals, uniq: true, do: i.ingredient_id

    %{
      recipes:
        for(
          {id, %{title: title}} <- Localization.load_recipe_translations_map(recipe_ids, locale),
          is_binary(title) and title != "",
          into: %{},
          do: {id, title}
        ),
      ingredients: Localization.workspace_ingredient_names(ingredient_ids, locale)
    }
  end

  defp summary_title(meal, names) do
    [
      Enum.map(
        meal.recipe_user_meals,
        &(&1.recipe && Map.get(names.recipes, &1.recipe_id, &1.recipe.title))
      ),
      Enum.map(
        meal.ingredient_user_meals,
        &(&1.ingredient && Map.get(names.ingredients, &1.ingredient_id, &1.ingredient.name))
      ),
      Enum.map(meal.free_food_user_meals, & &1.name)
    ]
    |> Enum.map(&Enum.reject(&1, fn t -> t in [nil, ""] end))
    |> Enum.find([meal.title], &(&1 != []))
    |> Enum.join(", ")
  end

  defp meals_in_range(user_id, %Date{} = start_date, %Date{} = end_date, opts \\ []) do
    from(m in UserMeal,
      where:
        m.user_id == ^user_id and
          m.start_dt >= ^NaiveDateTime.new!(start_date, ~T[00:00:00]) and
          m.start_dt <= ^NaiveDateTime.new!(end_date, ~T[23:59:59]),
      order_by: [asc: m.start_dt]
    )
    |> scope_meals(opts)
    |> Repo.all()
  end

  # Moves a naive datetime onto `date`, preserving its time-of-day; a nil source
  # datetime lands at noon so the cloned meal still sorts into the target day.
  defp move_to_date(%NaiveDateTime{} = dt, %Date{} = date),
    do: NaiveDateTime.new!(date, NaiveDateTime.to_time(dt))

  defp move_to_date(_nil, %Date{} = date), do: NaiveDateTime.new!(date, ~T[12:00:00])

  @doc """
  Updates a user_meal.

  ## Examples

      iex> update_user_meal(user_meal, %{field: new_value})
      {:ok, %UserMeal{}}

      iex> update_user_meal(user_meal, %{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def update_user_meal(%UserMeal{} = user_meal, attrs, opts \\ []) do
    user_meal
    |> UserMeal.changeset(attrs)
    |> mark_client_change(Keyword.get(opts, :changed_by))
    |> leave_group_if_changed()
    |> Repo.update()
    |> maybe_put_ingredient_nutrients()
  end

  # The client changed a meal their nutritionist planned (8-D): stamp it so the
  # nutritionist's calendar can say so. Ticking what was eaten is not a change
  # to the plan; neither is the nutritionist editing their own meal.
  defp mark_client_change(%Ecto.Changeset{data: meal} = changeset, changed_by)
       when is_integer(changed_by) and changed_by == meal.user_id and
              is_integer(meal.added_by_id) and meal.added_by_id != meal.user_id do
    if changeset.changes |> Map.drop([:consume_recipe_user_meals]) |> map_size() > 0 do
      Ecto.Changeset.put_change(
        changeset,
        :client_changed_at,
        NaiveDateTime.truncate(NaiveDateTime.utc_now(), :second)
      )
    else
      changeset
    end
  end

  defp mark_client_change(changeset, _changed_by), do: changeset

  # A day changed on its own leaves its group (`History.MealGroups`): the
  # person's own edit, not the nutritionist's plan any more. Saving it with
  # nothing changed keeps it in the group.
  defp leave_group_if_changed(%Ecto.Changeset{changes: changes} = changeset)
       when map_size(changes) == 0,
       do: changeset

  defp leave_group_if_changed(changeset),
    do: Ecto.Changeset.put_change(changeset, :meal_group_id, nil)

  @doc """
  Toggle the mobile "I ate this" flag for one recipe in a meal (spec §9
  `POST /meals/:id/consume`). The mobile surface is a boolean tick per recipe, so
  this adds a single `ConsumeRecipeUserMeal` covering the recipe's full planned
  portions when it isn't yet marked, or deletes that recipe's consume rows when it
  is — leaving the meal's *other* recipes' consume history untouched. Done with
  direct inserts/deletes (not the capped `ConsumeRecipeUserMeal.changeset`) because
  the boolean tick means "ate the whole serving", not a partial portion claim.

  Returns `{:ok, meal}` (the passed meal, unchanged — the caller reloads it for
  serialization so `consumed` reflects the new state).
  """
  def toggle_recipe_consumed(%UserMeal{} = meal, %RecipeUserMeal{} = rum) do
    existing =
      from(c in ConsumeRecipeUserMeal,
        where: c.user_meal_id == ^meal.id and c.recipe_user_meal_id == ^rum.id
      )
      |> Repo.all()

    if existing == [] do
      Repo.insert!(%ConsumeRecipeUserMeal{
        recipe_user_meal_id: rum.id,
        user_meal_id: meal.id,
        consume_portions: (rum.consume_portions || 1) * 1.0,
        start_dt: meal.start_dt,
        end_dt: meal.end_dt
      })
    else
      Enum.each(existing, &Repo.delete!/1)
    end

    {:ok, meal}
  end

  @doc """
  How many of the meals `added_by_id` put on `user_id`'s calendar between `from`
  and `to` (both days included) the person marked as eaten, per week
  (outside review D-3): `%{monday => {planned, eaten}}`, only for weeks with at
  least one such meal.

  Only meals with a recipe count — the "I ate this" tick
  (`toggle_recipe_consumed/2`) exists only for recipes. A meal counts as eaten
  when any of its recipes is ticked. Counted on the meal rows alone (no joins),
  so a meal with several recipes or ticks is counted once.
  """
  def planned_meals_marked_eaten(user_id, added_by_id, %Date{} = from, %Date{} = to) do
    from_dt = NaiveDateTime.new!(from, ~T[00:00:00])
    to_dt = NaiveDateTime.new!(Date.add(to, 1), ~T[00:00:00])

    has_recipe =
      from(r in RecipeUserMeal, where: r.user_meal_id == parent_as(:m).id, select: 1)

    from(m in UserMeal,
      as: :m,
      where:
        m.user_id == ^user_id and m.added_by_id == ^added_by_id and m.start_dt >= ^from_dt and
          m.start_dt < ^to_dt,
      where: exists(subquery(has_recipe)),
      group_by: fragment("date_trunc('week', ?)::date", m.start_dt),
      select:
        {fragment("date_trunc('week', ?)::date", m.start_dt), count(m.id),
         fragment(
           "count(?) FILTER (WHERE EXISTS (SELECT 1 FROM history_consume_recipe_user_meals c WHERE c.user_meal_id = ?))",
           m.id,
           m.id
         )}
    )
    |> Repo.all()
    |> Map.new(fn {monday, planned, eaten} -> {monday, {planned, eaten}} end)
  end

  @doc """
  When `user_id` last did something on their own calendar from `since` up to
  `now` (UTC `NaiveDateTime`s), or `nil` when nothing (outside review D-7, the
  nutritionist's "nothing logged for a while" nudge). Counts:

    * a meal the person added (`added_by_id` empty or themselves) — this
      includes meals their own AI planner or a blueprint put there;
    * a meal someone else added that the person changed (`client_changed_at`);
    * an "I ate this" tick on one of their meals dated in the window (ticks
      have no time of their own, so the meal's time is used);
    * a day note written or changed (only its timestamp is read, never the text).

  Meals a nutritionist added and the person never touched do not count.
  """
  def last_logged_at(user_id, %NaiveDateTime{} = since, %NaiveDateTime{} = now \\ utc_now()) do
    added =
      from(m in UserMeal,
        where: m.user_id == ^user_id and m.inserted_at >= ^since and m.inserted_at <= ^now,
        where: is_nil(m.added_by_id) or m.added_by_id == ^user_id,
        select: max(m.inserted_at)
      )

    changed =
      from(m in UserMeal,
        where:
          m.user_id == ^user_id and m.client_changed_at >= ^since and
            m.client_changed_at <= ^now,
        select: max(m.client_changed_at)
      )

    ticked =
      from(c in ConsumeRecipeUserMeal,
        join: m in UserMeal,
        on: m.id == c.user_meal_id,
        where: m.user_id == ^user_id and c.start_dt >= ^since and c.start_dt <= ^now,
        select: max(c.start_dt)
      )

    noted =
      from(n in Mehungry.History.DayNote,
        where: n.user_id == ^user_id and n.updated_at >= ^since and n.updated_at <= ^now,
        select: max(n.updated_at)
      )

    [added, changed, ticked, noted]
    |> Enum.map(&Repo.one/1)
    |> Enum.reject(&is_nil/1)
    |> case do
      [] -> nil
      times -> Enum.max(times, NaiveDateTime)
    end
  end

  defp utc_now, do: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

  # After a successful meal write, (re)compute and persist the denormalized
  # nutrient tree on each of its `ingredient_user_meals` so the calendar reads a
  # stored map instead of rebuilding it per ingredient on every load. Synchronous
  # (a single ingredient's tree is cheap and the calendar reloads immediately
  # after save) and best-effort — a computation failure must never fail the user's
  # save; the next edit or `start_ingredient_nutrient_backfill/0` repairs it.
  defp maybe_put_ingredient_nutrients({:ok, %UserMeal{} = meal}) do
    try do
      put_ingredient_user_meal_nutrients(meal.id)
    rescue
      e ->
        Logger.warning(
          "Failed to store ingredient-meal nutrients for meal #{meal.id}: #{inspect(e)}"
        )
    end

    {:ok, meal}
  end

  defp maybe_put_ingredient_nutrients(other), do: other

  @doc """
  Computes and persists the denormalized `nutrients` tree on every
  `IngredientUserMeal` of the given user meal (or a single `IngredientUserMeal`
  id). Loads the heavy `ingredient` preload (the only place it is still needed)
  and reuses `scaled_ingredient_nutrient_tree/2` so the stored map is byte-for-byte
  what the old read-time path produced.
  """
  def put_ingredient_user_meal_nutrients(user_meal_id) do
    gram_ids = NutrientCalculation.gram_unit_ids()

    from(ium in IngredientUserMeal, where: ium.user_meal_id == ^user_meal_id)
    |> Repo.all()
    |> Repo.preload(
      ingredient: [:ingredient_portions, ingredient_nutrients: [nutrient: :measurement_unit]]
    )
    |> Enum.each(fn ium ->
      tree = scaled_ingredient_nutrient_tree(ium, gram_ids)

      ium
      |> Ecto.Changeset.change(nutrients: tree)
      |> Repo.update()
    end)

    :ok
  end

  @doc """
  Enqueues one `IngredientUserMealPutNutrientsWorker` per existing
  `IngredientUserMeal` to backfill the denormalized `nutrients` column (for rows
  that predate the write-time hook). Mirrors
  `Food.Nutrients.enqueue_nutrient_recalculation_for_all/0`. Returns the number of
  jobs enqueued. Run this (and let the `:default` queue drain) before switching the
  calendar read path to the stored column.
  """
  @doc "How many foods are logged on meals (the admin's recalculation, 10-E)."
  def count_ingredient_user_meals, do: Repo.aggregate(IngredientUserMeal, :count)

  def start_ingredient_nutrient_backfill do
    ids = Repo.all(from(ium in IngredientUserMeal, select: ium.id))

    Enum.each(ids, fn id ->
      %{ingredient_user_meal_id: id}
      |> Mehungry.IngredientUserMealPutNutrientsWorker.new()
      |> Oban.insert()
    end)

    length(ids)
  end

  @doc """
  Deletes a user_meal.

  ## Examples

      iex> delete_user_meal(user_meal)
      {:ok, %UserMeal{}}

      iex> delete_user_meal(user_meal)
      {:error, %Ecto.Changeset{}}

  """
  def delete_user_meal(%UserMeal{} = user_meal) do
    Repo.delete(user_meal)
  end

  @doc """
  How many `UserMeal`s `user_id` has whose `start_dt` falls in the inclusive
  `start_date..end_date` span. The cheap "is this week already populated?" check
  the AI planners use before asking whether to fill gaps or replace the week.
  `opts[:planned_by]` counts only that person's untouched meals
  (`list_calendar_user_meals/4`).
  """
  def count_user_meals_in_date_range(
        user_id,
        %Date{} = start_date,
        %Date{} = end_date,
        opts \\ []
      ) do
    range_start = NaiveDateTime.new!(start_date, ~T[00:00:00])
    range_end = NaiveDateTime.new!(end_date, ~T[23:59:59])

    from(m in UserMeal,
      where:
        m.user_id == ^user_id and m.start_dt >= ^range_start and
          m.start_dt <= ^range_end
    )
    |> scope_meals(opts)
    |> Repo.aggregate(:count)
  end

  @doc """
  Deletes every one of `user_id`'s `UserMeal`s whose `start_dt` falls on any day
  in the inclusive `start_date..end_date` span (used to clear a week before a
  meal-plan import overwrites it). Child `recipe_user_meals`/`ingredient_user_meals`
  cascade at the DB level; `consume_recipe_user_meals` have no FK cascade, so they
  are removed first inside the same transaction. Returns the number of meals deleted.

  `opts[:planned_by]` deletes only that person's untouched meals
  (`list_calendar_user_meals/4`): a nutritionist who cannot see the client's
  own meals never deletes them.
  """
  def delete_user_meals_in_date_range(
        user_id,
        %Date{} = start_date,
        %Date{} = end_date,
        opts \\ []
      ) do
    range_start = NaiveDateTime.new!(start_date, ~T[00:00:00])
    range_end = NaiveDateTime.new!(end_date, ~T[23:59:59])

    ids_query =
      from(m in UserMeal,
        as: :m,
        where:
          m.user_id == ^user_id and m.start_dt >= ^range_start and
            m.start_dt <= ^range_end,
        select: m.id
      )
      |> scope_meals(opts)

    # `keep_eaten: true`: meals the person already marked as eaten are a record
    # and stay (with their consumption rows). Only for callers that then skip
    # the slots those meals hold (`copy_days/6`): a writer that fills every
    # slot (AI replace-week, blueprint import) would put a second meal next to
    # the eaten one.
    ids_query =
      if Keyword.get(opts, :keep_eaten, false),
        do:
          from(m in ids_query,
            where:
              not exists(
                from c in ConsumeRecipeUserMeal, where: c.user_meal_id == parent_as(:m).id
              )
          ),
        else: ids_query

    {:ok, count} =
      Repo.transaction(fn ->
        ids = Repo.all(ids_query)

        from(c in ConsumeRecipeUserMeal, where: c.user_meal_id in ^ids)
        |> Repo.delete_all()

        {deleted, _} = from(m in UserMeal, where: m.id in ^ids) |> Repo.delete_all()
        deleted
      end)

    count
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking user_meal changes.

  ## Examples

      iex> change_user_meal(user_meal)
      %Ecto.Changeset{data: %UserMeal{}}

  """
  def change_user_meal(%UserMeal{} = user_meal, attrs \\ %{}) do
    UserMeal.changeset(user_meal, attrs)
  end

  ## ----------------------------------- Day notes ------------------------------------------

  alias Mehungry.History.DayNote

  @doc """
  The user's note for a single day, or `nil` when none exists.
  """
  def get_day_note(user_id, %Date{} = date) do
    Repo.get_by(DayNote, user_id: user_id, date: date)
  end

  @doc """
  All of a user's day notes in `[first, last]` as a `%{Date => body}` map, so the
  calendar can load a whole week's notes in one query (no N+1 over the 7 days).
  """
  def list_day_notes(user_id, %Date{} = first, %Date{} = last) do
    DayNote
    |> where([n], n.user_id == ^user_id and n.date >= ^first and n.date <= ^last)
    |> Repo.all()
    |> Map.new(fn n -> {n.date, n.body} end)
  end

  @doc """
  Upserts the note for `(user_id, date)`. A blank/nil body deletes the row rather
  than storing an empty note, so clearing a note tidies up after itself. Returns
  `{:ok, %DayNote{}}`, `{:ok, nil}` (deleted/no-op), or `{:error, changeset}`.
  """
  def upsert_day_note(user_id, %Date{} = date, body) do
    existing = get_day_note(user_id, date)

    case {existing, blank?(body)} do
      {nil, true} ->
        {:ok, nil}

      {%DayNote{} = note, true} ->
        {:ok, _} = Repo.delete(note)
        {:ok, nil}

      {nil, false} ->
        %DayNote{}
        |> DayNote.changeset(%{user_id: user_id, date: date, body: body})
        |> Repo.insert()

      {%DayNote{} = note, false} ->
        note
        |> DayNote.changeset(%{body: body})
        |> Repo.update()
    end
  end

  defp blank?(nil), do: true
  defp blank?(body) when is_binary(body), do: String.trim(body) == ""
  defp blank?(_), do: false
end
