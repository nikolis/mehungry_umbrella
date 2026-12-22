defmodule Mehungry.MealBlueprints do
  @moduledoc """
  The MealBlueprints context — user-owned meal-plan blueprints.

  A blueprint is a reusable targets document modelling a single **typical day** —
  a generic daily ration with an optional calorie aim and one target row per
  calendar meal slot (`Mehungry.History.MealType.values/0`). It is stored as 7
  identical days so the AI meal planner and calendar import (which produce a full
  week) have the shape they expect; the nutritionist editor authors one day and
  fans it out across the 7 on save. It holds no recipes. See
  `Mehungry.MealBlueprints.Blueprint`.
  """
  import Ecto.Query, warn: false

  alias Mehungry.Repo
  alias Mehungry.History.MealType
  alias Mehungry.Languages.Locale
  alias Mehungry.MealBlueprints.Blueprint
  alias Mehungry.MealBlueprints.BlueprintPlan
  alias Mehungry.MealBlueprints.BlueprintTranslation
  alias Mehungry.MealBlueprints.BlueprintPlanMeal
  alias Mehungry.MealBlueprints.PlanCompatibility
  alias Mehungry.MealBlueprints.UserBlueprint

  @doc "Lists a user's blueprints, most recent first (lightweight — no deep preload)."
  def list_blueprints_for_user(user_id) do
    Repo.all(from(b in Blueprint, where: b.user_id == ^user_id, order_by: [desc: b.inserted_at]))
  end

  @doc """
  A user's blueprints with their full day/meal tree preloaded — the read behind
  `MealBlueprints.DietPatterns.sync_for_user/1`, which needs the content to
  compute each copy's edit signature.
  """
  def list_blueprints_for_sync(user_id) do
    Repo.all(from(b in Blueprint, where: b.user_id == ^user_id, preload: [days: :meals]))
  end

  @doc """
  Sets only the seed-provenance columns (`seeded_pattern_key`, `seed_signature`)
  on a blueprint, bypassing content validation — used to adopt a legacy
  name-matched copy without touching its content. See `DietPatterns`.
  """
  def set_blueprint_provenance(%Blueprint{} = blueprint, pattern_key, seed_signature) do
    blueprint
    |> Ecto.Changeset.change(%{seeded_pattern_key: pattern_key, seed_signature: seed_signature})
    |> Repo.update()
  end

  @doc """
  Fetches one blueprint owned by `user_id`, with its full day/meal tree loaded
  and meals ordered by the canonical slot order (string sort ≠ display order).

  Raises `Ecto.NoResultsError` if it does not exist or belongs to another user.
  """
  def get_blueprint!(user_id, id) do
    Blueprint
    |> Repo.get_by!(id: id, user_id: user_id)
    |> Repo.preload([:condition, days: :meals])
    |> sort_tree()
  end

  # ── read-time localization ───────────────────────────────────────────────────

  @doc """
  Overlays the verified `name`/`description` translation for `locale` onto a
  blueprint, for display in the viewer's language. The source locale
  (`Locale.source/0`, English) and an untranslated blueprint pass through
  unchanged, so callers can apply this unconditionally. Only `"verified"`
  translations are applied — an unreviewed AI draft never reaches a public page.
  """
  def localize_blueprint(%Blueprint{} = blueprint, locale) do
    [blueprint] |> localize_blueprints(locale) |> hd()
  end

  @doc "Bulk `localize_blueprint/2` over a list (one query for the whole list)."
  def localize_blueprints([], _locale), do: []

  def localize_blueprints(blueprints, locale) when is_list(blueprints) do
    if is_nil(locale) or locale == Locale.source() do
      blueprints
    else
      codes = Locale.data_codes(locale)
      ids = Enum.map(blueprints, & &1.id)
      tmap = blueprint_translations_map(ids, codes)
      Enum.map(blueprints, fn bp -> apply_blueprint_translation(bp, Map.get(tmap, bp.id)) end)
    end
  end

  # `%{blueprint_id => BlueprintTranslation}` for a locale's codes (ISO + legacy),
  # verified rows only, preferring the earliest (canonical ISO) code when a
  # blueprint carries more than one.
  defp blueprint_translations_map(ids, codes) do
    rank = codes |> Enum.with_index() |> Map.new()

    from(t in BlueprintTranslation,
      where: t.blueprint_id in ^ids and t.language_name in ^codes and t.status == "verified"
    )
    |> Repo.all()
    |> Enum.reduce(%{}, fn t, acc ->
      r = Map.get(rank, t.language_name, length(codes))

      case Map.get(acc, t.blueprint_id) do
        {best, _} when best <= r -> acc
        _ -> Map.put(acc, t.blueprint_id, {r, t})
      end
    end)
    |> Map.new(fn {id, {_r, t}} -> {id, t} end)
  end

  defp apply_blueprint_translation(blueprint, nil), do: blueprint

  defp apply_blueprint_translation(blueprint, %BlueprintTranslation{} = t) do
    %{
      blueprint
      | name: t.name || blueprint.name,
        description: t.description || blueprint.description
    }
  end

  # ── public / shared reads ────────────────────────────────────────────────────

  @doc """
  Fetches a **public** blueprint by its slug, with its full day/meal tree, owner
  and condition loaded — the read behind the public preview page. Raises
  `Ecto.NoResultsError` for a missing or private blueprint.
  """
  def get_public_blueprint_by_slug!(slug) do
    Blueprint
    |> Repo.get_by!(slug: slug, visibility: "public")
    |> Repo.preload([:condition, [user: :professional_profile], days: :meals])
    |> sort_tree()
  end

  @doc """
  Fetches a blueprint by slug for **matching** (REST `?blueprint_slug=`): a public
  blueprint, or — when `user_id` is given — one that user owns (so a nutritionist
  can match foods against their own private blueprint). Loads only `:condition`
  plus the struct's target arrays (matching reads no day tree). Returns `nil` for
  an unknown/forbidden slug so the enrichment degrades silently.
  """
  def get_blueprint_by_slug(slug, user_id \\ nil)

  def get_blueprint_by_slug(slug, nil) when is_binary(slug) do
    Blueprint
    |> where([b], b.slug == ^slug and b.visibility == "public")
    |> Repo.one()
    |> maybe_preload_condition()
  end

  def get_blueprint_by_slug(slug, user_id) when is_binary(slug) do
    Blueprint
    |> where([b], b.slug == ^slug and (b.visibility == "public" or b.user_id == ^user_id))
    |> Repo.one()
    |> maybe_preload_condition()
  end

  defp maybe_preload_condition(nil), do: nil
  defp maybe_preload_condition(%Blueprint{} = blueprint), do: Repo.preload(blueprint, :condition)

  @doc """
  Lists public blueprints newest-first for the browse grid, condition/owner
  preloaded and `plans_count` populated. Options: `:limit`, `:offset`.
  """
  def list_public_blueprints(opts \\ []) do
    Blueprint
    |> where([b], b.visibility == "public")
    |> order_by([b], desc: b.inserted_at)
    |> maybe_limit(opts)
    |> Repo.all()
    |> Repo.preload([:condition, user: :professional_profile])
    |> put_plans_count()
  end

  @doc """
  A user's **public** blueprints, newest-first, condition/owner + `plans_count`
  loaded — the "meal blueprints" section on their public nutritionist page.
  """
  def list_public_blueprints_for_user(user_id) do
    Blueprint
    |> where([b], b.visibility == "public" and b.user_id == ^user_id)
    |> order_by([b], desc: b.inserted_at)
    |> Repo.all()
    |> Repo.preload([:condition, user: :professional_profile])
    |> put_plans_count()
  end

  @doc "Public blueprints whose name matches `term` (case-insensitive), newest first."
  def search_public_blueprints(term, opts \\ [])

  def search_public_blueprints(term, opts) when is_binary(term) do
    trimmed = String.trim(term)

    if trimmed == "" do
      list_public_blueprints(opts)
    else
      pattern = "%#{trimmed}%"

      Blueprint
      |> where([b], b.visibility == "public" and ilike(b.name, ^pattern))
      |> order_by([b], desc: b.inserted_at)
      |> maybe_limit(opts)
      |> Repo.all()
      |> Repo.preload([:condition, user: :professional_profile])
      |> put_plans_count()
    end
  end

  def search_public_blueprints(_term, opts), do: list_public_blueprints(opts)

  @doc """
  Maps every **public** blueprint's normalized name (trimmed, down-cased) to its
  slug. Used to linkify a dietary-pattern recommendation — e.g. an "encourage:
  Mediterranean diet" row on a condition page — to its public blueprint preview,
  matching case-insensitively on the displayed title. Returns
  `%{normalized_name => slug}`.
  """
  def public_blueprint_name_index do
    Blueprint
    |> where([b], b.visibility == "public")
    |> select([b], {fragment("lower(btrim(?))", b.name), b.slug})
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  The completed generation runs attached to a **public** blueprint (for the
  preview page), each with its plan meals preloaded — not owner-scoped.
  """
  def list_public_plans_for_blueprint(blueprint_id) do
    plans =
      Repo.all(
        from(p in BlueprintPlan,
          where: p.blueprint_id == ^blueprint_id and p.status == "completed",
          order_by: [desc: p.inserted_at]
        )
      )

    Enum.map(plans, fn plan -> %{plan | meals: list_plan_meals(plan.id)} end)
  end

  @doc """
  Resolves a blueprint a `user_id` may **generate a personal plan from**: one they
  own, one they've saved, or any public blueprint. Loads the tree + condition.
  Raises `Ecto.NoResultsError` otherwise (e.g. a foreign private blueprint).
  """
  def get_blueprint_for_generation(user_id, id) do
    saved_ids = list_saved_blueprint_ids_for_user(user_id)

    Blueprint
    |> where([b], b.id == ^id)
    |> where([b], b.user_id == ^user_id or b.visibility == "public" or b.id in ^saved_ids)
    |> Repo.one!()
    |> Repo.preload([:condition, days: :meals])
    |> sort_tree()
  end

  defp maybe_limit(query, opts) do
    query
    |> then(fn q -> if l = opts[:limit], do: limit(q, ^l), else: q end)
    |> then(fn q -> if o = opts[:offset], do: offset(q, ^o), else: q end)
  end

  # Batch-count completed plans per blueprint and stamp the virtual field, so the
  # browse grid avoids an N+1.
  defp put_plans_count([]), do: []

  defp put_plans_count(blueprints) do
    ids = Enum.map(blueprints, & &1.id)

    counts =
      Repo.all(
        from(p in BlueprintPlan,
          where: p.blueprint_id in ^ids and p.status == "completed",
          group_by: p.blueprint_id,
          select: {p.blueprint_id, count(p.id)}
        )
      )
      |> Map.new()

    Enum.map(blueprints, fn b -> %{b | plans_count: Map.get(counts, b.id, 0)} end)
  end

  # ── saved blueprints (profile) ───────────────────────────────────────────────

  @doc "Saves a blueprint to a user's profile (idempotent on the unique index)."
  def save_blueprint_for_user(user_id, blueprint_id) do
    %UserBlueprint{}
    |> UserBlueprint.changeset(%{user_id: user_id, blueprint_id: blueprint_id})
    |> Repo.insert(on_conflict: :nothing)
  end

  @doc "Removes a saved blueprint from a user's profile."
  def remove_saved_blueprint_for_user(user_id, blueprint_id) do
    from(ub in UserBlueprint,
      where: ub.user_id == ^user_id and ub.blueprint_id == ^blueprint_id
    )
    |> Repo.delete_all()
  end

  @doc "A user's saved blueprints, newest-saved first, condition/owner + `plans_count` loaded."
  def list_saved_blueprints_for_user(user_id) do
    Repo.all(
      from(ub in UserBlueprint,
        where: ub.user_id == ^user_id,
        order_by: [desc: ub.inserted_at],
        join: b in assoc(ub, :blueprint),
        select: b
      )
    )
    |> Repo.preload([:condition, user: :professional_profile])
    |> put_plans_count()
  end

  @doc "The blueprint ids a user has saved."
  def list_saved_blueprint_ids_for_user(user_id) do
    Repo.all(from(ub in UserBlueprint, where: ub.user_id == ^user_id, select: ub.blueprint_id))
  end

  @doc "True if `user_id` has saved `blueprint_id`."
  def blueprint_saved?(user_id, blueprint_id) do
    Repo.exists?(
      from(ub in UserBlueprint,
        where: ub.user_id == ^user_id and ub.blueprint_id == ^blueprint_id
      )
    )
  end

  @doc """
  The bioactive-compound **names** a condition recommends, bucketed by direction
  (via `Health.CompoundRecommendation`) — used to auto-suggest day-level compounds
  when a blueprint's disease is selected. `encourage` → `:required`;
  `avoid`/`limit`/`caution` → `:avoid`; `monitor` is ignored. Returns
  `%{required: [], avoid: []}` for a nil id.
  """
  def recommended_compounds_for_condition(nil), do: %{required: [], avoid: []}

  def recommended_compounds_for_condition(condition_id) do
    condition_id
    |> Mehungry.Health.recommendations_for_condition()
    |> Enum.reduce(%{required: [], avoid: []}, fn rec, acc ->
      case rec.recommendation do
        "encourage" ->
          Map.update!(acc, :required, &(&1 ++ [rec.compound.name]))

        d when d in ["avoid", "limit", "caution"] ->
          Map.update!(acc, :avoid, &(&1 ++ [rec.compound.name]))

        _ ->
          acc
      end
    end)
    |> Map.new(fn {k, names} -> {k, Enum.uniq(names)} end)
  end

  @doc """
  The **nutrient names** a condition recommends, bucketed by direction (via
  `Health.NutrientRecommendation`) — the nutrient sibling of
  `recommended_compounds_for_condition/1`, used to auto-suggest the blueprint's
  `required_nutrients`/`avoid_nutrients` when a disease is selected. `encourage` →
  `:required`; `avoid`/`limit`/`caution` → `:avoid`; `monitor` ignored. Returns
  `%{required: [], avoid: []}` for a nil id.
  """
  def recommended_nutrients_for_condition(nil), do: %{required: [], avoid: []}

  def recommended_nutrients_for_condition(condition_id) do
    condition_id
    |> Mehungry.Health.nutrient_recommendations_for_condition()
    |> Enum.reduce(%{required: [], avoid: []}, fn rec, acc ->
      case rec.recommendation do
        "encourage" ->
          Map.update!(acc, :required, &(&1 ++ [rec.nutrient_name]))

        d when d in ["avoid", "limit", "caution"] ->
          Map.update!(acc, :avoid, &(&1 ++ [rec.nutrient_name]))

        _ ->
          acc
      end
    end)
    |> Map.new(fn {k, names} -> {k, Enum.uniq(names)} end)
  end

  @doc "Builds a `Blueprint` changeset."
  def change_blueprint(%Blueprint{} = blueprint, attrs \\ %{}) do
    Blueprint.changeset(blueprint, attrs)
  end

  @doc "Creates a blueprint from `attrs` (typically `default_blueprint_attrs/2`)."
  def create_blueprint(attrs) do
    %Blueprint{}
    |> Blueprint.changeset(attrs)
    |> Repo.insert()
  end

  @doc "Updates a blueprint (nested days/meals cast through the changeset)."
  def update_blueprint(%Blueprint{} = blueprint, attrs) do
    Mehungry.Repo.transact(fn _repo ->
      changeset =
        blueprint
        |> Blueprint.changeset(attrs)

      case Repo.update(changeset) do
        {:ok, blueprint} ->
          blueprint = Repo.preload(blueprint, :plans)

          Enum.each(blueprint.plans, fn plan ->
            compatibility = plan_compatibility(plan.user_id, blueprint.id, plan.id)

            plan
            |> BlueprintPlan.changeset(%{compatibility: compatibility})
            |> Repo.update()
          end)

          {:ok, blueprint}

        {:error, error} ->
          {:error, error}
      end
    end)
  end

  @doc "Deletes a blueprint; child days/meals cascade at the DB level."
  def delete_blueprint(%Blueprint{} = blueprint) do
    Repo.delete(blueprint)
  end

  @doc """
  Deep-copies a blueprint (new rows throughout), defaulting the name to
  "Copy of <name>". Keeps the same owner unless overridden.
  """
  def duplicate_blueprint(%Blueprint{} = blueprint, overrides \\ %{}) do
    source = get_blueprint!(blueprint.user_id, blueprint.id)

    attrs = %{
      user_id: source.user_id,
      condition_id: source.condition_id,
      name: Map.get(overrides, :name, "Copy of #{source.name}"),
      description: source.description,
      required_nutrients: source.required_nutrients,
      avoid_nutrients: source.avoid_nutrients,
      required_nutrient_pcts: source.required_nutrient_pcts,
      avoid_nutrient_pcts: source.avoid_nutrient_pcts,
      required_nutrient_modes: source.required_nutrient_modes,
      avoid_nutrient_modes: source.avoid_nutrient_modes,
      required_compounds: source.required_compounds,
      avoid_compounds: source.avoid_compounds,
      preferred_foods: source.preferred_foods,
      avoid_foods: source.avoid_foods,
      required_hashtags: source.required_hashtags,
      days: Enum.map(source.days, &day_to_attrs/1)
    }

    create_blueprint(attrs)
  end

  @doc """
  Builds the canonical empty skeleton: exactly 7 days × one target row per
  `MealType.values/0`, ready to pass to `create_blueprint/1`. The single source
  of the 7×5 grid shape.
  """
  def default_blueprint_attrs(user_id, name) do
    %{
      user_id: user_id,
      name: name,
      required_nutrients: [],
      avoid_nutrients: [],
      required_compounds: [],
      avoid_compounds: [],
      preferred_foods: [],
      avoid_foods: [],
      required_hashtags: [],
      days:
        for day_index <- 1..7 do
          %{
            day_index: day_index,
            meals:
              for meal_type <- MealType.values() do
                %{meal_type: meal_type}
              end
          }
        end
    }
  end

  @doc """
  Serializes a loaded blueprint into a plain nested map of primitives, so the
  AI layer can read its targets without depending on the Ecto structs.
  """
  def to_targets_map(%Blueprint{} = blueprint) do
    blueprint = sort_tree(blueprint)

    %{
      name: blueprint.name,
      description: blueprint.description,
      condition: condition_name(blueprint),
      required_nutrients: blueprint.required_nutrients,
      avoid_nutrients: blueprint.avoid_nutrients,
      required_nutrient_pcts: blueprint.required_nutrient_pcts,
      avoid_nutrient_pcts: blueprint.avoid_nutrient_pcts,
      required_nutrient_modes: blueprint.required_nutrient_modes,
      avoid_nutrient_modes: blueprint.avoid_nutrient_modes,
      required_compounds: blueprint.required_compounds,
      avoid_compounds: blueprint.avoid_compounds,
      preferred_foods: blueprint.preferred_foods,
      avoid_foods: blueprint.avoid_foods,
      required_hashtags: blueprint.required_hashtags,
      days:
        Enum.map(blueprint.days, fn day ->
          %{
            day_index: day.day_index,
            total_calorie_target: day.total_calorie_target,
            meals:
              Enum.map(day.meals, fn meal ->
                %{
                  meal_type: meal.meal_type,
                  protein_pct: meal.protein_pct,
                  carbs_pct: meal.carbs_pct,
                  fats_pct: meal.fats_pct,
                  note: meal.note
                }
              end)
          }
        end)
    }
  end

  # ── generated plans ─────────────────────────────────────────────────────────

  @doc """
  A free-text preferences string distilled from a blueprint's targets, fed to
  the AI meal planner as the guiding brief (the planner reads free-text, not the
  structured tree yet).
  """
  def blueprint_preferences(%Blueprint{} = blueprint) do
    blueprint = Repo.preload(blueprint, [:condition, days: :meals])

    [
      "Follow the meal blueprint \"#{blueprint.name}\".",
      blueprint.description,
      blueprint.condition && "Health condition to respect: #{blueprint.condition.name}.",
      macro_line(blueprint),
      tag_line("Prefer nutrients", blueprint.required_nutrients),
      tag_line("Avoid nutrients", blueprint.avoid_nutrients),
      tag_line("Prefer bioactive compounds", blueprint.required_compounds),
      tag_line("Avoid bioactive compounds", blueprint.avoid_compounds),
      tag_line("Preferred foods", blueprint.preferred_foods),
      tag_line("Avoid foods", blueprint.avoid_foods)
    ]
    |> Enum.reject(&(is_nil(&1) or &1 == ""))
    |> Enum.join(" ")
  end

  defp tag_line(_label, []), do: nil
  defp tag_line(_label, nil), do: nil
  defp tag_line(label, tags), do: "#{label}: #{Enum.join(tags, ", ")}."

  # A one-line macro-balance target distilled from the blueprint's per-meal
  # splits (protein/carbs/fats as % of energy). Diet patterns carry a deliberate
  # split (keto ~75% fat, high-protein ~40% protein) that the free-text brief is
  # the *only* channel to reach the planner — the agent reads the brief, not the
  # structured day/meal tree. Omitted for a neutral/default 30/40/30 split so a
  # plain "balanced" blueprint isn't given a redundant (or misleading) macro cue.
  defp macro_line(%Blueprint{days: days}) when is_list(days) do
    meals =
      Enum.flat_map(days, fn
        %{meals: m} when is_list(m) -> m
        _ -> []
      end)

    case macro_average(meals) do
      {30, 40, 30} ->
        nil

      {p, c, f} ->
        "Target macro balance: about #{p}% of calories from protein, " <>
          "#{c}% from carbs, #{f}% from fat."

      nil ->
        nil
    end
  end

  defp macro_line(_), do: nil

  defp macro_average([]), do: nil

  defp macro_average(meals) do
    n = length(meals)
    avg = fn f -> round(Enum.sum(Enum.map(meals, f)) / n) end
    {avg.(&(&1.protein_pct || 0)), avg.(&(&1.carbs_pct || 0)), avg.(&(&1.fats_pct || 0))}
  end

  @doc "Records a new (in-flight) generation run for a blueprint."
  def create_plan(attrs) do
    %BlueprintPlan{}
    |> BlueprintPlan.changeset(attrs)
    |> Repo.insert()
  end

  @doc "Updates a generation-run row (status, meals_count, error)."
  def update_plan(%BlueprintPlan{} = plan, attrs) do
    Mehungry.Repo.transact(fn _repo ->
      changeset =
        plan
        |> BlueprintPlan.changeset(attrs)

      case Repo.update(changeset) do
        {:ok, plan} ->
          compatibility = plan_compatibility(plan.user_id, plan.blueprint_id, plan.id)

          plan
          |> BlueprintPlan.changeset(%{compatibility: compatibility})
          |> Repo.update()

        {:error, error} ->
          {:error, error}
      end
    end)
  end

  @doc "Deletes a generation-run row; its calendar meals stay (FK nilifies)."
  def delete_plan(%BlueprintPlan{} = plan), do: Repo.delete(plan)

  @doc "Owner-scoped fetch of a generation run."
  def get_plan!(user_id, id) do
    Repo.get_by!(BlueprintPlan, id: id, user_id: user_id)
  end

  @doc "Owner-scoped fetch of a generation run."
  def get_plan!(id) do
    Repo.get_by!(BlueprintPlan, id: id)
  end

  @doc """
  The generation runs for one blueprint, newest first, each with its
  (calendar-independent) plan meals preloaded and sorted by day + slot for the
  accordion. These are `BlueprintPlanMeal` rows — nothing on the calendar until
  the plan is imported.
  """
  def list_plans_for_blueprint(user_id, blueprint_id) do
    plans =
      Repo.all(
        from(p in BlueprintPlan,
          where: p.user_id == ^user_id and p.blueprint_id == ^blueprint_id,
          order_by: [desc: p.inserted_at]
        )
      )

    Enum.map(plans, fn plan -> %{plan | meals: list_plan_meals(plan.id)} end)
  end

  @doc "A plan's `BlueprintPlanMeal` rows, recipe + ingredient children loaded, day+slot ordered."
  def list_plan_meals(plan_id) do
    order = MealType.values() |> Enum.with_index() |> Map.new()

    Repo.all(
      from(m in BlueprintPlanMeal,
        where: m.blueprint_plan_id == ^plan_id,
        preload: [:recipe, ingredients: [:ingredient, :measurement_unit, :ingredient_portion]]
      )
    )
    |> Enum.sort_by(fn m -> {m.day_index, Map.get(order, m.meal_type, 99)} end)
  end

  @doc """
  Like `list_plan_meals/1` but with the deeper preload the compatibility analyzer
  needs — each recipe's `recipe_ingredients` (with their ingredient) so a meal's
  bioactive compounds can be resolved. Kept separate so the accordion's display
  query stays lightweight.
  """
  def list_plan_meals_with_ingredients(plan_id) do
    order = MealType.values() |> Enum.with_index() |> Map.new()

    Repo.all(
      from(m in BlueprintPlanMeal,
        where: m.blueprint_plan_id == ^plan_id,
        preload: [
          # ingredient nutrients/portions let PlanCompatibility build whole-food
          # ingredient meals' nutrient trees the same way recipes do.
          ingredients: [
            ingredient: [
              :ingredient_portions,
              ingredient_nutrients: [nutrient: :measurement_unit]
            ]
          ],
          recipe: [recipe_ingredients: :ingredient]
        ]
      )
    )
    |> Enum.sort_by(fn m -> {m.day_index, Map.get(order, m.meal_type, 99)} end)
  end

  @doc """
  Analyzes a generated plan against its blueprint's targets, returning the
  per-meal / per-day compatibility report (see
  `Mehungry.MealBlueprints.PlanCompatibility`). `user_id`-scoped: the blueprint is
  loaded through `get_blueprint!/2`.
  """
  def plan_compatibility(user_id, blueprint_id, plan_id) do
    blueprint = get_blueprint!(user_id, blueprint_id)
    PlanCompatibility.analyze(blueprint, list_plan_meals_with_ingredients(plan_id))
  end

  @doc """
  Matches `recipes` against a `blueprint`'s compound + nutrient targets, returning
  `%{recipe_id => %{matches: [entry], violations: [entry]}}`. Each recipe is scored
  as a one-serving meal via `PlanCompatibility.match_recipes/2` (same compound
  resolution and nutrient caloric-share math as `plan_compatibility/3`). Powers the
  mobile REST `blueprint_match` enrichment on recipe detail / feed / search.
  """
  defdelegate match_recipes(blueprint, recipes), to: PlanCompatibility

  @doc """
  Matches `ingredients` against a `blueprint`'s targets, returning
  `%{ingredient_id => %{matches: [entry], violations: [entry]}}`. Compounds resolve
  like recipes/plans; nutrients use the per-100g `Health.NutrientTargets`
  classification (an ingredient has no serving). See
  `PlanCompatibility.match_ingredients/2`.
  """
  defdelegate match_ingredients(blueprint, ingredients), to: PlanCompatibility

  @doc """
  Measures a user's **calendar** week against a `blueprint`'s targets, reusing
  `PlanCompatibility.analyze/2` against the real `History.UserMeal`s in
  `week_start..week_start + 6` (adapted to the analyzer's plan-meal shape). This
  powers the live "how your week measures up" panel on the calendar when a user
  arrives via "Use this blueprint". Returns a week-rollup:

      %{
        week_start: Date.t(),
        week_end: Date.t(),
        days: %{day_index => day_report},                 # per-day breakdown
        days_progress: %{day_index => %{required: [...], avoid: [...]}}, # per-day chips
        required: [%{name: String.t(), met: boolean}],    # week-level goal coverage
        violations: [%{kind:, name:, direction: :avoid}], # deduped avoid hits
        calorie_days_on_target: non_neg_integer,
        calorie_days_with_target: non_neg_integer
      }

  `days`/`required`/`violations` carry the analyzer's native atom keys/values
  (not the string-keyed JSON form the nutritionist library reads back from a
  stored `BlueprintPlan.compatibility`).

  Each logged recipe's energy and nutrients are scaled by its
  `RecipeUserMeal.consume_portions / recipe.servings` (threaded through as the
  pseudo-meal's `consume_portions`), so the week panel matches the calendar's own
  daily nutrition total (`NutrientUtils.consumed_fraction/1`) rather than assuming
  one serving per meal.
  """
  def calendar_progress(user_id, %Blueprint{} = blueprint, %Date{} = week_start) do
    week_end = Date.add(week_start, 6)

    plan_meals =
      user_id
      |> Mehungry.History.list_user_meals_in_range(week_start, week_end)
      |> user_meals_to_plan_meals(week_start)

    report = PlanCompatibility.analyze(blueprint, plan_meals)
    units = nutrient_unit_labels(blueprint)
    avoid = avoid_coverage(blueprint, report, units)

    %{
      week_start: week_start,
      week_end: week_end,
      days: report.days,
      days_progress: day_progress(blueprint, report, units, plan_meals),
      required: required_coverage(blueprint, report, units),
      avoid: avoid,
      violations: Enum.filter(avoid, & &1.flagged),
      calorie_days_on_target: count_days(report, &(&1.calorie_status == :ok)),
      calorie_days_with_target: count_days(report, &(&1.calorie_status != :no_target))
    }
  end

  # Per-day goal/avoid coverage keyed by `day_index` (1..7). Each day's chips
  # should carry *that day's* measures, not the week's — so we re-run the same
  # `required_coverage`/`avoid_coverage` against a report scoped to one day's
  # meals and its own `overall` slice. Covers every blueprint day (empty days
  # included → all goals read unmet).
  defp day_progress(blueprint, report, units, plan_meals) do
    meal_ids_by_day = Enum.group_by(plan_meals, & &1.day_index, & &1.id)
    overall_by_day = Map.new(report.overall.days, &{&1.day_index, &1})

    Map.new(report.days, fn {day_index, _day_report} ->
      scoped = %{
        meals: Map.take(report.meals, Map.get(meal_ids_by_day, day_index, [])),
        overall: scoped_overall(Map.get(overall_by_day, day_index))
      }

      {day_index,
       %{
         required: required_coverage(blueprint, scoped, units),
         avoid: avoid_coverage(blueprint, scoped, units)
       }}
    end)
  end

  # A single day's `overall` slice in the shape the coverage helpers read
  # (`overall_nutrient_pct/amount/day_amounts`). `days` holds just this day so
  # amount-mode per-day checks evaluate against it alone.
  defp scoped_overall(nil), do: %{nutrient_grams: %{}, total_kcal: 0, days: []}

  defp scoped_overall(day),
    do: %{nutrient_grams: day.nutrient_grams, total_kcal: day.total_kcal, days: [day]}

  # Flattens a week of `UserMeal`s into the plain-map "plan meal" shape
  # `PlanCompatibility.analyze/2` reads. A `UserMeal` may carry several recipes
  # and several logged ingredients, so each recipe becomes its own pseudo-meal and
  # the ingredients collapse into one; all share the meal's relative `day_index`
  # (1..7 from `week_start`). Synthetic sequential `:id`s satisfy the analyzer's
  # per-meal keying.
  defp user_meals_to_plan_meals(user_meals, week_start) do
    user_meals
    |> Enum.flat_map(&expand_user_meal(&1, week_start))
    |> Enum.with_index(1)
    |> Enum.map(fn {meal, idx} -> Map.put(meal, :id, idx) end)
  end

  defp expand_user_meal(meal, week_start) do
    day_index = Date.diff(NaiveDateTime.to_date(meal.start_dt), week_start) + 1

    if day_index in 1..7 do
      recipe_meals =
        Enum.map(meal.recipe_user_meals, fn rum ->
          %{
            day_index: day_index,
            meal_type: meal.meal_type,
            recipe_id: rum.recipe_id,
            recipe: rum.recipe,
            # Thread the logged servings so PlanCompatibility scales this recipe
            # by consume_portions / servings — exactly as the calendar's own
            # daily total does (see `NutrientUtils.consumed_fraction/1`).
            consume_portions: rum.consume_portions,
            ingredients: []
          }
        end)

      ingredient_meals =
        case meal.ingredient_user_meals do
          [] ->
            []

          iums ->
            [
              %{
                day_index: day_index,
                meal_type: meal.meal_type,
                recipe_id: nil,
                recipe: nil,
                ingredients: Enum.map(iums, &ium_to_ingredient/1)
              }
            ]
        end

      recipe_meals ++ ingredient_meals
    else
      []
    end
  end

  defp ium_to_ingredient(ium) do
    %{
      ingredient_id: ium.ingredient_id,
      ingredient: ium.ingredient,
      quantity: ium.quantity,
      measurement_unit_id: ium.measurement_unit_id,
      ingredient_portion_id: ium.ingredient_portion_id
    }
  end

  # Week-level required coverage. Compounds are presence-based (a required token is
  # "met" if it surfaces as a match in any meal's report — family matches carry the
  # family label, which equals the token). Nutrients are `met` when they clear their
  # threshold and carry mode-specific `pct`/`amount` + `target` (+ `unit`) for
  # display.
  defp required_coverage(blueprint, report, units) do
    met_compounds =
      report.meals
      |> Map.values()
      |> Enum.flat_map(& &1.matches)
      |> Enum.filter(&(&1.kind == :compound))
      |> MapSet.new(&String.downcase(&1.name))

    compound_coverage =
      (blueprint.required_compounds || [])
      |> Enum.map(fn token ->
        %{name: token, met: MapSet.member?(met_compounds, String.downcase(token))}
      end)

    nutrient_coverage =
      Enum.map(blueprint.required_nutrients || [], fn name ->
        nutrient_week_entry(:required, name, blueprint, report, units)
      end)

    Enum.uniq_by(compound_coverage ++ nutrient_coverage, & &1.name)
  end

  # Week-level avoid coverage: every avoid item listed with its status, mirroring
  # `required_coverage` (so the panel always shows what to watch, not only what is
  # currently breached). Compounds are `flagged` when present in any meal; nutrients
  # are `flagged` when they cross their threshold and carry mode-specific display
  # fields. Entries carry `direction: :avoid` so `violations` can be derived.
  defp avoid_coverage(blueprint, report, units) do
    flagged_compounds =
      report.meals
      |> Map.values()
      |> Enum.flat_map(& &1.violations)
      |> Enum.filter(&(&1.kind == :compound))
      |> MapSet.new(&String.downcase(&1.name))

    compound_coverage =
      (blueprint.avoid_compounds || [])
      |> Enum.map(fn token ->
        %{
          name: token,
          direction: :avoid,
          flagged: MapSet.member?(flagged_compounds, String.downcase(token))
        }
      end)

    nutrient_coverage =
      Enum.map(blueprint.avoid_nutrients || [], fn name ->
        nutrient_week_entry(:avoid, name, blueprint, report, units)
      end)

    Enum.uniq_by(compound_coverage ++ nutrient_coverage, & &1.name)
  end

  # Resolves one nutrient's week-level status for the given direction. pct mode uses
  # the week caloric share (scale-invariant); amount mode evaluates the per-day
  # totals (required = every day-with-meals clears the floor; avoid = any day
  # exceeds the ceiling) and reports the min (required) / max (avoid) day total.
  defp nutrient_week_entry(direction, name, blueprint, report, units) do
    %{mode: mode, value: value} =
      PlanCompatibility.nutrient_target(
        nutrient_value_map(blueprint, direction),
        nutrient_mode_map(blueprint, direction),
        name
      )

    {measured, crossed} =
      case mode do
        :pct ->
          pct = PlanCompatibility.overall_nutrient_pct(name, report.overall)
          # Keep one decimal for the *display* so the shown measure never rounds
          # up to look like it meets the target while the (precise) crossing check
          # below says it does not — e.g. a true 1.51% must not read "2% / ≥2%".
          {Float.round(pct, 1),
           PlanCompatibility.nutrient_threshold_crossed?(direction, pct, value)}

        :amount ->
          amounts = PlanCompatibility.overall_nutrient_day_amounts(name, report.overall)
          amount_week_status(direction, amounts, value)
      end

    base =
      case mode do
        :pct ->
          %{
            name: name,
            mode: :pct,
            pct: measured,
            target: value,
            # The current absolute quantity shown next to the % (e.g. "(0.4 g)").
            amount: PlanCompatibility.overall_nutrient_amount(name, report.overall),
            unit: Map.get(units, name)
          }

        :amount ->
          %{
            name: name,
            mode: :amount,
            amount: measured,
            target: value,
            unit: Map.get(units, name),
            # The complementary caloric share, shown next to the amount ("(6%)");
            # 0 for non-energy nutrients (minerals), where it is hidden.
            pct: round(PlanCompatibility.overall_nutrient_pct(name, report.overall))
          }
      end

    status_key(direction, base, crossed)
  end

  # required → floor across every day with meals; avoid → ceiling on any day.
  defp amount_week_status(_direction, [], _value), do: {0, false}

  defp amount_week_status(:required, amounts, value),
    do: {round(Enum.min(amounts)), Enum.all?(amounts, &(&1 >= value))}

  defp amount_week_status(:avoid, amounts, value),
    do: {round(Enum.max(amounts)), Enum.any?(amounts, &(&1 > value))}

  defp status_key(:required, base, crossed), do: Map.put(base, :met, crossed)

  defp status_key(:avoid, base, crossed),
    do: base |> Map.put(:flagged, crossed) |> Map.put(:direction, :avoid)

  defp nutrient_value_map(blueprint, :required), do: blueprint.required_nutrient_pcts
  defp nutrient_value_map(blueprint, :avoid), do: blueprint.avoid_nutrient_pcts
  defp nutrient_mode_map(blueprint, :required), do: blueprint.required_nutrient_modes
  defp nutrient_mode_map(blueprint, :avoid), do: blueprint.avoid_nutrient_modes

  # Short unit label (e.g. "mg") for every nutrient the blueprint references, for
  # amount-mode display. One query; ambiguous name→unit picks the first.
  defp nutrient_unit_labels(blueprint) do
    names =
      ((blueprint.required_nutrients || []) ++ (blueprint.avoid_nutrients || []))
      |> Enum.uniq()

    direct = Mehungry.Food.nutrient_unit_labels(names)

    # Blueprint goals use canonical labels ("Fiber", "Omega-3") that rarely match
    # a raw USDA `Nutrient.name` verbatim; fill any misses via normalized lookup
    # so amount-mode chips read "≥25 g" rather than a bare "≥25".
    case Enum.reject(names, &Map.has_key?(direct, &1)) do
      [] -> direct
      missing -> Map.merge(Mehungry.Food.nutrient_unit_labels_normalized(missing), direct)
    end
  end

  defp count_days(report, pred) do
    report.days |> Map.values() |> Enum.count(pred)
  end

  @doc """
  Owner-scoped fetch of a single plan meal (joined through its plan's `user_id`),
  recipe/ingredient/unit preloaded. Raises if it belongs to another user.
  """
  def get_plan_meal!(user_id, plan_meal_id) do
    Repo.one!(
      from(m in BlueprintPlanMeal,
        join: p in assoc(m, :blueprint_plan),
        where: m.id == ^plan_meal_id and p.user_id == ^user_id,
        preload: [:recipe, ingredients: [:ingredient, :measurement_unit, :ingredient_portion]]
      )
    )
  end

  @doc "Builds a `BlueprintPlanMeal` changeset (for the plan-meal edit form)."
  def change_plan_meal(%BlueprintPlanMeal{} = plan_meal, attrs \\ %{}) do
    BlueprintPlanMeal.changeset(plan_meal, attrs)
  end

  @doc """
  Updates a generated plan meal — the nutritionist swapping a slot's recipe or
  ingredient / adjusting portions. `attrs` should set exactly one of the
  recipe/ingredient sides (the XOR is re-validated); clear the other side by
  passing `nil`.
  """
  def update_plan_meal(%BlueprintPlanMeal{} = plan_meal, attrs) do
    Mehungry.Repo.transact(fn _repo ->
      result =
        plan_meal
        |> BlueprintPlanMeal.changeset(attrs)
        |> Repo.update()

      case result do
        {:ok, meal} ->
          plan = Mehungry.MealBlueprints.get_plan!(meal.blueprint_plan_id)

          # {:ok, plan} = Repo.update(changeset)
          compatibility = plan_compatibility(plan.user_id, plan.blueprint_id, plan.id)

          {:ok, plan} =
            plan
            |> BlueprintPlan.changeset(%{compatibility: compatibility})
            |> Repo.update()

          {:ok, {meal, plan}}

        {:error, err} ->
          {:error, err}
      end
    end)
  end

  @doc "Deletes a single plan meal (removes that slot from the generated plan)."
  def delete_plan_meal(%BlueprintPlanMeal{} = plan_meal), do: Repo.delete(plan_meal)

  @doc """
  Stores a generated plan's normalized entries (from
  `MealPlanGenerator.generate_entries/5`) as independent `BlueprintPlanMeal` rows
  and marks the plan completed. Does **not** touch the calendar.
  """
  def store_plan_meals(%BlueprintPlan{} = plan, entries) do
    Enum.each(entries, fn entry ->
      entry
      |> plan_meal_rows(plan.id)
      |> Enum.each(fn attrs ->
        %BlueprintPlanMeal{} |> BlueprintPlanMeal.changeset(attrs) |> Repo.insert()
      end)
    end)

    update_plan(plan, %{status: "completed", meals_count: length(entries)})
  end

  # A generated meal holds items (`MealPlanCore.entry_items/1`): recipes and/or
  # ingredients. A `BlueprintPlanMeal` row holds one recipe plus any number of
  # ingredients, so a meal becomes one row per recipe for the same (day, slot) —
  # the main recipe carries the meal's ingredients, a Lunch salad / dessert gets a
  # row of its own. Every plan reader already treats several rows in one cell as
  # parts of that meal (the same way a calendar meal with several recipes is read).
  # A leftover recipe (eats that day's Lunch) is stored with cooking_portions 0
  # (normalization sets it), which the calendar import reads back as cooking: false.
  defp plan_meal_rows(entry, plan_id) do
    {recipes, ingredients} =
      entry
      |> Mehungry.AI.Agents.MealPlanCore.entry_items()
      |> Enum.split_with(&is_integer(Map.get(&1, :recipe_id)))

    base = %{blueprint_plan_id: plan_id, day_index: entry.day_index, meal_type: entry.meal_type}
    ingredient_attrs = Enum.map(ingredients, &plan_ingredient_attrs/1)

    case Enum.sort_by(recipes, &(Map.get(&1, :part, "main") != "main")) do
      [] ->
        [Map.put(base, :ingredients, ingredient_attrs)]

      [main | extras] ->
        [
          Map.merge(base, %{
            recipe_id: main.recipe_id,
            cooking_portions: Map.get(main, :cooking_portions),
            ingredients: ingredient_attrs
          })
          | Enum.map(extras, fn r ->
              Map.merge(base, %{
                recipe_id: r.recipe_id,
                cooking_portions: Map.get(r, :cooking_portions),
                ingredients: []
              })
            end)
        ]
    end
  end

  defp plan_ingredient_attrs(item) do
    %{
      ingredient_id: item.ingredient_id,
      quantity: Map.get(item, :quantity),
      measurement_unit_id: Map.get(item, :measurement_unit_id),
      ingredient_portion_id: Map.get(item, :ingredient_portion_id)
    }
  end

  @doc """
  Saves a client's calendar week (from `week`, a Monday, for 7 days) as a new
  template owned by `owner_id` (6-C: "Save this week as a template"): a
  blueprint named `name` with one completed plan holding the week's meals —
  each recipe (a leftover keeps `cooking_portions: 0`) and loose food. A
  recipe that is a client's private adapted copy is saved as its original, so
  the template can be applied to anyone. `opts[:planned_by]` saves only that
  person's untouched meals (`History.list_calendar_user_meals/4`, a client
  without health-data consent).

  `{:ok, %{blueprint: bp, plan: plan}}`, `{:error, :empty_week}` or `{:error, reason}`.
  """
  def save_week_as_template(owner_id, client_id, %Date{} = week, name, opts \\ [])
      when is_binary(name) do
    rows =
      client_id
      |> Mehungry.History.list_calendar_user_meals(week, Date.add(week, 6), opts)
      |> Enum.flat_map(&calendar_meal_rows(&1, week))

    if rows == [] do
      {:error, :empty_week}
    else
      Repo.transaction(fn ->
        with {:ok, blueprint} <- create_blueprint(default_blueprint_attrs(owner_id, name)),
             {:ok, plan} <-
               create_plan(%{
                 name: name,
                 start_date: week,
                 status: "generating",
                 blueprint_id: blueprint.id,
                 user_id: owner_id
               }),
             :ok <- insert_plan_rows(plan, rows),
             {:ok, plan} <-
               update_plan(plan, %{
                 status: "completed",
                 meals_count:
                   rows |> Enum.map(&{&1.day_index, &1.meal_type}) |> Enum.uniq() |> length()
               }) do
          %{blueprint: blueprint, plan: plan}
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      end)
    end
  end

  defp insert_plan_rows(plan, rows) do
    Enum.reduce_while(rows, :ok, fn attrs, :ok ->
      %BlueprintPlanMeal{}
      |> BlueprintPlanMeal.changeset(Map.put(attrs, :blueprint_plan_id, plan.id))
      |> Repo.insert()
      |> case do
        {:ok, _} -> {:cont, :ok}
        {:error, changeset} -> {:halt, {:error, changeset}}
      end
    end)
  end

  # One `BlueprintPlanMeal` row per recipe of a calendar meal (the first carries
  # its loose foods), or one row of foods only — the shape `plan_meal_rows/2`
  # gives a generated meal.
  defp calendar_meal_rows(meal, week) do
    meal_type = if MealType.valid?(meal.meal_type), do: meal.meal_type
    day_index = Date.diff(NaiveDateTime.to_date(meal.start_dt), week) + 1

    if is_nil(meal_type) or day_index not in 1..7 do
      []
    else
      base = %{day_index: day_index, meal_type: meal_type}

      foods =
        for i <- meal.ingredient_user_meals, is_integer(i.ingredient_id) do
          %{
            ingredient_id: i.ingredient_id,
            quantity: i.quantity,
            measurement_unit_id: i.measurement_unit_id,
            ingredient_portion_id: i.ingredient_portion_id
          }
        end

      recipes =
        for r <- meal.recipe_user_meals, id = template_recipe_id(r), is_integer(id) do
          %{
            recipe_id: id,
            cooking_portions: if(r.cooking == false, do: 0, else: r.cooking_portions || 2)
          }
        end

      case recipes do
        [] when foods == [] ->
          []

        [] ->
          [Map.put(base, :ingredients, foods)]

        [first | rest] ->
          [
            Map.merge(base, Map.put(first, :ingredients, foods))
            | Enum.map(rest, &Map.merge(base, Map.put(&1, :ingredients, [])))
          ]
      end
    end
  end

  defp template_recipe_id(%{recipe: %{meal_only: true, adapted_from_recipe_id: original}})
       when is_integer(original),
       do: original

  defp template_recipe_id(%{recipe_id: id}), do: id

  @doc "True once a plan has been imported to the calendar at least once."
  def plan_imported?(%BlueprintPlan{imported_at: imported_at}), do: not is_nil(imported_at)

  @doc """
  Materializes an (owner-scoped) plan onto the calendar starting at `start_date`:
  each `BlueprintPlanMeal` becomes a `History.UserMeal` (tagged with
  `blueprint_plan_id`) on `start_date + day_index - 1`.

  A plan always spans 7 days, so the whole `start_date..start_date + 6` week is
  **cleared first** — any existing meals in that span are deleted before the new
  plan is written (the plan overwrites the week rather than piling onto it).
  Re-import is allowed. Sets `imported_at`. Returns
  `{:ok, created_count, skipped_count, deleted_count}`.

  `opts[:planned_by]` clears only that person's untouched meals
  (`History.delete_user_meals_in_date_range/4`): a nutritionist who cannot see
  a client's own meals (no health-data consent) never deletes them, and the
  plan's meals then sit beside them.
  """
  def import_plan_to_calendar(user_id, %BlueprintPlan{} = plan, start_date, opts \\ []) do
    end_date = Date.add(start_date, 6)

    deleted =
      Mehungry.History.delete_user_meals_in_date_range(
        user_id,
        start_date,
        end_date,
        Keyword.take(opts, [:planned_by])
      )

    results =
      plan.id
      |> list_plan_meals()
      |> Enum.map(&import_plan_meal(&1, user_id, plan.id, start_date, opts))

    created = Enum.count(results, &match?({:ok, _}, &1))
    skipped = Enum.count(results, &match?({:error, _}, &1))

    update_plan(plan, %{imported_at: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)})

    {:ok, created, skipped, deleted}
  end

  # `opts[:added_by]`: who put it on the calendar (the person, or their
  # nutritionist) — see `History.create_user_meal/2`.
  defp import_plan_meal(%BlueprintPlanMeal{} = m, user_id, plan_id, start_date, opts) do
    date = Date.add(start_date, m.day_index - 1)
    dt = NaiveDateTime.new!(date, MealType.slot_time(m.meal_type))

    %{
      title: MealType.label(m.meal_type),
      meal_type: m.meal_type,
      start_dt: dt,
      user_id: user_id,
      blueprint_plan_id: plan_id
    }
    |> Map.merge(import_recipe_attrs(m))
    |> Map.merge(import_ingredient_attrs(m))
    |> Mehungry.History.create_user_meal(added_by: Keyword.get(opts, :added_by))
  end

  defp import_recipe_attrs(%BlueprintPlanMeal{recipe_id: recipe_id} = m)
       when not is_nil(recipe_id) do
    %{
      recipe_user_meals: [
        %{
          recipe_id: recipe_id,
          cooking_portions: m.cooking_portions || 2,
          consume_portions: 1,
          # A stored plan marks a leftover meal (eats that day's Lunch) with
          # cooking_portions 0 — see `plan_meal_rows/2`.
          cooking: m.cooking_portions != 0
        }
      ]
    }
  end

  defp import_recipe_attrs(_m), do: %{}

  defp import_ingredient_attrs(%BlueprintPlanMeal{ingredients: ingredients})
       when is_list(ingredients) and ingredients != [] do
    %{
      ingredient_user_meals:
        Enum.map(ingredients, fn ing ->
          %{
            ingredient_id: ing.ingredient_id,
            quantity: ing.quantity || 1.0,
            measurement_unit_id: ing.measurement_unit_id,
            ingredient_portion_id: ing.ingredient_portion_id
          }
        end)
    }
  end

  defp import_ingredient_attrs(_m), do: %{}

  # ── internal ────────────────────────────────────────────────────────────────

  # The condition name if it's loaded, else nil (the assoc may not be preloaded).
  defp condition_name(%Blueprint{condition: %{name: name}}), do: name
  defp condition_name(_), do: nil

  defp day_to_attrs(day) do
    %{
      day_index: day.day_index,
      total_calorie_target: day.total_calorie_target,
      meals: Enum.map(day.meals, &meal_to_attrs/1)
    }
  end

  defp meal_to_attrs(meal) do
    %{
      meal_type: meal.meal_type,
      protein_pct: meal.protein_pct,
      carbs_pct: meal.carbs_pct,
      fats_pct: meal.fats_pct,
      note: meal.note
    }
  end

  # Days come back ordered by day_index (schema preload_order); meals need
  # ordering by the canonical slot sequence in Elixir.
  defp sort_tree(%Blueprint{} = blueprint) do
    order = MealType.values() |> Enum.with_index() |> Map.new()

    days =
      blueprint.days
      |> Enum.sort_by(& &1.day_index)
      |> Enum.map(fn day ->
        %{day | meals: Enum.sort_by(day.meals, &Map.get(order, &1.meal_type, 99))}
      end)

    %{blueprint | days: days}
  end
end
