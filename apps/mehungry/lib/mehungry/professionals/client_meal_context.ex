defmodule Mehungry.Professionals.ClientMealContext do
  @moduledoc """
  The single source of truth for the client brief an AI meal-plan draft is
  tailored to, when a **nutritionist** drafts for a client.

  It merges two sources that hold the same concepts — the client's own
  `Accounts.UserProfile` (diet, calorie target, personal avoid list, lactose)
  and the nutritionist-owned file (`ProfessionalClient` → `ClientIntake` for
  goal/anthropometrics/TDEE/allergies, `ClientCondition` for linked conditions,
  `ConsultationNote` for the latest note) — with one firm rule:

  > Where both sides hold a value for an overlapping field, the **nutritionist's**
  > value is surfaced over the client's self-entered value.

  Concretely: the clinician's `tdee_kcal` wins over the client's profile calorie
  target, and the foods-to-avoid list unions the client's personal avoid list
  with the nutritionist's intake allergy/intolerance/aversion terms and
  condition-implicated foods. `diet` and `lactose_intolerant` have no
  nutritionist-side field today, so they stay client-sourced (there is nothing
  on the nutritionist's end to prefer).

  `NutritionistMealPlanAgent` resolves it once per run: it is what the
  `get_client_record` tool returns and what the agent's deterministic diet /
  avoid guards are built from, so the precedence is defined once and cannot drift.
  """

  alias Mehungry.{Accounts, Health, Professionals}
  alias Mehungry.Professionals.{CalorieBand, ClientAllergies, DietaryPhase, MacroTargets}

  @doc """
  Resolve the merged, precedence-applied client brief for `client_id` as seen by
  `professional_id`. Returns a map:

      %{
        has_record: boolean,
        diet: "omnivore" | "vegetarian" | ...,   # client profile (no nutritionist field)
        lactose_intolerant: boolean,             # client profile
        country: "GR" | ...,                     # client profile — whose seasons apply
        calorie_target: integer | nil,           # the aim of `calorie_band` (nil when no band)
        calorie_band: %{min:, max:, aim:, basis:} | nil,  # the range a planned day must land in — see CalorieBand
        macro_targets: %{protein_pct:, carbs_pct:, fat_pct:, protein_g_per_day:, ...} | nil,  # the nutritionist's split (C-8), a soft aim
        goal_type: "lose" | "maintain" | "gain" | nil,  # intake
        goal: String.t() | nil,                  # intake
        conditions: [String.t()],                # ClientCondition names
        avoid: [String.t()],                     # profile avoid ∪ intake terms ∪ condition foods
        avoid_free_text: [String.t()],           # the subset of `avoid` typed as intake free text
        avoid_ingredient_ids: [integer],         # exact ingredient ids implicated by the conditions
        allergies: [String.t()],                 # the nutritionist's recorded allergies (labels)
        allergies_unchecked: [String.t()],       # free-text allergy entries naming no known allergen
        allergen_terms: [String.t()],            # the planner terms for them (guards only)
        anthropometrics: map | nil,              # intake
        latest_note: %{body: _, todo: _} | nil,  # latest ConsultationNote
        dietary_phase: "low_residue" | "low_fodmap" | nil,  # the file (P2-05)
        dietary_phase_excludes: String.t() | nil,           # what the phase leaves out
        phase_title_terms: [String.t()],         # recipe-title words the phase drops (guards only)
        phase_title_rules: [map()],              # title words dropped unless e.g. gluten-free (guards only)
        food_preferences: map | nil,             # the client's own answers, model-facing (consent-gated)
        food_prefs_summary: map | nil,           # the same, raw — for the guards (consent-gated)
        nutritionist_food_limits: [%{food:, text:}],  # the nutritionist's "limit" notes
        nutritionist_food_notes: [String.t()]    # the nutritionist's free-text food notes
      }

  The phase's excluded ingredients are added to `avoid_ingredient_ids`, so the
  planner's composition-aware filter drops them like condition foods.

  The allergies the nutritionist records on the file (`ClientAllergies`) are
  always enforced — they are the nutritionist's own record. The client's food
  preferences, allergens, fasting and kitchen
  (`Accounts.FoodPreferences`) are only used once the client has granted
  health-data consent (`Professionals.clinical_consent_granted?/1`) — the same
  gate that shows them to the nutritionist on the client file.
  """
  def resolve(professional_id, client_id) do
    record = Professionals.get_client_record_by_user(professional_id, client_id)
    profile = Accounts.get_user_profile_by_user_id(client_id)
    intake = record && Professionals.get_current_intake(record.id)
    conditions = if record, do: Professionals.list_client_conditions(record.id), else: []

    latest_note =
      record && record.id |> Professionals.list_consultation_notes() |> List.last()

    # Condition-implicated foods, resolved once: their names feed the prompt-facing
    # `avoid` list, their ids feed the planner's exact (composition-aware) filter —
    # a USDA name like "Spinach, raw" never matches a recipe title by substring.
    condition_avoid =
      Enum.flat_map(conditions, fn c -> Health.ingredients_for_condition(c.id, "avoid") end)

    phase = record && record.dietary_phase

    food_prefs =
      if Professionals.clinical_consent_granted?(client_id),
        do: Accounts.food_preferences_summary(client_id),
        else: nil

    {limits, notes} = food_notes(record)

    # The file's "avoid" foods (8-G): hard ones are enforced like allergies,
    # soft ones are kept out of the draft too (only hand edits differ).
    avoid_foods = Mehungry.Professionals.ClientFoodNotes.avoid_foods(record && record.id)
    soft = Enum.filter(avoid_foods, &(&1.strength == "soft"))

    allergies =
      record
      |> ClientAllergies.for_file(
        intake,
        Professionals.client_reported_allergies(client_id, record)
      )
      |> ClientAllergies.with_avoid_foods(avoid_foods)

    %{
      has_record: not is_nil(record),
      diet: profile_diet(profile),
      lactose_intolerant: profile_lactose(profile),
      # Where the client lives: seasonal fruit is picked for their country, not
      # the nutritionist's. No nutritionist-side field, so client-sourced.
      country:
        (profile && profile.country) || Mehungry.Food.SeasonalAvailability.default_country(),
      calorie_target: calorie_target_from(intake, profile),
      calorie_band: calorie_band_from(intake, profile),
      # The nutritionist's macro split (C-8): an aim, never enforced.
      macro_targets: model_macro_targets(intake, profile),
      goal_type: intake && intake.goal_type,
      goal: intake && intake.goal,
      conditions: Enum.map(conditions, & &1.name),
      avoid: avoid_list(profile, intake, condition_avoid),
      # Free text is too loose to enforce like a curated list (a stray "no" or
      # "oil" would match half the catalog), so the planner treats it separately.
      avoid_free_text: free_text_only(profile, intake, condition_avoid),
      avoid_ingredient_ids:
        (Enum.map(condition_avoid, & &1.ingredient.id) ++ DietaryPhase.ingredient_ids(phase))
        |> Enum.uniq(),
      allergies: ClientAllergies.labels(allergies),
      allergies_unchecked: allergies.unchecked,
      allergen_terms:
        Enum.uniq(ClientAllergies.guard_terms(allergies) ++ Enum.flat_map(soft, & &1.terms)),
      nutritionist_avoid_foods: Enum.map(avoid_foods, &%{food: &1.label, strength: &1.strength}),
      anthropometrics: anthropometrics_summary(intake),
      latest_note: latest_note && %{body: latest_note.body, todo: latest_note.todo},
      dietary_phase: phase,
      dietary_phase_excludes: DietaryPhase.excluded_foods(phase),
      phase_title_terms: DietaryPhase.title_terms(phase),
      phase_title_rules: DietaryPhase.title_rules(phase),
      food_preferences: food_prefs && model_food_preferences(food_prefs),
      food_prefs_summary: food_prefs,
      nutritionist_food_limits: limits,
      nutritionist_food_notes: notes,
      # Daily nutrient limits (8-G, renal), in absolute terms; nil without any.
      nutrient_limits: model_nutrient_limits(record, intake)
    }
  end

  defp model_macro_targets(intake, profile) do
    case macro_targets_from(intake, profile) do
      nil ->
        nil

      daily ->
        %{
          protein_pct: daily.protein.pct,
          carbs_pct: daily.carbs.pct,
          fat_pct: daily.fat.pct,
          protein_g_per_day: daily.protein.g,
          carbs_g_per_day: daily.carbs.g,
          fat_g_per_day: daily.fat.g,
          note:
            "The nutritionist's aim for the day's split. Prefer dishes that bring a day " <>
              "close to it. The calorie range, nutrient_limits, allergies and the meal " <>
              "rules always come first."
        }
        |> Map.reject(fn {_k, v} -> is_nil(v) end)
    end
  end

  defp model_nutrient_limits(%{nutrient_limits: limits}, intake) do
    if Mehungry.Professionals.NutrientLimits.active?(limits) do
      weight = intake && (intake.adjusted_weight_kg || intake.weight_kg)
      daily = Mehungry.Professionals.NutrientLimits.daily(limits, weight)

      %{
        protein_g_per_day: daily.protein && "#{elem(daily.protein, 0)}–#{elem(daily.protein, 1)}",
        sodium_mg_max: daily.sodium,
        potassium_mg_max: daily.potassium,
        phosphorus_mg_max: daily.phosphorus,
        carbs_g_min: daily.carbs && elem(daily.carbs, 1),
        note:
          "Keep every day within these. A value 'unknown' in search results means " <>
            "the food has no data — prefer foods with known values."
      }
      |> Map.reject(fn {_k, v} -> is_nil(v) end)
    end
  end

  defp model_nutrient_limits(_record, _intake), do: nil

  # The nutritionist's own food notes on the file: limits (a food, optional
  # text) and free-text notes.
  defp food_notes(nil), do: {[], []}

  defp food_notes(record) do
    record.id
    |> Professionals.list_client_food_notes()
    |> Enum.reduce({[], []}, fn
      %{kind: "limit", preference_food: %{} = food} = n, {limits, notes} ->
        {limits ++ [%{food: food.label_en, text: n.text}], notes}

      # 8-G: the planner already keeps these out by name; the model is told too.
      %{kind: "avoid"} = n, {limits, notes} ->
        food =
          [n.preference_food && n.preference_food.label_en, n.text]
          |> Enum.reject(&(&1 in [nil, ""]))
          |> Enum.join(", ")

        {limits, notes ++ ["Never use (nutritionist's instruction): #{food}"]}

      %{kind: "note", text: text} = n, {limits, notes} when is_binary(text) ->
        about = if n.preference_food, do: "#{n.preference_food.label_en}: ", else: ""
        {limits, notes ++ [about <> text]}

      _n, acc ->
        acc
    end)
  end

  # What the model reads about the client's own answers (English labels).
  defp model_food_preferences(summary) do
    %{
      loves: Enum.map(summary.love, & &1.label_en),
      willing_to_try: Enum.map(summary.try, & &1.label_en),
      never: Enum.map(summary.never, & &1.label_en),
      allergens: Enum.map(summary.allergens, &Mehungry.Food.Allergens.label/1),
      intolerances: Enum.map(summary.intolerances, &Mehungry.Food.Allergens.label/1),
      intolerance_note: summary.intolerance_note,
      orthodox_fasting: summary.fasting,
      cooking_time: summary.cooking_time,
      budget: summary.budget,
      who_cooks: summary.who_cooks
    }
  end

  # Diet/lactose have no nutritionist-side field, so they are read straight from
  # the client's own profile (with the schema defaults when there is no profile).
  defp profile_diet(%{diet: diet}) when is_binary(diet), do: diet
  defp profile_diet(_), do: "omnivore"

  defp profile_lactose(%{lactose_intolerant: lactose}) when is_boolean(lactose), do: lactose
  defp profile_lactose(_), do: false

  @doc """
  The daily calorie target for `client_id` as seen by `professional_id`, with the
  same precedence `resolve/2` applies — the one definition every nutritionist-side
  surface (AI draft, client calendar) reads so they can never disagree.
  """
  def calorie_target(professional_id, client_id) do
    record = Professionals.get_client_record_by_user(professional_id, client_id)
    intake = record && Professionals.get_current_intake(record.id)
    calorie_target_from(intake, Accounts.get_user_profile_by_user_id(client_id))
  end

  @doc """
  The target the nutritionist prescribed for `client_id`, or nil. Only the
  explicit `target_kcal` on the latest intake of the client's **current**
  nutritionist counts (a client has at most one assignment) — an estimated TDEE
  is not a prescription, and once the assignment ends this is nil again.
  """
  def prescribed_calorie_target(client_id) do
    with %{professional_id: professional_id} <-
           Mehungry.Repo.get_by(Professionals.TutorClientAssignment, client_id: client_id),
         %{id: record_id} <- Professionals.get_client_record_by_user(professional_id, client_id),
         %{target_kcal: target} when is_integer(target) <-
           Professionals.get_latest_intake(record_id) do
      target
    else
      _ -> nil
    end
  end

  @doc """
  The calorie target the client's **own** surfaces (their calendar, the mobile
  app) should show: the nutritionist's prescribed target overrules the client's
  self-set `own_target` for as long as they work together. The client's own
  value is never overwritten — it applies again the moment the prescription is
  cleared or the assignment ends. Returns `%{kcal: integer | nil, source:
  :nutritionist | :self | nil}`.
  """
  def effective_calorie_target(client_id, own_target) do
    case prescribed_calorie_target(client_id) do
      nil when is_nil(own_target) -> %{kcal: nil, source: nil}
      nil -> %{kcal: own_target, source: :self}
      prescribed -> %{kcal: prescribed, source: :nutritionist}
    end
  end

  @doc """
  Every allergy a nutritionist's draft for `client_id` must keep out: the
  nutritionist's own record (`ClientAllergies.for_file/2`, always) plus the
  client's self-reported allergens and intolerances once they have given
  health-data consent — the same set the AI draft is guarded by, so the draft
  review can check a draft against it.
  """
  def enforced_allergies(professional_id, client_id),
    do: Professionals.client_allergies(professional_id, client_id)

  @doc """
  The calorie range a plan for `client_id` must land in, as seen by
  `professional_id` (see `CalorieBand`), or nil when there is nothing to aim at.
  """
  def calorie_band(professional_id, client_id) do
    record = Professionals.get_client_record_by_user(professional_id, client_id)
    intake = record && Professionals.get_current_intake(record.id)
    calorie_band_from(intake, Accounts.get_user_profile_by_user_id(client_id))
  end

  @doc """
  The macro targets the nutritionist set for `client_id`, as seen by
  `professional_id`, in grams at the aim of the same range `calorie_band/2`
  returns (see `MacroTargets.daily/2`), or nil when none are set — or when
  `professional_id` holds no file for this client.
  """
  def macro_targets(professional_id, client_id) do
    record = Professionals.get_client_record_by_user(professional_id, client_id)
    intake = record && Professionals.get_current_intake(record.id)
    macro_targets_from(intake, Accounts.get_user_profile_by_user_id(client_id))
  end

  defp macro_targets_from(nil, _profile), do: nil

  defp macro_targets_from(intake, profile),
    do: intake |> MacroTargets.split() |> MacroTargets.daily(calorie_band_from(intake, profile))

  @doc """
  Whether `client_id` is a child (under 18 on their current intake, 8-F) for
  whom the nutritionist hasn't typed a daily kcal target — an AI draft for a
  child needs one, never a computed range.
  """
  def child_without_target?(professional_id, client_id) do
    record = Professionals.get_client_record_by_user(professional_id, client_id)
    intake = record && Professionals.get_current_intake(record.id)

    case intake do
      %{age: age, target_kcal: target} ->
        Mehungry.Professionals.Paediatrics.paediatric?(age) and
          not (is_integer(target) and target > 0)

      _ ->
        false
    end
  end

  defp calorie_band_from(intake, profile),
    do: CalorieBand.band(intake, profile && profile.daily_calorie_target)

  # The single number a plan steers at: the aim of the band — the prescribed
  # target, else TDEE shifted by the goal type, else the client's own target.
  defp calorie_target_from(intake, profile) do
    case calorie_band_from(intake, profile) do
      %{aim: aim} -> aim
      nil -> nil
    end
  end

  # Unified list of foods to never use: the client's personal avoid list + intake
  # allergy/intolerance terms + condition-implicated foods resolved through the same
  # curated Health engine the /foods filter uses (condition → "avoid" compound
  # recommendations → species → ingredients). Deduped + capped.
  defp avoid_list(profile, intake, condition_avoid) do
    condition_names = Enum.map(condition_avoid, & &1.ingredient.name)

    [(profile && profile.avoid_foods) || [], intake_avoid_terms(intake), condition_names]
    |> List.flatten()
    |> Enum.map(&String.trim(to_string(&1)))
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.take(40)
  end

  # Intake free-text terms that are not also on a curated list (the client's
  # avoid chips, a condition's foods) — a term confirmed there keeps its
  # stricter handling.
  defp free_text_only(profile, intake, condition_avoid) do
    curated =
      [(profile && profile.avoid_foods) || [], Enum.map(condition_avoid, & &1.ingredient.name)]
      |> List.flatten()
      |> MapSet.new(&(&1 |> to_string() |> String.trim() |> String.downcase()))

    intake
    |> intake_avoid_terms()
    |> Enum.map(&String.trim(to_string(&1)))
    |> Enum.reject(&(&1 == "" or MapSet.member?(curated, String.downcase(&1))))
    |> Enum.uniq()
  end

  defp anthropometrics_summary(nil), do: nil

  # A child (8-F) is described as one: energy is the IOM EER, no BMR, and the
  # model is told not to plan a deficit (the band is the nutritionist's target).
  defp anthropometrics_summary(%{age: age} = intake) when is_integer(age) and age < 18 do
    %{
      weight_kg: intake.weight_kg,
      bmi: intake.bmi,
      sex: intake.sex,
      age: age,
      activity_level: intake.activity_level,
      estimated_energy_requirement_kcal: intake.tdee_kcal,
      child:
        "Under 18 and growing: plan for growth and the nutritionist's kcal target; " <>
          "no weight-loss deficit, child-sized portions."
    }
  end

  defp anthropometrics_summary(intake) do
    %{
      weight_kg: intake.weight_kg,
      bmi: intake.bmi,
      sex: intake.sex,
      age: intake.age,
      activity_level: intake.activity_level,
      tdee_kcal: intake.tdee_kcal,
      bmr_kcal: intake.bmr_kcal
    }
    |> with_pregnancy(intake)
  end

  # 8-G: a pregnant or breastfeeding client is described as one — no weight
  # loss, the extra energy is in the band, and pregnancy food safety.
  defp with_pregnancy(summary, intake) do
    breastfeeding? = Map.get(intake, :breastfeeding) == true

    case Mehungry.Professionals.Pregnancy.status(intake, intake.weight_kg, Date.utc_today()) do
      nil ->
        if breastfeeding?,
          do:
            Map.put(
              summary,
              :breastfeeding,
              "Breastfeeding: no strict deficit; +330 kcal is in the range."
            ),
          else: summary

      p ->
        extra = Mehungry.Professionals.Pregnancy.extra_kcal(intake, Date.utc_today())

        Map.put(summary, :pregnancy, %{
          weeks: p.weeks,
          trimester: p.trimester,
          # 9-A: the energy need in pregnancy, TDEE + the trimester's extra.
          energy_need_kcal: is_integer(intake.tdee_kcal) && intake.tdee_kcal + extra,
          gestational_diabetes: p.gdm?,
          breastfeeding: p.breastfeeding?,
          note:
            "Pregnant: no weight-loss target (the range already includes the pregnancy's " <>
              "extra energy). Food safety: no raw or undercooked meat, fish or eggs, no " <>
              "unpasteurised cheese, no liver, no high-mercury fish, no alcohol."
        })
    end
  end

  # Avoid terms from a client intake's free-form `details` JSONB (allergies,
  # intolerances, aversions). Each value may be a list or a comma/newline-separated
  # string; both are flattened into discrete terms.
  defp intake_avoid_terms(%{details: details}) when is_map(details) do
    ~w(allergies food_intolerances food_aversions)
    |> Enum.flat_map(fn key -> details |> Map.get(key) |> split_terms() end)
  end

  defp intake_avoid_terms(_), do: []

  defp split_terms(value) when is_list(value), do: Enum.map(value, &to_string/1)
  defp split_terms(value) when is_binary(value), do: String.split(value, ~r/[,;\n]/, trim: true)
  defp split_terms(_), do: []
end
