defmodule Mehungry.AI.Agents.MealPlanCore.Preferences do
  @moduledoc """
  How a person's food preferences, food safety and kitchen
  (`Accounts.FoodPreferences.summary/1`) shape an AI meal plan. Shared by both
  meal-plan agents.

    * **Hard rules** (deterministic, through the `MealPlanCore` guards):
      allergens and enforced intolerances (`Food.Allergens`) →
      `allergen_terms` (substring of a dish title, a food name, and the name of
      every ingredient in a recipe); "never" foods → their `match_terms` as
      `avoid_word_terms` (word start); Orthodox fasting → on fasting dates only
      vegan-tagged recipes and non-animal ingredients (`fasting_errors/2`, plus the
      search tool's `fasting_day` flag); cooking time → a cap on Lunch / Dinner
      search times.
    * **Soft** (prompt only, `prompt_block/4`): loved foods favoured, "willing to
      try" foods introduced sparingly, budget and who cooks, the intolerances that
      are not filtered. Likes never add a food a rule removed.

  A nutritionist's "limit" notes (`ClientFoodNotes`) come in as `limits` and win
  over a client's "love".
  """

  alias Mehungry.Food
  alias Mehungry.Food.{Allergens, Categories, OrthodoxFasting}

  @cook_caps %{"quick" => 20, "normal" => 45}

  @doc "Planner cap (minutes) for a lunch or dinner dish, from `cooking_time`; nil = no cap."
  def cook_cap(cooking_time), do: Map.get(@cook_caps, cooking_time)

  @doc """
  The `MealPlanCore.guards/1` options a summary adds: `allergen_terms`,
  `avoid_word_terms`, `fasting`, `max_cook_minutes`. `nil` adds nothing.
  """
  def guard_opts(nil), do: []

  def guard_opts(summary) do
    [
      allergen_terms: Allergens.guard_terms(summary.allergens, summary.intolerances),
      avoid_word_terms: Enum.flat_map(summary.never, & &1.match_terms),
      fasting: summary.fasting,
      max_cook_minutes: cook_cap(summary.cooking_time)
    ]
  end

  @doc """
  Merges `guard_opts/1` into an agent's own guard options: the avoid lists are
  concatenated, the rest added.
  """
  def merge_guard_opts(opts, nil), do: opts

  def merge_guard_opts(opts, summary) do
    extra = guard_opts(summary)

    opts
    |> Keyword.update(:allergen_terms, extra[:allergen_terms], &(&1 ++ extra[:allergen_terms]))
    |> Keyword.update(
      :avoid_word_terms,
      extra[:avoid_word_terms],
      &(&1 ++ extra[:avoid_word_terms])
    )
    |> Keyword.put(:fasting, extra[:fasting])
    |> Keyword.put(:max_cook_minutes, extra[:max_cook_minutes])
  end

  @doc "The ISO dates between `first_day` and `last_day` that are fasting days for `practice`."
  def fasting_dates(practice, %Date{} = first_day, %Date{} = last_day) do
    first_day
    |> OrthodoxFasting.fasting_days(last_day, practice)
    |> MapSet.new(&Date.to_iso8601/1)
  end

  @doc """
  Errors for plan entries on a fasting date (`fasting_dates`, a MapSet of ISO
  strings) that hold an animal food: a recipe without the `#vegan` tag, or an
  ingredient in a meat / fish / dairy / egg category.
  """
  def fasting_errors(entries, fasting_dates) do
    if MapSet.size(fasting_dates) == 0 do
      []
    else
      fasting_entries = Enum.filter(entries, &MapSet.member?(fasting_dates, &1["date"]))
      items = Enum.flat_map(fasting_entries, &(&1["items"] || []))

      recipe_ids = for %{"recipe_id" => id} <- items, is_integer(id), uniq: true, do: id
      ingredient_ids = for %{"ingredient_id" => id} <- items, is_integer(id), uniq: true, do: id

      ok_recipes =
        if recipe_ids == [],
          do: MapSet.new(),
          else: Food.recipe_ids_with_diet_tag(recipe_ids, :vegan)

      animal_ingredients =
        if ingredient_ids == [],
          do: MapSet.new(),
          else:
            Food.ingredient_ids_in_categories(
              ingredient_ids,
              Categories.diet_category_ids(:vegan)
            )

      for entry <- fasting_entries,
          item <- entry["items"] || [],
          bad?(item, ok_recipes, animal_ingredients) do
        what =
          if item["recipe_id"],
            do: "recipe_id #{item["recipe_id"]}",
            else: "ingredient_id #{item["ingredient_id"]}"

        "#{entry["date"]} #{entry["slot"]}: #{entry["date"]} is an Orthodox fasting day — " <>
          "#{what} has meat, dairy, eggs or fish. Replace it: search with fasting_day: true."
      end
    end
  end

  defp bad?(%{"recipe_id" => id}, ok_recipes, _animal) when is_integer(id),
    do: not MapSet.member?(ok_recipes, id)

  defp bad?(%{"ingredient_id" => id}, _ok, animal) when is_integer(id),
    do: MapSet.member?(animal, id)

  defp bad?(_item, _ok, _animal), do: false

  @doc """
  The prompt paragraph about the person's tastes, kitchen and fasting days.
  `limits` are the foods a nutritionist limited (`[%{food: label, text: note}]`);
  `notes` free-text nutritionist notes. Returns "" when there is nothing to say.
  """
  def prompt_block(summary, fasting_dates, limits \\ [], notes \\ [])

  def prompt_block(nil, fasting_dates, limits, notes),
    do: prompt_block(empty_summary(), fasting_dates, limits, notes)

  def prompt_block(summary, fasting_dates, limits, notes) do
    limited = MapSet.new(limits, & &1.food)
    loves = summary.love |> Enum.map(& &1.label_en) |> Enum.reject(&MapSet.member?(limited, &1))
    tries = Enum.map(summary.try, & &1.label_en)

    lines =
      [
        loves != [] &&
          "- Loves: #{Enum.join(loves, ", ")}. Use these often (in most days), but never the " <>
            "same dish twice within 3 days.",
        tries != [] &&
          "- Willing to try: #{Enum.join(tries, ", ")}. Introduce at most 1–2 of these this week.",
        summary.never != [] &&
          "- Never eats: #{Enum.map_join(summary.never, ", ", & &1.label_en)} (already removed " <>
            "from the search results).",
        soft_intolerances(summary),
        kitchen_line(summary)
      ] ++
        Enum.map(
          limits,
          &"- LIMIT (nutritionist): #{&1.food}#{if &1.text, do: " — #{&1.text}", else: ""}."
        ) ++
        Enum.map(notes, &"- Nutritionist note: #{&1}")

    lines = Enum.filter(lines, &is_binary/1)

    taste =
      if lines == [],
        do: "",
        else:
          "\nFOOD PREFERENCES (the person's own answers; nutritionist notes win):\n" <>
            Enum.join(lines, "\n") <> "\n"

    taste <> fasting_block(fasting_dates)
  end

  defp soft_intolerances(%{intolerances: list} = summary) do
    soft =
      list
      |> Enum.reject(&Allergens.enforced_intolerance?/1)
      |> Enum.map(&Allergens.label/1)

    note = summary[:intolerance_note]

    cond do
      soft == [] and note in [nil, ""] ->
        nil

      true ->
        "- Intolerances to be careful with: #{Enum.join(soft, ", ")}#{if note in [nil, ""], do: "", else: " (#{note})"}. Keep the foods behind them modest."
    end
  end

  defp kitchen_line(summary) do
    parts =
      [
        cook_text(summary.cooking_time),
        budget_text(summary.budget),
        who_cooks_text(summary.who_cooks)
      ]
      |> Enum.reject(&is_nil/1)

    if parts == [], do: nil, else: "- Kitchen: " <> Enum.join(parts, "; ") <> "."
  end

  defp cook_text("quick"), do: "about 20 minutes to cook a meal (searches are already capped)"
  defp cook_text("normal"), do: "up to about 45 minutes to cook a meal"
  defp cook_text(_), do: nil

  defp budget_text("tight"),
    do:
      "a tight food budget — prefer affordable staples (legumes, eggs, seasonal vegetables, pasta, rice) and few costly ingredients"

  defp budget_text("flexible"), do: "a flexible food budget"
  defp budget_text(_), do: nil

  defp who_cooks_text("rarely"),
    do: "rarely cooks — favour very simple dishes, batch cooking and leftovers"

  defp who_cooks_text("family"), do: "a family member cooks — family-style dishes suit"
  defp who_cooks_text("partner"), do: "their partner cooks"
  defp who_cooks_text(_), do: nil

  defp fasting_block(dates) do
    if MapSet.size(dates) == 0 do
      ""
    else
      "\nFASTING: the person keeps the Orthodox fast. On " <>
        (dates |> Enum.sort() |> Enum.join(", ")) <>
        " plan NO meat, poultry, fish, dairy or eggs (legumes, vegetables, grains, fruit, " <>
        "nuts, olive oil are fine). Search for those days with fasting_day: true — it only " <>
        "returns fasting dishes. submit_plan rejects anything else on those dates.\n"
    end
  end

  defp empty_summary,
    do: %{
      love: [],
      try: [],
      never: [],
      intolerances: [],
      intolerance_note: nil,
      cooking_time: nil,
      budget: nil,
      who_cooks: nil
    }
end
