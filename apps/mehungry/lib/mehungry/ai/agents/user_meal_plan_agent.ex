defmodule Mehungry.AI.Agents.UserMealPlanAgent do
  @moduledoc """
  Meal-plan agent for a person planning **their own** week — the consumer
  calendar, independent blueprint plans, and the mobile "Plan with AI" job.
  (A nutritionist drafting for a client uses `NutritionistMealPlanAgent`.)

  Built on the `AI.Agent` tool-use loop:
    1. Reads the user's recent meal history to avoid repetition
    2. Searches recipes — the user's own first, then the ones they saved, then
       the public catalog (per-serving calories included)
    3. Searches whole-food ingredients for the snack slots
    4. Submits the 5-slot × 7-day plan for validation

  What it learns about the person comes from the free-text `preferences` brief
  (the typed prompt, or a blueprint flattened by
  `MealBlueprints.blueprint_preferences/1`). What it is **allowed** to pick is
  enforced deterministically by the shared `MealPlanCore` guards:

    * diet — the blueprint's vegan/vegetarian/pescatarian pattern, else the
      user's profile diet;
    * avoid — the blueprint's `avoid_foods` plus the user's personal avoid list;
    * required hashtags — the blueprint's `required_hashtags` (e.g. `#raw`).

  Returns `{:ok, entries}` — normalized, calendar-independent plan entries (see
  `MealPlanCore.normalize_entries/2`) — or `{:error, reason}`. The agent never
  persists: the caller writes the entries to the calendar
  (`MealPlanGenerator.persist_entries_to_calendar/5`) or to a blueprint plan
  (`MealBlueprints.store_plan_meals/2`).
  """

  alias Mehungry.Accounts
  alias Mehungry.AI.Agent
  alias Mehungry.AI.Agents.MealPlanCore

  @doc """
  Generates a 7-day plan for `user_id` starting at `start_date`.

  - `preferences` — free-text dietary preferences / blueprint brief
  - `start_date`  — `%Date{}` for the first day of the plan
  - `user_id`     — integer
  - `blueprint`   — optional `%Mehungry.MealBlueprints.Blueprint{}` (or nil); its
    targets reach the model through `preferences`, its `avoid_foods` /
    `required_hashtags` / diet pattern drive the guards.
  - `opts`        — `:mode` (`:replace_week` makes `submit_plan` require all three
    main meals on every day, since the plan will replace what is on the week);
    `:from` (a `%Date{}` inside the week, see `MealPlanGenerator.plan_from/2`) —
    days before it are not planned (a calendar run passes today).
  """
  def run(preferences, start_date, user_id, blueprint \\ nil, opts \\ []) do
    case run_plan(preferences, start_date, user_id, blueprint, opts) do
      {:ok, %{entries: entries}} -> {:ok, entries}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  `run/5` with its report: `{:ok, %{entries: [...], calorie_warnings: [...],
  calorie_band: band | nil}}`. `calorie_warnings` lists the days
  (`%{date, total, min, max}`) the plan could not bring inside the band.
  """
  def run_plan(preferences, start_date, user_id, blueprint \\ nil, opts \\ []) do
    food_prefs = Accounts.food_preferences_summary(user_id)
    guards = guards(user_id, blueprint, food_prefs)
    mode = Keyword.get(opts, :mode)
    band = calorie_band(user_id, blueprint, mode)
    first_day = first_day(start_date, Keyword.get(opts, :from))
    occupied = occupied_cells(user_id, first_day, start_date, mode)

    # `offered`/`offered_ingredients` accumulate every id the search tools handed
    # the model this run; submit_plan rejects any id it never surfaced.
    acc = %{
      user_id: user_id,
      start_date: start_date,
      # Past days of a running week hold what the person actually ate; the plan
      # starts at `first_day` (submit_plan accepts only first_day..start+6).
      first_day: first_day,
      guards: guards,
      food_prefs: food_prefs,
      # Orthodox fasting dates in the plan (submit_plan keeps animal foods off them).
      fasting_dates:
        MealPlanCore.Preferences.fasting_dates(guards.fasting, first_day, Date.add(start_date, 6)),
      mode: mode,
      calorie_band: band,
      existing_day_kcal: existing_day_kcal(user_id, first_day, start_date, band, mode),
      # Fill-gaps: cells already on the calendar stay; submit_plan drops any plan
      # entry for them before counting calories (they would be skipped anyway).
      occupied_cells: occupied,
      offered: MapSet.new(),
      offered_ingredients: MapSet.new(),
      submitted: nil
    }

    # Snack foods for this run: curated nuts + curated fruit in season in the
    # person's country during the plan's month(s), through the same guards. Also
    # switches on the full rule set (or falls back when no nut is curated).
    acc =
      MealPlanCore.with_snack_options(
        acc,
        MealPlanCore.snack_options(
          guards,
          country(user_id),
          MealPlanCore.plan_months(first_day, Date.add(start_date, 6))
        )
      )

    # One pass, retried once with a firmer instruction if the model answers in
    # prose instead of calling submit_plan (MealPlanCore.run_until_submitted/2).
    result =
      MealPlanCore.run_until_submitted("user_meal_plan", fn extra ->
        Agent.run(
          system_prompt(preferences, start_date, guards, band, acc),
          initial_message(preferences, first_day, start_date) <> extra,
          tool_defs(acc),
          &handle_tool/3,
          acc,
          telemetry_metadata: %{agent: "user_meal_plan"},
          model: MealPlanCore.model(),
          max_tokens: MealPlanCore.max_tokens(),
          max_iterations: 14
        )
      end)

    case result do
      {:ok, _text, %{submitted: %{entries: entries} = submitted}} ->
        {:ok,
         %{
           entries: entries,
           calorie_warnings: Map.get(submitted, :calorie_warnings, []),
           calorie_band: band
         }}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  The calorie range a person's own **calendar** plan must land in: ±10% around
  the target that applies to them — their nutritionist's prescription while they
  work together, else their own profile target
  (`Professionals.effective_calorie_target/2`, the number their calendar shows).
  nil — no calorie check, servings stay at one — when there is no target, when
  the plan follows a blueprint (its own per-day targets reach the model through
  the brief), or when the run is not headed for a calendar week (`mode` nil: an
  independent blueprint plan, which stores no servings).
  """
  def calorie_band(_user_id, _blueprint, nil), do: nil
  def calorie_band(_user_id, blueprint, _mode) when not is_nil(blueprint), do: nil

  def calorie_band(user_id, nil, _mode) do
    profile = Accounts.get_user_profile_by_user_id(user_id)

    case Mehungry.Professionals.effective_calorie_target(
           user_id,
           profile && profile.daily_calorie_target
         ) do
      %{kcal: kcal} when is_integer(kcal) and kcal > 0 ->
        Mehungry.Professionals.CalorieBand.around(kcal)

      _ ->
        nil
    end
  end

  defp first_day(start_date, %Date{} = from) do
    if Date.compare(from, start_date) == :gt, do: from, else: start_date
  end

  defp first_day(start_date, _from), do: start_date

  defp existing_day_kcal(user_id, first_day, start_date, %{}, :fill_gaps),
    do: MealPlanCore.existing_day_kcal(user_id, first_day, Date.add(start_date, 6))

  defp existing_day_kcal(_user_id, _first_day, _start_date, _band, _mode), do: %{}

  defp occupied_cells(user_id, first_day, start_date, :fill_gaps),
    do: MealPlanCore.occupied_cells(user_id, first_day, Date.add(start_date, 6))

  defp occupied_cells(_user_id, _first_day, _start_date, _mode), do: MapSet.new()

  @doc """
  The guard set for a user's own plan: their recipes, then saved, then public; their blueprint's and
  profile's avoid terms, and the effective diet mode — plus their food preferences
  (allergens, intolerances, "never" foods, fasting, cooking time; see
  `MealPlanCore.Preferences`).
  """
  def guards(user_id, blueprint, food_prefs \\ :load) do
    profile = Accounts.get_user_profile_by_user_id(user_id)

    food_prefs =
      if food_prefs == :load, do: Accounts.food_preferences_summary(user_id), else: food_prefs

    [
      catalog: {:user, user_id},
      ingredient_owner_id: user_id,
      avoid_terms: MealPlanCore.avoid_terms(blueprint) ++ MealPlanCore.avoid_terms(profile),
      diet_mode: effective_diet_mode(blueprint, profile),
      required_tags: MealPlanCore.required_recipe_tags(blueprint)
    ]
    |> MealPlanCore.Preferences.merge_guard_opts(food_prefs)
    |> MealPlanCore.guards()
  end

  @doc false
  # The effective diet mode: the blueprint's own pattern if it encodes one, else
  # the user's persisted profile diet. `nil` ⇒ no category diet filter.
  def effective_diet_mode(user_id, blueprint) when is_integer(user_id) do
    effective_diet_mode(blueprint, Accounts.get_user_profile_by_user_id(user_id))
  end

  def effective_diet_mode(blueprint, profile) do
    MealPlanCore.diet_mode_from_blueprint(blueprint) ||
      MealPlanCore.diet_mode_for_diet(profile && profile.diet)
  end

  # ── system prompt ─────────────────────────────────────────────────────────────

  defp system_prompt(preferences, start_date, guards, band, acc) do
    end_date = Date.add(start_date, 6)
    first_day = acc.first_day
    days = Date.diff(end_date, first_day) + 1
    slots = MealPlanCore.slots()

    """
    You are a personal meal planner creating a #{days}-day plan.

    Plan period: #{Date.to_string(first_day)} to #{Date.to_string(end_date)} (inclusive#{if first_day != start_date, do: " — never plan a date before #{Date.to_string(first_day)}", else: ""}).
    Meal slots each day: #{Enum.join(slots, ", ")} (up to #{days * length(slots)} meals).
    User preferences: #{preferences}
    #{MealPlanCore.guard_blocks(guards)}#{MealPlanCore.Preferences.prompt_block(acc.food_prefs, acc.fasting_dates)}#{MealPlanCore.calorie_block(band)}#{MealPlanCore.composition_block(acc.rules)}#{filled_block(acc.occupied_cells)}
    WORKFLOW:
    1. Call get_recent_meals to see what the user has eaten lately — avoid heavy repetition
    2. Call search_catalog with `slot` set to find recipes for each main slot.
       Every recipe has meal roles; a slot needs a dish that is a whole meal on its own:
       - Breakfast: a breakfast dish (role "breakfast") — quick (the search with
         slot "Breakfast" only returns dishes ready in 15 minutes)
       - Lunch / Dinner: a complete meal — role "main" or "soup" (Dinner also
         takes role "dinner", an evening-only dish). A meze, dip, side or plain
         salad is NOT a lunch or dinner, however good it sounds
       Searching with slot: "Lunch" / "Dinner" / "Breakfast" returns only dishes
       that fit; slot "Lunch" with part "salad" / "dessert" finds a Lunch salad or
       dessert. You may call search_catalog multiple times with different
       queries. Results list the user's own recipes first (source "own"), then
       recipes they saved ("saved"), then the public catalog ("public") — prefer
       own and saved recipes when they fit the slot. Each result carries per-serving calories — use them (with
       `servings`) to honour any calorie range or target
    3. #{snack_step(acc)}
    4. Draft the plan (one entry per date and slot, each with its items) using
       ONLY ids returned by the search tools
    5. Call submit_plan with the complete plan
    6. If submit_plan returns errors, fix the reported issues and resubmit

    RULES:
    - A recipe item has recipe_id + part + cooking_portions + servings (the
      servings eaten at that meal, 1–3); an ingredient item has ingredient_id +
      quantity, optional unit_selection
    - Use ONLY recipe_ids returned by search_catalog and ingredient_ids returned
      by #{snack_tool_name(acc)} — never invent IDs
    - Never put a recipe in a slot its meal roles don't fit (submit_plan rejects it)
    - Vary choices across the week — no recipe should appear more than twice
    - cooking_portions: 1–4 based on recipe servings
    - For ingredients, pick a unit_selection from the options #{snack_tool_name(acc)}
      returned and a sensible quantity (e.g. 1 apple, 30 g of nuts)
    - Use exact date strings in YYYY-MM-DD format
    - Slot values must be exactly one of: #{Enum.join(slots, ", ")}
    - submit_plan is the ONLY way to complete the task
    """
  end

  defp filled_block(occupied) do
    if MapSet.size(occupied) == 0 do
      ""
    else
      cells =
        occupied |> Enum.sort() |> Enum.map_join(", ", fn {date, slot} -> "#{date} #{slot}" end)

      "\nALREADY ON THE CALENDAR (kept — do NOT plan these cells, plan only the others): " <>
        cells <> ".\n"
    end
  end

  defp initial_message(preferences, first_day, start_date) do
    days = Date.diff(Date.add(start_date, 6), first_day) + 1

    "Create a #{days}-day, 5-slot-per-day meal plan starting #{Date.to_string(first_day)} " <>
      "with these preferences: #{preferences}"
  end

  # ── tools ─────────────────────────────────────────────────────────────────────

  defp snack_step(acc) do
    if MealPlanCore.snack_mode?(acc) do
      "Call list_snack_options ONCE: it returns the fruit in season where the\n" <>
        "       person lives and the nuts allowed. The Morning Snack is seasonal fruit\n" <>
        "       (optionally with nuts), the Afternoon Snack is nuts (optionally with\n" <>
        "       fruit); breakfast may add either. Each unit option carries\n" <>
        "       kcal_per_unit — count them toward the day's total."
    else
      "For the two snack slots (and breakfast extras), use whole-food INGREDIENTS —\n" <>
        "       fruit, nuts, yogurt, etc. Call search_ingredients to find them. Each unit\n" <>
        "       option carries kcal_per_unit — count them toward the day's total."
    end
  end

  defp snack_tool_name(acc),
    do: if(MealPlanCore.snack_mode?(acc), do: "list_snack_options", else: "search_ingredients")

  # Where the person lives (whose seasons apply); Greece when unknown.
  defp country(user_id) do
    case Accounts.get_user_profile_by_user_id(user_id) do
      %{country: country} when is_binary(country) -> country
      _ -> Mehungry.Food.SeasonalAvailability.default_country()
    end
  end

  defp tool_defs(acc) do
    [
      %{
        name: "get_recent_meals",
        description:
          "Returns the user's meal history for the past #{MealPlanCore.history_days()} days. " <>
            "Use this first to understand what has been eaten recently and avoid repetition.",
        input_schema: %{type: "object", properties: %{}, required: []}
      },
      MealPlanCore.search_recipes_tool_def("search_catalog"),
      MealPlanCore.snack_tool_def(acc),
      MealPlanCore.submit_plan_tool_def("Brief explanation of the plan choices (1–3 sentences)")
    ]
  end

  @doc false
  # Public so handler tests can drive one tool without the Anthropic loop.
  def handle_tool("get_recent_meals", _input, %{user_id: user_id, start_date: start_date} = acc) do
    entries = MealPlanCore.recent_meal_entries(user_id, start_date)

    result =
      if entries == [] do
        %{history: [], message: "No recent meal history found."}
      else
        %{history: entries, count: length(entries)}
      end

    {result, acc}
  end

  def handle_tool("search_catalog", %{"query" => query} = input, acc),
    do:
      MealPlanCore.search_recipes_tool(
        query,
        acc,
        input["slot"],
        input["part"],
        input["fasting_day"]
      )

  def handle_tool("list_snack_options", _input, acc),
    do: MealPlanCore.list_snack_options_tool(acc)

  def handle_tool("search_ingredients", %{"query" => query}, acc),
    do: MealPlanCore.search_ingredients_tool(query, acc)

  def handle_tool("submit_plan", input, acc), do: MealPlanCore.submit_plan_tool(input, acc)

  def handle_tool(name, _input, acc), do: {%{error: "Unknown tool: #{name}"}, acc}
end
