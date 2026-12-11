defmodule Mehungry.Food.ReferenceDishWarnings do
  @moduledoc """
  Warnings about the ingredients of a reference-dish recipe
  (`Mehungry.Food.ReferenceDishes`), shown on the review and edit pages so the
  admin can fix the lines the AI import got wrong before approving.

  Two sources:

    * **Rules**, checked on every recipe:
      - a line with neither a unit nor a portion (its number is counted as grams,
        so "2 onions" becomes 2 g);
      - an ingredient that is a prepared dish or another product (sandwich, fast
        food, creamed, pickled, giblets…), not a plain ingredient;
      - an ingredient in its cooked form when no reference line is cooked (the
        reference weighs it dry or raw, so the nutrients come out too low);
      - a kcal-per-serving outside 80–1200.
    * **The 2026-12-11 check** (`priv/reference_dishes/ingredient_audit.json`):
      each dish's lines found wrong by hand (wrong food, wrong amount, a food the
      reference doesn't have). A note shows while its line is unchanged: it
      disappears once the ingredient is replaced, or, for a note on an amount,
      once the amount is changed.
  """

  alias Mehungry.Food.{MacroAdapter, Recipe, RecipeIngredient}

  @external_resource Path.join([__DIR__, "../../../priv/reference_dishes/ingredient_audit.json"])
  @audit @external_resource |> File.read!() |> Jason.decode!()

  @prepared ~r/sandwich|fast foods?|creamed|pickled|giblets|julep|with ham or pork/i
  @cooked_form ~r/\bcooked\b|from dried|\bboiled\b|\bstewed\b/i
  @cooked_reference ~r/βρασμ|μαγειρεμ|cooked|boiled/iu
  @kcal_range 80..1200

  @doc """
  The warnings for `recipe` (recipe_ingredients preloaded with `:ingredient`,
  `:ingredient_portion`, `:measurement_unit`) of dish `dish_key`, whose reference
  ingredient lines are `source_lines`:

      %{recipe: ["…"], lines: %{recipe_ingredient_id => ["…"]}}
  """
  def for_recipe(%Recipe{} = recipe, dish_key, source_lines) do
    ris = loaded(recipe.recipe_ingredients) || []
    audit = Map.get(@audit, dish_key, [])
    cooked_reference? = Enum.any?(source_lines || [], &Regex.match?(@cooked_reference, &1))

    lines =
      ris
      |> Map.new(fn ri -> {ri.id, line_warnings(ri, audit, cooked_reference?)} end)
      |> Map.reject(fn {_id, msgs} -> msgs == [] end)

    %{recipe: recipe_warnings(recipe), lines: lines}
  end

  @doc "How many warnings `warnings` (from `for_recipe/3`) holds."
  def count(%{recipe: recipe, lines: lines}),
    do: length(recipe) + Enum.reduce(lines, 0, fn {_, msgs}, acc -> acc + length(msgs) end)

  @doc "The dishes the 2026-12-11 check has notes for."
  def audited_dish_keys, do: Map.keys(@audit)

  @doc """
  The weight of a line in grams, or nil when it can't be told: a gram unit is the
  quantity itself, a portion is quantity × its gram weight, and a line with
  neither is read as grams (that's what the nutrition calculation does).
  """
  def line_grams(%RecipeIngredient{quantity: nil}), do: nil

  def line_grams(%RecipeIngredient{} = ri) do
    case {ri.measurement_unit_id, loaded(ri.ingredient_portion), loaded(ri.measurement_unit)} do
      {nil, nil, _} ->
        ri.quantity

      {_, %{gram_weight: g, amount: a}, _} when is_number(g) ->
        ri.quantity * g / if(is_number(a) and a > 0, do: a, else: 1)

      {_, _, %{name: name}} when name in ["gram", "g", "grams"] ->
        ri.quantity

      _ ->
        nil
    end
  end

  # ── per line ──────────────────────────────────────────────────────────────

  defp line_warnings(ri, audit, cooked_reference?) do
    name = (loaded(ri.ingredient) && ri.ingredient.name) || ""
    notes = audit_notes(ri, name, audit)

    no_unit =
      if is_nil(ri.measurement_unit_id) and is_nil(ri.ingredient_portion_id),
        do: [
          "No unit or portion: the #{format_number(ri.quantity)} is counted as " <>
            "#{format_number(ri.quantity)} g. Choose a unit."
        ],
        else: []

    prepared =
      if notes == [] and Regex.match?(@prepared, name),
        do: ["\"#{name}\" is a prepared dish or another product, not a plain ingredient."],
        else: []

    cooked =
      if not cooked_reference? and Regex.match?(@cooked_form, name),
        do: [
          "The nutrients are for the cooked food, but the reference weighs it raw or dry: " <>
            "they come out too low. Use the raw or dry ingredient."
        ],
        else: []

    notes ++ no_unit ++ prepared ++ cooked
  end

  # An audit note applies while the line still holds its ingredient and, when
  # the note is about an amount, that amount.
  defp audit_notes(ri, name, audit) do
    grams = line_grams(ri)

    audit
    |> Enum.filter(fn note ->
      note["ingredient"] == name and
        (is_nil(note["grams"]) or (is_number(grams) and abs(grams - note["grams"]) < 1))
    end)
    |> Enum.map(& &1["message"])
  end

  # ── whole recipe ──────────────────────────────────────────────────────────

  defp recipe_warnings(recipe) do
    kcal = MacroAdapter.per_serving_macros(recipe)[:kcal]

    if is_number(kcal) and kcal > 0 and round(kcal) not in @kcal_range,
      do: [
        "#{round(kcal)} kcal per serving (#{recipe.servings} servings): " <>
          "check the amounts and the number of servings."
      ],
      else: []
  end

  defp loaded(%Ecto.Association.NotLoaded{}), do: nil
  defp loaded(value), do: value

  defp format_number(n) when is_float(n),
    do: :erlang.float_to_binary(n, [:compact, decimals: 2])

  defp format_number(n), do: to_string(n)
end
