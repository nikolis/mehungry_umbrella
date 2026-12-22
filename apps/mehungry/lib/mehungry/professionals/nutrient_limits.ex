defmodule Mehungry.Professionals.NutrientLimits do
  @moduledoc """
  Per-client daily nutrient limits (worklist 8-G, decided 2026-12-10): the
  numbers a renal (CKD 3–4) plan is held to, kept on the client file
  (`ProfessionalClient.nutrient_limits`) and **entered by the nutritionist** —
  the guideline values are only pre-filled as a suggestion.

    * `protein_g_per_kg_min` / `protein_g_per_kg_max` — KDOQI 2020: 0.55–0.6 g/kg
      a day for CKD 3–5 not on dialysis without diabetes, 0.6–0.8 with diabetes;
    * `sodium_mg` — KDOQI 2020: under 2,300 mg a day;
    * `potassium_mg`, `phosphorus_mg` — left blank: KDOQI says individualise.

  Protein per kg uses the client's adjusted body weight when the intake has one,
  else their current weight.

  **Missing data is never read as 0.** A day's amount counts only the foods with
  a value; the foods without one are counted (`missing`), so a total reads
  "≥ 1.8 g (2 foods without data)". A recipe counts as missing a nutrient when
  its stored total lacks it or any of its ingredients has no value for it.
  Over-limit days are flagged; nothing is blocked (hand edits warn only).
  """

  import Ecto.Query

  alias Mehungry.{History, NutrientUtils, Repo}
  alias Mehungry.Food.{IngredientNutrient, Nutrient, RecipeIngredient}

  @keys ~w(protein_g_per_kg_min protein_g_per_kg_max sodium_mg potassium_mg phosphorus_mg carbs_g_min)

  # The nutrients a limit is about: {key, canonical nutrient name, unit}.
  @nutrients [
    {:sodium, "Sodium", :mg},
    {:potassium, "Potassium", :mg},
    {:phosphorus, "Phosphorus", :mg},
    {:protein, "Protein", :g},
    {:carbs, "Carbohydrate", :g}
  ]

  @doc "The limit keys, as stored."
  def keys, do: @keys

  @doc "The nutrients tracked, `[{key, canonical name, unit}]`."
  def nutrients, do: @nutrients

  @doc """
  The guideline values to pre-fill for `phase` (KDOQI 2020 for `"renal_ckd"`),
  given whether the client has diabetes; `%{}` for other phases.
  """
  def suggested("renal_ckd", diabetes?) do
    {lo, hi} = if diabetes?, do: {0.6, 0.8}, else: {0.55, 0.6}

    %{
      "protein_g_per_kg_min" => lo,
      "protein_g_per_kg_max" => hi,
      "sodium_mg" => 2300,
      "potassium_mg" => nil,
      "phosphorus_mg" => nil
    }
  end

  # Gestational diabetes (8-G): at least 175 g carbohydrate a day (ADA).
  def suggested("gestational_diabetes", _diabetes?),
    do: %{"carbs_g_min" => Mehungry.Professionals.Pregnancy.gdm_carbs_g_min()}

  # Low salt (8-G): under 2,000 mg sodium a day (WHO 2012, adults).
  def suggested("low_salt", _diabetes?), do: %{"sodium_mg" => 2000}

  def suggested(_phase, _diabetes?), do: %{}

  @doc "Form params → a clean limits map: known keys, positive numbers, blanks dropped."
  def normalize(params) when is_map(params) do
    for key <- @keys,
        value = number(Map.get(params, key) || Map.get(params, String.to_atom(key))),
        is_number(value) and value > 0,
        into: %{},
        do: {key, value}
  end

  def normalize(_), do: %{}

  @doc "Whether any limit is set."
  def active?(limits) when is_map(limits), do: normalize(limits) != %{}
  def active?(_), do: false

  @doc """
  The daily limits in absolute terms for a client weighing `weight_kg`:
  `%{protein: {min_g, max_g} | nil, sodium: mg | nil, potassium: mg | nil,
  phosphorus: mg | nil}`.
  """
  def daily(limits, weight_kg) do
    limits = normalize(limits)

    protein =
      case {limits["protein_g_per_kg_min"], limits["protein_g_per_kg_max"], weight_kg} do
        {_, max, w} when is_number(max) and is_number(w) and w > 0 ->
          {round((limits["protein_g_per_kg_min"] || max) * w), round(max * w)}

        _ ->
          nil
      end

    %{
      protein: protein,
      sodium: limits["sodium_mg"],
      potassium: limits["potassium_mg"],
      phosphorus: limits["phosphorus_mg"],
      # A floor, not a ceiling: `{:min, g}`.
      carbs: limits["carbs_g_min"] && {:min, limits["carbs_g_min"]}
    }
  end

  @doc """
  The amounts of the tracked nutrients in one food's nutrient map (already
  scaled to what is eaten): `%{sodium: mg | nil, potassium: mg | nil,
  phosphorus: mg | nil, protein: g | nil}` — nil when the map has no value.
  """
  def amounts(nutrients, tracked \\ @nutrients)

  def amounts(nutrients, tracked) when is_map(nutrients) and map_size(nutrients) > 0 do
    Map.new(tracked, fn {key, name, unit} ->
      {key, nutrients |> NutrientUtils.find_nutrient(name) |> in_unit(unit)}
    end)
  end

  def amounts(_, tracked), do: Map.new(tracked, fn {key, _, _} -> {key, nil} end)

  @doc """
  One day's totals from its items' `amounts/1` (a recipe whose ingredients lack
  a nutrient passed with that key nil): `%{key => %{amount, missing}}`.
  """
  def total(item_amounts, tracked \\ @nutrients) do
    Map.new(tracked, fn {key, _, _} ->
      values = Enum.map(item_amounts, &Map.get(&1, key))

      {key,
       %{
         amount: values |> Enum.filter(&is_number/1) |> Enum.sum() |> Kernel.*(1.0),
         missing: Enum.count(values, &is_nil/1)
       }}
    end)
  end

  @doc """
  A day's status against the limits: `[%{key, amount, missing, limit, over?}]`,
  one per nutrient that has a limit, in display order (protein, sodium,
  potassium, phosphorus). `over?` is true when what is known already exceeds the
  limit (protein: above the top of its range).
  """
  def status(totals, daily) do
    for key <- [:carbs, :protein, :sodium, :potassium, :phosphorus],
        limit = daily[key],
        not is_nil(limit) do
      %{amount: amount, missing: missing} = totals[key]

      # `over?` = outside the limit. Above a maximum is certain even with gaps
      # (the known part already exceeds it); under a minimum only when every
      # food has data — a total with gaps is a lower bound.
      outside? =
        case limit do
          {:min, min} -> missing == 0 and amount < min
          {_lo, hi} -> amount > hi
          max -> amount > max
        end

      %{key: key, amount: amount, missing: missing, limit: limit, over?: outside?}
    end
  end

  @doc """
  Each day of `client_id`'s week from `monday`: `%{date => totals}` (see
  `total/1`), from the calendar's own meals and nutrient pipeline. A recipe
  whose ingredients lack a nutrient counts that nutrient as missing.
  `opts[:planned_by]` counts only that person's untouched meals
  (`History.list_calendar_user_meals/4`).
  """
  def week_totals(client_id, %Date{} = monday, tracked \\ @nutrients, opts \\ []) do
    client_id
    |> History.list_calendar_user_meals(monday, Date.add(monday, 6), opts)
    |> History.format_user_meals(nil)
    |> week_totals_for_meals(monday, tracked)
  end

  @doc """
  `week_totals/3` over the week's meals already formatted
  (`History.format_user_meals/3`, any locale: only the nutrients are read).
  """
  def week_totals_for_meals(meals, %Date{} = monday, tracked \\ @nutrients) do
    by_day = day_totals(meals, tracked)

    for offset <- 0..6, into: %{} do
      date = Date.add(monday, offset)
      {date, Map.get_lazy(by_day, date, fn -> total([], tracked) end)}
    end
  end

  @doc """
  `%{date => totals}` (see `total/2`) for calendar meals already loaded
  (`History.format_user_meals/2`), one entry per date that has a meal. `tracked` is
  the nutrient list `[{key, canonical name, unit}]` (`:g`, `:mg` or `:ug`).
  """
  def day_totals(meals, tracked \\ @nutrients) do
    recipe_ids =
      for m <- meals,
          r <- Map.get(m, :recipe_user_meals, []),
          id = Map.get(r, :recipe_id),
          uniq: true,
          do: id

    gaps = recipes_missing(recipe_ids, tracked)

    meals
    |> Enum.group_by(&meal_date/1)
    |> Map.new(fn {date, day_meals} ->
      {date, day_meals |> Enum.flat_map(&item_amounts(&1, gaps, tracked)) |> total(tracked)}
    end)
  end

  defp meal_date(%{start_dt: %NaiveDateTime{} = dt}), do: NaiveDateTime.to_date(dt)

  @doc """
  Each eaten item of a calendar-shaped meal with its amounts of the `tracked`
  nutrients (scaled to what is eaten) and its display title:
  `[%{title, amounts}]`. A recipe whose ingredients lack a nutrient has it nil.
  """
  def meal_items(meal, gaps, tracked \\ @nutrients) do
    recipes =
      for r <- Map.get(meal, :recipe_user_meals, []) do
        amounts =
          r.recipe_nutrients
          |> NutrientUtils.scale_nutrient_map(NutrientUtils.consumed_fraction(r))
          |> amounts(tracked)
          |> Map.new(fn {key, value} ->
            if MapSet.member?(Map.get(gaps, Map.get(r, :recipe_id), MapSet.new()), key),
              do: {key, nil},
              else: {key, value}
          end)

        %{title: Map.get(r, :title), amounts: amounts}
      end

    others =
      for i <-
            Map.get(meal, :ingredient_user_meals, []) ++ Map.get(meal, :free_food_user_meals, []),
          do: %{
            title: Map.get(i, :title) || Map.get(i, :name),
            amounts: i |> Map.get(:recipe, %{}) |> Map.get(:nutrients) |> amounts(tracked)
          }

    recipes ++ others
  end

  defp item_amounts(meal, gaps, tracked),
    do: meal |> meal_items(gaps, tracked) |> Enum.map(& &1.amounts)

  @doc """
  `%{recipe_id => MapSet of nutrient keys}` some ingredient of the recipe has
  no value for (so the recipe's total for it is a lower bound).
  """
  def recipes_missing(recipe_ids, tracked \\ @nutrients)

  def recipes_missing([], _tracked), do: %{}

  def recipes_missing(recipe_ids, tracked) do
    pairs =
      from(ri in RecipeIngredient,
        where: ri.recipe_id in ^recipe_ids and not is_nil(ri.ingredient_id),
        select: {ri.recipe_id, ri.ingredient_id}
      )
      |> Repo.all()

    ingredient_ids = pairs |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    # One query for every nutrient name the ingredients carry, matched in
    # Elixir the way the stored trees are (`NutrientUtils.find_nutrient/2`):
    # raw USDA "Thiamin" is "Vitamin B1 (Thiamin)", "Sodium, Na" is "Sodium".
    rows =
      from(inu in IngredientNutrient,
        join: n in Nutrient,
        on: n.id == inu.nutrient_id,
        where: inu.ingredient_id in ^ingredient_ids and not is_nil(inu.amount),
        distinct: true,
        select: {inu.ingredient_id, n.name}
      )
      |> Repo.all()

    has =
      for {key, name, _} <- tracked, into: %{} do
        ids =
          for {id, raw} <- rows,
              NutrientUtils.nutrient_name_matches?(raw, name),
              into: MapSet.new(),
              do: id

        {key, ids}
      end

    pairs
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {recipe_id, ings} ->
      missing =
        for {key, _, _} <- tracked,
            Enum.any?(ings, &(not MapSet.member?(has[key], &1))),
            into: MapSet.new(),
            do: key

      {recipe_id, missing}
    end)
  end

  # A node's amount in `unit` (:g, :mg or :ug). Stored trees name the unit
  # "measurement_unit" ("milligram", "microgram", "grammar"…), per-100 g input
  # "unit" ("mg", "µg"); both go through `NutrientUtils.to_grams/2`. A node
  # without a unit is taken as already in the nutrient's unit; a unit that is
  # not a mass (IU) is no value.
  defp in_unit(%{"amount" => a} = node, unit) when is_number(a) do
    case node["unit"] || node["measurement_unit"] do
      u when u in [nil, ""] ->
        a * 1.0

      u ->
        case NutrientUtils.to_grams(a, String.replace(to_string(u), "μ", "µ")) do
          {:ok, grams} -> grams / scale(unit)
          :error -> nil
        end
    end
  end

  defp in_unit(_, _), do: nil

  defp scale(:g), do: 1.0
  defp scale(:mg), do: 0.001
  defp scale(:ug), do: 1.0e-6

  defp number(n) when is_number(n), do: n

  defp number(s) when is_binary(s) do
    case s |> String.trim() |> String.replace(",", ".") |> Float.parse() do
      {f, _} -> f
      :error -> nil
    end
  end

  defp number(_), do: nil
end
