defmodule Mehungry.Professionals.SentPlans do
  @moduledoc """
  Plan history (outside review D-5): the weeks a nutritionist sent to a client,
  each kept as it stood when it was sent.

  The calendar itself cannot answer "what did I give them in March": replacing a
  week deletes the earlier meals, and a week built by hand leaves no draft. So a
  copy is taken at both send points —

    * `record/5` — called by `PlanDrafts.approve/1` and `PlanDrafts.send_week/3`.
      It copies **only the meals the nutritionist put on the calendar**
      (`added_by_id`), never what the client logged.
    * `list/3`, `get/3`, `days/2` — the history on the client's file, read-only.
    * `reopen/5` — makes a new pending draft from a sent week for another week;
      it goes through the normal review (allergy and calorie checks) before it
      reaches the client. The sent week itself is never changed.

  Every read and write is scoped by nutritionist **and** client.
  """

  import Ecto.Query

  alias Mehungry.Food.{Ingredient, IngredientPortion, MeasurementUnit, Recipe}
  alias Mehungry.History
  alias Mehungry.History.MealType
  alias Mehungry.Professionals
  alias Mehungry.Professionals.{PlanDraft, PlanDrafts, SentPlan}
  alias Mehungry.Repo

  @modes ~w(fill_gaps replace_week)
  # How far ahead a week can be reopened for: this week and the next five (one
  # more week of slack for a workspace whose Monday starts before UTC's).
  @max_days_ahead 42

  # ── recording ──────────────────────────────────────────────────────────────────

  @doc """
  Copies the week of `week_start` from the client's calendar into the history:
  the meals `professional_id` put there (without the client's health-data
  consent, only those the client never changed). `source` is `"draft"` or
  `"calendar"`;
  `opts[:plan_draft_id]` links the approved draft.

  `{:ok, sent_plan}`, `{:ok, nil}` when the nutritionist has no meal in that
  week (nothing is written), or `{:error, changeset}`.
  """
  def record(professional_id, client_id, %Date{} = week_start, source, opts \\ []) do
    monday = Date.beginning_of_week(week_start)
    # Without the client's health-data consent a meal they changed is theirs
    # to see, not the nutritionist's (`Professionals.client_calendar_scope/2`).
    %{opts: scope} = Professionals.client_calendar_scope(professional_id, client_id)

    entries =
      client_id
      |> History.list_calendar_user_meals(monday, Date.add(monday, 6), scope)
      |> Enum.filter(&(&1.added_by_id == professional_id))
      |> Enum.sort_by(&{NaiveDateTime.to_iso8601(&1.start_dt), &1.id})
      |> Enum.map(&snapshot_entry(&1, monday))
      |> Enum.reject(&(&1["items"] == [] and &1["free"] == []))

    if entries == [] do
      {:ok, nil}
    else
      %SentPlan{}
      |> SentPlan.changeset(%{
        professional_id: professional_id,
        client_id: client_id,
        start_date: monday,
        sent_at: DateTime.utc_now() |> DateTime.truncate(:second),
        source: source,
        plan_draft_id: opts[:plan_draft_id],
        meals_count: length(entries),
        entries: entries
      })
      # Inside an approval's transaction a failed insert must not abort it
      # (a savepoint exists only inside a transaction).
      |> Repo.insert(if(Repo.in_transaction?(), do: [mode: :savepoint], else: []))
    end
  end

  defp snapshot_entry(meal, monday) do
    %{
      "day_index" => Date.diff(NaiveDateTime.to_date(meal.start_dt), monday) + 1,
      "meal_type" => meal.meal_type,
      "title" => meal.title,
      "items" =>
        Enum.map(meal.recipe_user_meals, &recipe_item/1) ++
          Enum.map(meal.ingredient_user_meals, &ingredient_item/1),
      "free" =>
        Enum.map(meal.free_food_user_meals, fn free ->
          %{
            "name" => free.name,
            "grams" => free.grams,
            "portion_name" => free.portion_name,
            "portions" => free.portions
          }
        end)
    }
  end

  defp recipe_item(row) do
    recipe = loaded(row.recipe)

    %{
      "recipe_id" => row.recipe_id,
      # A copy adapted for one meal can be deleted later; its original stays.
      "adapted_from" => recipe && recipe.meal_only && recipe.adapted_from_recipe_id,
      "name" => recipe && recipe.title,
      "servings" => row.consume_portions,
      "cooking_portions" => row.cooking_portions,
      "leftover" => row.cooking == false
    }
  end

  defp ingredient_item(row) do
    ingredient = loaded(row.ingredient)

    %{
      "ingredient_id" => row.ingredient_id,
      "name" => ingredient && ingredient.name,
      "quantity" => row.quantity,
      "measurement_unit_id" => row.measurement_unit_id,
      "ingredient_portion_id" => row.ingredient_portion_id
    }
  end

  defp loaded(%Ecto.Association.NotLoaded{}), do: nil
  defp loaded(other), do: other

  # ── reading ────────────────────────────────────────────────────────────────────

  @doc """
  The weeks this nutritionist sent to this client, newest first, without their
  meals (`get/3` reads one in full). `[]` when the two are not connected.
  """
  def list(professional_id, client_id, limit \\ 20) do
    if Professionals.get_assignment(professional_id, client_id) do
      Repo.all(
        from s in SentPlan,
          where: s.professional_id == ^professional_id and s.client_id == ^client_id,
          order_by: [desc: s.sent_at, desc: s.id],
          limit: ^limit,
          select: %{
            id: s.id,
            start_date: s.start_date,
            sent_at: s.sent_at,
            source: s.source,
            meals_count: s.meals_count
          }
      )
    else
      []
    end
  end

  @doc "One sent week, only if it is this nutritionist's for this client; else nil."
  def get(professional_id, client_id, id) when is_integer(id) do
    Repo.one(
      from s in SentPlan,
        where: s.id == ^id and s.professional_id == ^professional_id and s.client_id == ^client_id
    )
  end

  def get(_professional_id, _client_id, _id), do: nil

  @doc """
  A sent week laid out for reading: one map per day that has meals, in date
  order, each `%{date, meals: [%{meal_type, title, items: [label]}]}`. Labels
  read like the draft review's (`PlanDrafts.preview/2`, same `opts`); a recipe
  or food deleted since is shown under the name it had when sent, and free-text
  foods are listed.
  """
  def days(%SentPlan{} = sent, opts \\ []) do
    resolved = resolve(sent)

    %PlanDraft{
      start_date: sent.start_date,
      entries:
        Enum.map(resolved, fn entry ->
          %{
            "day_index" => entry.day_index,
            "meal_type" => entry.meal_type,
            "items" => entry.items
          }
        end)
    }
    |> PlanDrafts.preview(opts)
    |> Enum.map(fn day ->
      %{
        date: day.date,
        meals:
          Enum.map(day.meals, fn meal ->
            entry = Enum.at(resolved, meal.index)

            %{
              meal_type: meal.meal_type,
              title: entry.title,
              items: meal.items ++ entry.missing ++ Enum.map(entry.free, &free_label/1)
            }
          end)
      }
    end)
  end

  defp free_label(%{"name" => name, "grams" => grams}) when is_number(grams),
    do: "#{name} · #{format_number(grams)} g"

  defp free_label(%{"name" => name}), do: to_string(name)

  defp format_number(n) when is_float(n) do
    if n == Float.round(n),
      do: Integer.to_string(trunc(n)),
      else: :erlang.float_to_binary(n, decimals: 1)
  end

  defp format_number(n), do: to_string(n)

  # Each stored meal with its items checked against what still exists:
  # `items` (string keys, the draft item shape) can be shown and copied,
  # `missing` are the stored names of the ones that are gone.
  defp resolve(%SentPlan{entries: entries}) do
    items = Enum.flat_map(entries, &(&1["items"] || []))

    recipe_ids =
      items
      |> Enum.flat_map(&[&1["recipe_id"], &1["adapted_from"]])
      |> Enum.filter(&is_integer/1)
      |> Enum.uniq()

    ingredient_ids =
      items |> Enum.map(& &1["ingredient_id"]) |> Enum.filter(&is_integer/1) |> Enum.uniq()

    ids = fn key ->
      items |> Enum.map(& &1[key]) |> Enum.filter(&is_integer/1) |> Enum.uniq()
    end

    recipes = existing(Recipe, recipe_ids)

    # A food whose unit or portion was removed since cannot be written to a
    # calendar again (foreign keys), so it counts as gone too.
    foods = %{
      ingredients: existing(Ingredient, ingredient_ids),
      units: existing(MeasurementUnit, ids.("measurement_unit_id")),
      portions: existing(IngredientPortion, ids.("ingredient_portion_id"))
    }

    Enum.map(entries, fn entry ->
      {kept, missing} =
        (entry["items"] || [])
        |> Enum.map(&resolve_item(&1, recipes, foods))
        |> Enum.split_with(&is_map/1)

      %{
        day_index: entry["day_index"],
        meal_type: entry["meal_type"],
        title: entry["title"],
        items: kept,
        missing: missing,
        free: entry["free"] || []
      }
    end)
  end

  defp existing(_schema, []), do: MapSet.new()

  defp existing(schema, ids),
    do: Repo.all(from r in schema, where: r.id in ^ids, select: r.id) |> MapSet.new()

  # A map when the item can still be used, else the name it had when sent.
  defp resolve_item(%{"recipe_id" => id} = item, recipes, _foods) when is_integer(id) do
    original = item["adapted_from"]

    cond do
      MapSet.member?(recipes, id) ->
        recipe_draft_item(item, id)

      is_integer(original) and MapSet.member?(recipes, original) ->
        recipe_draft_item(item, original)

      true ->
        stored_name(item)
    end
  end

  defp resolve_item(%{"ingredient_id" => id} = item, _recipes, foods) when is_integer(id) do
    if MapSet.member?(foods.ingredients, id) and
         still_there?(foods.units, item["measurement_unit_id"]) and
         still_there?(foods.portions, item["ingredient_portion_id"]),
       do: Map.take(item, ~w(ingredient_id quantity measurement_unit_id ingredient_portion_id)),
       else: stored_name(item)
  end

  defp resolve_item(item, _recipes, _foods), do: stored_name(item)

  defp still_there?(_ids, nil), do: true
  defp still_there?(ids, id), do: MapSet.member?(ids, id)

  defp recipe_draft_item(item, recipe_id) do
    leftover? = item["leftover"] == true
    servings = if is_number(item["servings"]), do: item["servings"], else: 1

    %{
      "recipe_id" => recipe_id,
      "servings" => servings,
      "leftover" => leftover?,
      # An integer column, and never fewer portions cooked than eaten.
      "cooking_portions" =>
        if(leftover?,
          do: 0,
          else: max(int(item["cooking_portions"]) || 2, ceil(servings))
        )
    }
  end

  defp int(n) when is_integer(n) and n > 0, do: n
  defp int(_), do: nil

  defp stored_name(%{"name" => name}) when is_binary(name) and name != "", do: name
  defp stored_name(_item), do: "?"

  # ── reopening ──────────────────────────────────────────────────────────────────

  @doc """
  Makes a pending draft for the week starting `monday` from a sent week, to be
  reviewed and approved like any draft (`mode` is `"fill_gaps"` or
  `"replace_week"`). An older pending draft for the client is discarded. No AI
  runs and no quota is spent; the sent week is not changed.

  Not copied: a recipe or food deleted since (a meal-only adapted copy falls
  back to the recipe it was adapted from), free-text foods, meals without a meal
  slot — counted in `dropped`, per item — and meals on days of the target week
  that are already over (`past`, per meal).

  `{:ok, draft, %{dropped: n, past: n, from: the sent week's Monday}}`, or `{:error, :not_found | :not_assigned |
  :ai_running | :invalid_week | :week_in_past | :invalid_mode | :nothing_to_copy}`
  (or a changeset).
  """
  def reopen(professional_id, client_id, sent_id, %Date{} = monday, mode) do
    with %SentPlan{} = sent <- get(professional_id, client_id, sent_id) || {:error, :not_found},
         %{} <-
           Professionals.get_assignment(professional_id, client_id) || {:error, :not_assigned},
         # A finishing AI run stores its draft over a pending one.
         false <-
           Mehungry.ObanWorkers.NutritionistAgentWorker.running?(professional_id, client_id) &&
             {:error, :ai_running},
         :ok <- check_week(monday),
         true <- mode in @modes || {:error, :invalid_mode} do
      today = Date.utc_today()

      {past, upcoming} =
        sent
        |> resolve()
        |> Enum.split_with(&(Date.compare(Date.add(monday, &1.day_index - 1), today) == :lt))

      {entries, dropped} =
        Enum.reduce(upcoming, {[], 0}, fn entry, {acc, dropped} ->
          gone = length(entry.missing) + length(entry.free)

          cond do
            entry.meal_type not in MealType.all() ->
              {acc, dropped + gone + length(entry.items)}

            entry.items == [] ->
              {acc, dropped + gone}

            true ->
              {[draft_entry(entry) | acc], dropped + gone}
          end
        end)

      case Enum.reverse(entries) do
        [] ->
          {:error, :nothing_to_copy}

        entries ->
          with {:ok, draft} <-
                 PlanDrafts.save_pending(%{
                   professional_id: professional_id,
                   client_id: client_id,
                   start_date: monday,
                   mode: mode,
                   entries: entries,
                   summary: nil,
                   reopened_from_id: sent.id
                 }) do
            {:ok, draft, %{dropped: dropped, past: length(past), from: sent.start_date}}
          end
      end
    end
  end

  defp check_week(%Date{} = monday) do
    this_monday = Date.beginning_of_week(Date.utc_today())

    cond do
      Date.day_of_week(monday) != 1 -> {:error, :invalid_week}
      not PlanDrafts.week_open?(monday) -> {:error, :week_in_past}
      Date.diff(monday, this_monday) > @max_days_ahead -> {:error, :invalid_week}
      true -> :ok
    end
  end

  # Atom keys, as `PlanDrafts.save_pending/1` and the calendar writer read them.
  defp draft_entry(entry) do
    %{
      day_index: entry.day_index,
      meal_type: entry.meal_type,
      items:
        Enum.map(entry.items, fn item ->
          Map.new(item, fn {key, value} -> {String.to_existing_atom(key), value} end)
        end)
    }
  end
end
