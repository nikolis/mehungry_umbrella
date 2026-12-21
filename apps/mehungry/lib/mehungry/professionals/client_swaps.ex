defmodule Mehungry.Professionals.ClientSwaps do
  @moduledoc """
  A client swaps a food their nutritionist planned for an equivalent from the
  nutritionist's exchange lists (outside review D-11), on the web calendar.

  Only where it is safe to call two foods equivalent:

    * the meal is the client's own, planned by their **current** nutritionist,
      on today or a later day;
    * the client file has daily exchange counts (the client already sees the
      counts and the lists on their copy of the plan, so nothing new is shown);
    * the food sits in exactly **one** group of the practice's lists — a food
      in two (lentils as meat **and** "+1 starch") is no one-for-one exchange.

  The other foods of that group are offered in the amount that counts the same
  (`Exchanges.equivalent_grams/3`), leaving out anything the plan itself would
  keep out: recorded allergies and hard avoids (`Professionals.client_allergies/2`),
  the client's own allergens, intolerances and "never" foods, their avoid list,
  off-diet foods, foods unsafe in pregnancy when the file is in pregnancy mode,
  and foods the dietary phase excludes. Filters only remove foods: the client
  is never told why. A swap is re-checked against this list on the server.
  """

  import Ecto.Query, warn: false

  alias Mehungry.Accounts
  alias Mehungry.Accounts.FoodPreferences
  alias Mehungry.AI.Agents.MealPlanCore
  alias Mehungry.AI.Agents.MealPlanCore.Preferences
  alias Mehungry.Food.Exchanges
  alias Mehungry.Food.NutrientCalculation
  alias Mehungry.History

  alias Mehungry.Professionals

  alias Mehungry.Professionals.{
    ClientAllergies,
    DietaryPhase,
    Pregnancy,
    PregnancyFoodSafety,
    TutorClientAssignment
  }

  alias Mehungry.Repo

  @doc """
  The client's current nutritionist and file when swaps are on for them (a
  file with at least one positive daily exchange count), else nil.
  """
  def context(client_id) do
    with %{professional_id: pid} when not is_nil(pid) <-
           Repo.get_by(TutorClientAssignment, client_id: client_id),
         %{} = record <- Professionals.get_client_record_by_user(pid, client_id),
         true <- Exchanges.normalize_plan(record.exchange_plan || %{}) != %{} do
      %{professional_id: pid, record: record}
    else
      _ -> nil
    end
  end

  @doc """
  What the calendar needs to show a Swap button, once per week load:
  `%{professional_id, ingredient_ids}` — the current nutritionist (nil when
  swaps are off) and the foods that sit in exactly one group of their lists.
  """
  def swappable(client_id) do
    case context(client_id) do
      nil ->
        %{professional_id: nil, ingredient_ids: MapSet.new()}

      %{professional_id: pid} ->
        index = pid |> Exchanges.foods_by_group() |> single_group_index()
        %{professional_id: pid, ingredient_ids: MapSet.new(Map.keys(index))}
    end
  end

  @doc """
  The equivalents the client may swap logged food `ium_id` for:
  `{:ok, %{item: %{id, title, grams}, group, options: [%{ingredient_id, group,
  name, grams, measure}], original}}` — `original` (the planned food, to go
  back to) only when the row was swapped. Errors: `:not_found` (not the
  client's), `:not_planned` (not their current nutritionist's meal),
  `:past_day`, `:not_swappable`.
  """
  def options(client_id, ium_id, locale \\ "en") do
    with {:ok, prep} <- prepare(client_id, ium_id, locale) do
      {:ok, Map.take(prep, [:item, :group, :options, :original])}
    end
  end

  @doc """
  Swaps logged food `ium_id` for `ingredient_id` — which must be one of
  `options/3` (`:not_allowed` otherwise; the amount is always the server's) —
  or, given the planned food of a swapped row, puts it back.
  """
  def swap(client_id, ium_id, ingredient_id) do
    with {:ok, prep} <- prepare(client_id, ium_id, "en") do
      cond do
        prep.original && ingredient_id == prep.original.ingredient_id ->
          History.unswap_ingredient_item(client_id, ium_id)

        option = Enum.find(prep.options, &(&1.ingredient_id == ingredient_id)) ->
          History.swap_ingredient_item(client_id, ium_id, %{
            ingredient_id: option.ingredient_id,
            grams: option.grams,
            swapped_from: snapshot(prep)
          })

        true ->
          {:error, :not_allowed}
      end
    end
  end

  # ── internals ────────────────────────────────────────────────────────────────

  defp prepare(client_id, ium_id, locale) do
    with %{} = ium <- History.get_user_ingredient_user_meal(client_id, ium_id) || :not_found,
         :ok <- planned_by_current(ium, client_id),
         :ok <- not_past(ium),
         %{} = ctx <- context(client_id) || :not_swappable,
         {:ok, base} <- base(ium),
         by_group = Exchanges.foods_by_group(ctx.professional_id),
         index = single_group_index(by_group),
         group when is_binary(group) <- Map.get(index, base.ingredient_id) || :not_swappable,
         %{portion_g: base_portion} when is_number(base_portion) and base_portion > 0 <-
           Enum.find(Map.get(by_group, group, []), &(&1.ingredient_id == base.ingredient_id)) ||
             :not_swappable do
      foods = group_foods(group, locale, ctx.professional_id)

      name = fn id, fallback ->
        Enum.find_value(foods, fallback, &(&1.ingredient_id == id && &1.name))
      end

      options =
        foods
        |> Enum.reject(&(&1.ingredient_id in [base.ingredient_id, ium.ingredient_id]))
        |> Enum.filter(&Map.has_key?(index, &1.ingredient_id))
        |> safe_for(client_id, ctx)
        |> Enum.map(fn f ->
          grams = Exchanges.equivalent_grams(base.grams, base_portion, f.portion_g)

          %{
            ingredient_id: f.ingredient_id,
            group: group,
            name: f.name,
            grams: grams,
            measure: if(grams == f.portion_g, do: measure(f, locale))
          }
        end)

      original =
        if ium.swapped_from do
          %{
            ingredient_id: base.ingredient_id,
            name: name.(base.ingredient_id, snapshot_name(ium.swapped_from, locale)),
            grams: base.grams
          }
        end

      {:ok,
       %{
         ium: ium,
         base: base,
         group: group,
         professional_id: ctx.professional_id,
         item: %{
           id: ium.id,
           title: name.(ium.ingredient_id, ium.ingredient && ium.ingredient.name),
           grams: current_grams(ium)
         },
         options: options,
         original: original
       }}
    else
      reason when is_atom(reason) -> {:error, reason}
      {:error, _} = error -> error
      _ -> {:error, :not_swappable}
    end
  end

  defp planned_by_current(ium, client_id) do
    case Repo.get_by(TutorClientAssignment, client_id: client_id) do
      %{professional_id: pid} when not is_nil(pid) ->
        if ium.user_meal.added_by_id == pid, do: :ok, else: :not_planned

      _ ->
        :not_planned
    end
  end

  defp not_past(ium) do
    if Date.compare(NaiveDateTime.to_date(ium.user_meal.start_dt), Date.utc_today()) == :lt,
      do: :past_day,
      else: :ok
  end

  # What was planned: from the swap record when the row was swapped (so
  # repeated swaps count from the original), else the row as it stands.
  defp base(%{swapped_from: %{"ingredient_id" => id, "grams" => grams} = from})
       when is_integer(id) and is_number(grams) and grams > 0 do
    {:ok,
     %{
       ingredient_id: id,
       quantity: from["quantity"],
       measurement_unit_id: from["measurement_unit_id"],
       ingredient_portion_id: from["ingredient_portion_id"],
       grams: grams * 1.0
     }}
  end

  defp base(ium) do
    case current_grams(ium) do
      g when is_number(g) and g > 0 ->
        {:ok,
         %{
           ingredient_id: ium.ingredient_id,
           quantity: ium.quantity,
           measurement_unit_id: ium.measurement_unit_id,
           ingredient_portion_id: ium.ingredient_portion_id,
           grams: g
         }}

      _ ->
        :not_swappable
    end
  end

  defp current_grams(ium) do
    ingredient = Repo.preload(ium.ingredient, :ingredient_portions)

    NutrientCalculation.calculate_gram_weight(
      ingredient,
      ium.measurement_unit_id,
      ium.ingredient_portion_id,
      ium.quantity,
      NutrientCalculation.gram_unit_ids()
    )
    |> case do
      g when is_number(g) -> Float.round(g * 1.0, 1)
      _ -> nil
    end
  end

  # `%{ingredient_id => group}` for the foods in exactly one group.
  defp single_group_index(by_group) do
    by_group
    |> Enum.flat_map(fn {group, foods} ->
      foods |> Enum.map(& &1.ingredient_id) |> Enum.uniq() |> Enum.map(&{&1, group})
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.flat_map(fn
      {id, [group]} -> [{id, group}]
      _ -> []
    end)
    |> Map.new()
  end

  defp group_foods(group, locale, professional_id) do
    case Exchanges.lists_for([group], locale, professional_id) do
      [%{foods: foods} | _] -> foods
      _ -> []
    end
  end

  # The filters the plan itself applies (see the moduledoc).
  defp safe_for([], _client_id, _ctx), do: []

  defp safe_for(foods, client_id, %{professional_id: pid, record: record}) do
    allergies = Professionals.client_allergies(pid, client_id)
    guards = Preferences.guard_opts(FoodPreferences.summary(client_id))
    profile = Accounts.get_user_profile_by_user_id(client_id)
    avoid = MealPlanCore.avoid_terms(profile)
    pregnant? = Pregnancy.pregnant?(Professionals.get_current_intake(record.id))

    on_diet =
      foods
      |> Enum.map(&%{id: &1.ingredient_id})
      |> MealPlanCore.reject_off_diet_ingredients(
        MealPlanCore.diet_mode_for_diet(profile && profile.diet)
      )
      |> MapSet.new(& &1.id)

    foods
    |> Enum.filter(&MapSet.member?(on_diet, &1.ingredient_id))
    |> Enum.reject(fn f ->
      names = [f.name | f.match_names]

      (ClientAllergies.checkable?(allergies) and
         ClientAllergies.codes_in_names(names, allergies) != []) or
        MealPlanCore.matched_avoid_terms(names, guards[:allergen_terms] || []) != [] or
        MealPlanCore.matched_avoid_terms(names, avoid) != [] or
        (pregnant? and PregnancyFoodSafety.unsafe?(names)) or
        Enum.any?(names, &DietaryPhase.excludes?(record.dietary_phase, &1))
    end)
    |> MealPlanCore.reject_avoided_words(
      guards[:avoid_word_terms] || [],
      &Enum.join([&1.name | &1.match_names], " | ")
    )
  end

  defp measure(food, locale) do
    el = locale in ["el", "Gr"] and is_binary(food.measure_el) and food.measure_el != ""
    if el, do: food.measure_el, else: food.measure_en
  end

  # What was planned, with its name in both languages, for the nutritionist's
  # calendar and "Back to the planned food" (kept from an earlier swap by
  # `History.swap_ingredient_item/3`).
  defp snapshot(%{ium: %{swapped_from: %{} = from}}), do: from

  defp snapshot(%{ium: ium, base: base, group: group, professional_id: pid}) do
    fallback = ium.ingredient && ium.ingredient.name

    name_in = fn locale ->
      Enum.find_value(
        group_foods(group, locale, pid),
        fallback,
        &(&1.ingredient_id == base.ingredient_id && &1.name)
      )
    end

    %{
      "ingredient_id" => base.ingredient_id,
      "quantity" => base.quantity,
      "measurement_unit_id" => base.measurement_unit_id,
      "ingredient_portion_id" => base.ingredient_portion_id,
      "grams" => base.grams,
      "name_en" => name_in.("en"),
      "name_el" => name_in.("el")
    }
  end

  @doc "The planned food's name from a swap record, in `locale`."
  def snapshot_name(%{} = from, locale) do
    if locale in ["el", "Gr"] and is_binary(from["name_el"]) and from["name_el"] != "",
      do: from["name_el"],
      else: from["name_en"] || from["name_el"]
  end

  def snapshot_name(_, _locale), do: nil
end
