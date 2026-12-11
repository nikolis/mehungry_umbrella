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
  def amounts(nutrients) when is_map(nutrients) and map_size(nutrients) > 0 do
    Map.new(@nutrients, fn {key, name, unit} ->
      {key, nutrients |> NutrientUtils.find_nutrient(name) |> in_unit(unit)}
    end)
  end

  def amounts(_), do: Map.new(@nutrients, fn {key, _, _} -> {key, nil} end)

  @doc """
  One day's totals from its items' `amounts/1` (a recipe whose ingredients lack
  a nutrient passed with that key nil): `%{key => %{amount, missing}}`.
  """
  def total(item_amounts) do
    Map.new(@nutrients, fn {key, _, _} ->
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
  """
  def week_totals(client_id, %Date{} = monday) do
    meals =
      client_id
      |> History.list_calendar_user_meals(monday, Date.add(monday, 6))
      |> History.format_user_meals(nil)

    recipe_ids =
      for m <- meals, r <- Map.get(m, :recipe_user_meals, []), uniq: true, do: r.recipe_id

    gaps = recipes_missing(recipe_ids)
    by_day = Enum.group_by(meals, &NaiveDateTime.to_date(&1.start_dt))

    for offset <- 0..6, into: %{} do
      date = Date.add(monday, offset)

      {date,
       date |> then(&Map.get(by_day, &1, [])) |> Enum.flat_map(&item_amounts(&1, gaps)) |> total()}
    end
  end

  defp item_amounts(meal, gaps) do
    recipes =
      for r <- Map.get(meal, :recipe_user_meals, []) do
        r.recipe_nutrients
        |> NutrientUtils.scale_nutrient_map(NutrientUtils.consumed_fraction(r))
        |> amounts()
        |> Map.new(fn {key, value} ->
          if MapSet.member?(Map.get(gaps, r.recipe_id, MapSet.new()), key),
            do: {key, nil},
            else: {key, value}
        end)
      end

    others =
      for i <-
            Map.get(meal, :ingredient_user_meals, []) ++ Map.get(meal, :free_food_user_meals, []),
          do: i |> Map.get(:recipe, %{}) |> Map.get(:nutrients) |> amounts()

    recipes ++ others
  end

  @doc """
  `%{recipe_id => MapSet of nutrient keys}` some ingredient of the recipe has
  no value for (so the recipe's total for it is a lower bound).
  """
  def recipes_missing([]), do: %{}

  def recipes_missing(recipe_ids) do
    pairs =
      from(ri in RecipeIngredient,
        where: ri.recipe_id in ^recipe_ids and not is_nil(ri.ingredient_id),
        select: {ri.recipe_id, ri.ingredient_id}
      )
      |> Repo.all()

    ingredient_ids = pairs |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    has =
      for {key, name, _} <- @nutrients, into: %{} do
        ids =
          from(inu in IngredientNutrient,
            join: n in Nutrient,
            on: n.id == inu.nutrient_id,
            where: inu.ingredient_id in ^ingredient_ids and not is_nil(inu.amount),
            where: ilike(n.name, ^"#{name}%"),
            distinct: true,
            select: inu.ingredient_id
          )
          |> Repo.all()
          |> MapSet.new()

        {key, ids}
      end

    pairs
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {recipe_id, ings} ->
      missing =
        for {key, _, _} <- @nutrients,
            Enum.any?(ings, &(not MapSet.member?(has[key], &1))),
            into: MapSet.new(),
            do: key

      {recipe_id, missing}
    end)
  end

  defp in_unit(%{"amount" => a, "unit" => u}, :mg) when is_number(a), do: to_mg(a, u)

  defp in_unit(%{"amount" => a, "unit" => u}, :g) when is_number(a) do
    case u |> to_string() |> String.downcase() |> String.trim() do
      u when u in ["g", ""] -> a * 1.0
      "mg" -> a / 1000.0
      _ -> nil
    end
  end

  defp in_unit(%{"amount" => a}, :g) when is_number(a), do: a * 1.0
  defp in_unit(%{"amount" => a}, :mg) when is_number(a), do: a * 1.0
  defp in_unit(_, _), do: nil

  defp to_mg(a, unit) do
    case unit |> to_string() |> String.downcase() |> String.trim() do
      "mg" -> a * 1.0
      "g" -> a * 1000.0
      u when u in ["µg", "μg", "ug", "mcg"] -> a / 1000.0
      "" -> a * 1.0
      _ -> nil
    end
  end

  defp number(n) when is_number(n), do: n

  defp number(s) when is_binary(s) do
    case s |> String.trim() |> String.replace(",", ".") |> Float.parse() do
      {f, _} -> f
      :error -> nil
    end
  end

  defp number(_), do: nil
end
