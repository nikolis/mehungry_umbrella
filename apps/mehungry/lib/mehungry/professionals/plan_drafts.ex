defmodule Mehungry.Professionals.PlanDrafts do
  @moduledoc """
  The review step between a nutritionist's meal-plan draft and the client's
  calendar. Nothing a draft proposes — written by the AI, or reopened from a
  week sent earlier (`Professionals.SentPlans.reopen/5`) — reaches the client
  until the nutritionist approves it here. Each week that is sent (`approve/1`,
  `send_week/3`) is copied into the plan history (`Professionals.SentPlans`).

    * `save_pending/1` — the worker stores a finished draft (replacing any older
      pending one for the same client).
    * `get_pending/2` + `preview/1` — what the review panel shows: each day's
      meals with recipe and food names.
    * `remove_entry/2` — drop one meal from the draft before approving.
    * `approve/1` — write the draft to the client's calendar (from today on, in
      the existing-meals mode chosen when it was requested).
    * `discard/1` — throw it away; the calendar is untouched.

  Quota is spent when the draft is generated (that is when the AI runs), not on
  approval.
  """

  import Ecto.Query

  alias Mehungry.AI.Agents.MealPlanCore
  alias Mehungry.AI.MealPlanGenerator
  alias Mehungry.Food.{Ingredient, MeasurementUnit, Recipe}
  alias Mehungry.History.MealType
  alias Mehungry.Professionals
  alias Mehungry.Professionals.PlanDraft
  alias Mehungry.Repo

  @doc """
  Stores a finished draft as the client's pending draft. An older pending draft
  for the same nutritionist + client is marked discarded in the same
  transaction.
  """
  def save_pending(%{professional_id: pro_id, client_id: client_id} = attrs) do
    Repo.transaction(fn ->
      pending_query(pro_id, client_id)
      |> Repo.update_all(set: [status: "discarded", updated_at: now()])

      %PlanDraft{}
      |> PlanDraft.changeset(
        attrs
        |> Map.put(:status, "pending")
        |> Map.update(:mode, "fill_gaps", &to_string/1)
        |> Map.update(:entries, [], &dump_entries/1)
      )
      |> Repo.insert()
      |> case do
        {:ok, draft} -> draft
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  @doc """
  Whether this nutritionist has ever had a client draft written, in any status
  (pending, approved or discarded). Ticks the dashboard's "draft a week" step.
  """
  def any_for_professional?(professional_id) do
    Repo.exists?(from d in PlanDraft, where: d.professional_id == ^professional_id)
  end

  @doc "Every draft awaiting this nutritionist's review, oldest first, with its client."
  def list_pending_for_professional(professional_id) do
    Repo.all(
      from d in PlanDraft,
        where: d.professional_id == ^professional_id and d.status == "pending",
        order_by: [asc: d.inserted_at],
        preload: [:client]
    )
  end

  @doc "Whether a draft (any status) was stored for this pair after `datetime`."
  def stored_since?(professional_id, client_id, %DateTime{} = datetime) do
    naive = DateTime.to_naive(datetime)

    Repo.exists?(
      from d in PlanDraft,
        where: d.professional_id == ^professional_id and d.client_id == ^client_id,
        where: d.inserted_at > ^naive
    )
  end

  @doc "The draft awaiting review for this nutritionist + client, or nil."
  def get_pending(professional_id, client_id) do
    Repo.one(pending_query(professional_id, client_id))
  end

  @doc "A pending draft by id, only if it belongs to `professional_id`."
  def get_pending_for(professional_id, draft_id) do
    Repo.one(
      from d in PlanDraft,
        where: d.id == ^draft_id and d.professional_id == ^professional_id,
        where: d.status == "pending"
    )
  end

  defp pending_query(professional_id, client_id) do
    from d in PlanDraft,
      where: d.professional_id == ^professional_id and d.client_id == ^client_id,
      where: d.status == "pending"
  end

  @doc "The draft's entries with atom keys, as `MealPlanGenerator` expects them."
  def entries(%PlanDraft{entries: entries}), do: Enum.map(entries, &load_entry/1)

  @doc """
  The draft laid out for review: one map per day that has meals, in date order,
  each `%{date, meals: [%{index, meal_type, items: [label]}]}`. `index` is the
  entry's position, for `remove_entry/2`. Labels are recipe titles, or food
  name + amount; `(leftovers)` marks a leftover dinner.

  Options (7-C): `:locale` names the dishes and foods in the workspace language
  (recipe translations, food names verified or still AI drafts —
  `Food.workspace_ingredient_names/2`), `:leftovers` is the word for a leftover
  dinner in that language (core has no Gettext).
  """
  def preview(%PlanDraft{} = draft, opts \\ []) do
    entries = entries(draft)
    names = entries |> names_for() |> display_names(opts)
    slot_order = MealType.all() |> Enum.with_index() |> Map.new()

    entries
    |> Enum.with_index()
    |> Enum.group_by(fn {entry, _i} -> Date.add(draft.start_date, entry.day_index - 1) end)
    |> Enum.sort_by(fn {date, _} -> date end, Date)
    |> Enum.map(fn {date, indexed} ->
      meals =
        indexed
        |> Enum.sort_by(fn {entry, _i} -> Map.get(slot_order, entry.meal_type, 99) end)
        |> Enum.map(fn {entry, i} ->
          %{
            index: i,
            meal_type: entry.meal_type,
            items: Enum.map(entry.items, &label(&1, names, opts)),
            # Parallel to `items`: the recipe behind each label (nil for a food),
            # so the review can link to it.
            recipe_ids: Enum.map(entry.items, &Map.get(&1, :recipe_id))
          }
        end)

      %{date: date, meals: meals}
    end)
  end

  @doc """
  Each drafted day's energy and macros, `%{date => NutrientUtils.macro_summary/1}`,
  computed the way the client's calendar will compute them once approved: a
  recipe's stored nutrients scaled by portions eaten ÷ recipe servings
  (`MealPlanGenerator` writes the item's `servings` as `consume_portions`), and a
  food item through `History.scaled_ingredient_nutrient_tree/2`. Leftover dinners
  count (they are eaten). Lets the nutritionist judge a draft before approving.
  """
  def day_nutrition(%PlanDraft{} = draft), do: draft |> day_meals() |> day_nutrition_from_meals()

  @doc "`day_nutrition/1` from meals already loaded with `day_meals/1`."
  def day_nutrition_from_meals(meals_by_date) do
    meals_by_date
    |> Map.new(fn {date, meals} ->
      {date,
       meals
       |> Mehungry.NutrientUtils.summarize_meals_nutrients()
       |> Mehungry.NutrientUtils.macro_summary()}
    end)
  end

  @doc """
  The draft's meals per day, `%{date => [meal]}`, in the shape the calendar's
  nutrient code reads (`recipe_user_meals` with `recipe_id`/`title`,
  `ingredient_user_meals` with a scaled tree) — for `day_nutrition/1` and the
  Plan's vitamins & minerals (`DayMicronutrients.days/2`).
  """
  def day_meals(%PlanDraft{} = draft) do
    entries = entries(draft)
    items = Enum.flat_map(entries, & &1.items)

    recipe_ids =
      items |> Enum.map(&Map.get(&1, :recipe_id)) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    ingredient_ids =
      items
      |> Enum.reject(&Map.get(&1, :recipe_id))
      |> Enum.map(&Map.get(&1, :ingredient_id))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    recipes =
      Repo.all(
        from r in Recipe,
          where: r.id in ^recipe_ids,
          select: {r.id, %{nutrients: r.nutrients, servings: r.servings, title: r.title}}
      )
      |> Map.new()

    ingredients =
      from(i in Ingredient, where: i.id in ^ingredient_ids)
      |> Repo.all()
      |> Repo.preload([:ingredient_portions, ingredient_nutrients: [nutrient: :measurement_unit]])
      |> Map.new(&{&1.id, &1})

    gram_ids = Mehungry.Food.NutrientCalculation.gram_unit_ids()

    entries
    |> Enum.group_by(&Date.add(draft.start_date, &1.day_index - 1))
    |> Map.new(fn {date, day_entries} ->
      {date, Enum.map(day_entries, &calendar_shape(&1, recipes, ingredients, gram_ids))}
    end)
  end

  # One draft entry in the shape NutrientUtils.summarize_meals_nutrients/1 reads
  # from a calendar meal.
  defp calendar_shape(entry, recipes, ingredients, gram_ids) do
    {recipe_items, food_items} =
      Enum.split_with(entry.items, &is_integer(Map.get(&1, :recipe_id)))

    %{
      recipe_user_meals:
        for item <- recipe_items, recipe = recipes[item.recipe_id] do
          %{
            recipe_id: item.recipe_id,
            title: recipe.title,
            recipe_nutrients: recipe.nutrients || %{},
            servings: recipe.servings,
            consume_portions: Map.get(item, :servings) || 1
          }
        end,
      ingredient_user_meals:
        for item <- food_items, ingredient = ingredients[Map.get(item, :ingredient_id)] do
          tree =
            Mehungry.History.scaled_ingredient_nutrient_tree(
              %{
                ingredient: ingredient,
                measurement_unit_id: Map.get(item, :measurement_unit_id),
                ingredient_portion_id: Map.get(item, :ingredient_portion_id),
                quantity: Map.get(item, :quantity) || 1.0
              },
              gram_ids
            )

          %{title: ingredient.name, recipe: %{nutrients: tree}}
        end
    }
  end

  @main_meals ~w(breakfast lunch dinner)

  @doc """
  What each day of the draft's week will look like once approved, checked
  against the client's calorie `band` (`CalorieBand`, or nil): one map per day
  from the first day approval can still write (today, or the week start) to the
  week's end —

      %{date, draft_kcal, existing_kcal, total_kcal, fit, missing}

  In `fill_gaps` mode the client's existing meals stay, so they count towards the
  day (`existing_kcal`) and a slot they already fill is not missing. Without the
  client's health-data consent `existing_kcal` counts only the meals this
  nutritionist planned and the client never changed
  (`Professionals.client_calendar_scope/2`); any filled slot still counts. `fit` is
  `:below | :above | :within`, or nil without a band. `missing` lists the main
  meals (breakfast, lunch, dinner) the day will still lack.
  """
  def check(%PlanDraft{} = draft, band, today \\ Date.utc_today()) do
    first = if Date.compare(today, draft.start_date) == :gt, do: today, else: draft.start_date
    last = Date.add(draft.start_date, 6)

    if Date.compare(first, last) == :gt do
      []
    else
      do_check(draft, band, first, last)
    end
  end

  defp do_check(draft, band, first, last) do
    fill_gaps? = draft.mode != "replace_week"
    nutrition = day_nutrition(draft)

    {existing, occupied} =
      if fill_gaps?,
        do:
          {MealPlanCore.existing_day_kcal(
             draft.client_id,
             first,
             last,
             Professionals.client_calendar_scope(draft.professional_id, draft.client_id).opts
           ), MealPlanCore.occupied_cells(draft.client_id, first, last)},
        else: {%{}, MapSet.new()}

    planned =
      draft
      |> entries()
      |> Enum.group_by(
        &Date.add(draft.start_date, &1.day_index - 1),
        & &1.meal_type
      )

    Date.range(first, last)
    |> Enum.map(fn date ->
      key = Date.to_string(date)
      draft_kcal = round_kcal(get_in(nutrition, [date, :energy_kcal]))
      existing_kcal = round_kcal(Map.get(existing, key))
      total = draft_kcal + existing_kcal
      types = Map.get(planned, date, [])

      missing =
        Enum.reject(@main_meals, fn type ->
          type in types or MapSet.member?(occupied, {key, MealType.label(type)})
        end)

      %{
        date: date,
        draft_kcal: draft_kcal,
        existing_kcal: existing_kcal,
        total_kcal: total,
        fit: fit(total, band),
        missing: missing
      }
    end)
  end

  @doc """
  The draft's dishes and foods that contain one of the client's allergies
  (`ClientAllergies.for_file/2`): `[%{date, meal_type, item, codes}]`, where
  `codes` are the allergen / intolerance codes found in the recipe title, its
  ingredients' names, or the food's name — the same substring test the planner's
  guards apply. Catches drafts made before an allergy was recorded.
  """
  def allergen_hits(%PlanDraft{} = draft, allergies, opts \\ []) do
    draft
    |> item_marks(allergies, opts)
    |> Enum.filter(&(&1.codes != []))
    |> Enum.map(&Map.delete(&1, :low_lactose))
  end

  @doc """
  Every drafted item any view marks (7-B): `[%{date, meal_type, item, codes,
  low_lactose}]` — an allergy (`codes`, what `allergen_hits/2` keeps) or a
  low-lactose dairy food a lactose-intolerant client eats on purpose. `item` is
  the label `preview/2` shows — pass it the same `opts` — so a view finds an
  item's mark by `{date, meal_type, item}` (`marks_by_item/1`).
  """
  def item_marks(%PlanDraft{} = draft, allergies, opts \\ []) do
    if Mehungry.Professionals.ClientAllergies.checkable?(allergies),
      do: draft_item_marks(draft, allergies, opts),
      else: []
  end

  @doc "`%{{date, meal_type, item} => mark}` from `item_marks/2` or `allergen_hits/2`."
  def marks_by_item(marks),
    do: Map.new(marks, &{{&1.date, &1.meal_type, &1.item}, &1})

  defp draft_item_marks(draft, allergies, opts) do
    entries = entries(draft)
    names = names_for(entries)
    shown = display_names(names, opts)
    items = Enum.flat_map(entries, & &1.items)

    recipe_ids = for %{recipe_id: id} <- items, is_integer(id), uniq: true, do: id
    ingredients_by_recipe = Mehungry.Food.ingredient_names_by_recipe(recipe_ids)

    for entry <- entries,
        item <- entry.items,
        # The catalogue names and the names shown are both checked.
        texts = item_texts(item, names, ingredients_by_recipe) ++ item_texts(item, shown, %{}),
        mark = Mehungry.Professionals.ClientAllergies.item_mark(texts, allergies),
        mark.codes != [] or mark.low_lactose do
      Map.merge(mark, %{
        date: Date.add(draft.start_date, entry.day_index - 1),
        meal_type: entry.meal_type,
        item: label(item, shown, opts)
      })
    end
    |> Enum.sort_by(
      &{Date.to_iso8601(&1.date), Enum.find_index(MealType.all(), fn t -> t == &1.meal_type end)}
    )
  end

  defp item_texts(%{recipe_id: id}, names, by_recipe) when is_integer(id),
    do: [Map.get(names.recipes, id, "") | Map.get(by_recipe, id, [])]

  defp item_texts(%{ingredient_id: id}, names, _by_recipe) when is_integer(id),
    do: [Map.get(names.ingredients, id, "")]

  defp item_texts(_item, _names, _by_recipe), do: []

  @doc "The days of `check/3` that need the nutritionist's attention before approving."
  def issues(checked_days) do
    Enum.filter(checked_days, &(&1.fit in [:below, :above] or &1.missing != []))
  end

  defp fit(_kcal, nil), do: nil
  defp fit(kcal, %{min: min}) when kcal < min, do: :below
  defp fit(kcal, %{max: max}) when kcal > max, do: :above
  defp fit(_kcal, _band), do: :within

  defp round_kcal(n) when is_number(n), do: round(n)
  defp round_kcal(_), do: 0

  @doc """
  Puts a removed entry back at `index` (undo of `remove_entry/2`). `raw_entry` is
  the stored entry, read with `raw_entry/2` before removing it.
  """
  def restore_entry(%PlanDraft{status: "pending"} = draft, index, raw_entry)
      when is_integer(index) and is_map(raw_entry) do
    index = index |> max(0) |> min(length(draft.entries))

    draft
    |> PlanDraft.changeset(%{entries: List.insert_at(draft.entries, index, raw_entry)})
    |> Repo.update()
  end

  def restore_entry(_draft, _index, _entry), do: {:error, :not_pending}

  @doc "The stored (raw) entry at `index`, for undo, or nil."
  def raw_entry(%PlanDraft{entries: entries}, index) when is_integer(index),
    do: Enum.at(entries, index)

  @doc """
  Swaps `old_recipe_id` for `new_recipe_id` in the entry at `index` of a
  pending draft and in the rest of that day — a recipe appears twice in a day
  only as a lunch and its leftover dinner, which are the same cooked dish.
  Used when the nutritionist adapts a drafted recipe to the client's macros
  (`Food.MacroAdapter`).
  """
  def replace_recipe(%PlanDraft{status: "pending"} = draft, index, old_recipe_id, new_recipe_id)
      when is_integer(index) do
    case Enum.at(draft.entries, index) do
      nil ->
        {:error, :not_found}

      %{"day_index" => day} ->
        entries =
          Enum.map(draft.entries, fn
            %{"day_index" => ^day} = entry ->
              Map.update(entry, "items", [], fn items ->
                Enum.map(items, fn
                  %{"recipe_id" => ^old_recipe_id} = item ->
                    Map.put(item, "recipe_id", new_recipe_id)

                  item ->
                    item
                end)
              end)

            entry ->
              entry
          end)

        # Nothing matched (the draft changed meanwhile): say so, so the caller
        # drops the copy instead of reporting it as used.
        matched? =
          Enum.any?(draft.entries, fn e ->
            e["day_index"] == day and
              Enum.any?(e["items"] || [], &(&1["recipe_id"] == old_recipe_id))
          end)

        if not matched? do
          {:error, :not_found}
        else
          with {:ok, updated} <-
                 draft |> PlanDraft.changeset(%{entries: entries}) |> Repo.update() do
            delete_unused_adapted_copies(draft, updated)
            {:ok, updated}
          end
        end
    end
  end

  def replace_recipe(_draft, _index, _old, _new), do: {:error, :not_pending}

  @doc "Removes the entry at `index` from a pending draft."
  def remove_entry(%PlanDraft{status: "pending"} = draft, index) when is_integer(index) do
    if index >= 0 and index < length(draft.entries) do
      # Its adapted copies stay: the review offers Undo (`restore_entry`). They
      # are no longer listed on the draft, so approve/discard don't see them —
      # an unused copy is hidden clutter, never deleted by guesswork.
      draft
      |> PlanDraft.changeset(%{entries: List.delete_at(draft.entries, index)})
      |> Repo.update()
    else
      {:error, :not_found}
    end
  end

  def remove_entry(_draft, _index), do: {:error, :not_pending}

  @doc """
  Writes a pending draft to the client's calendar and marks it approved.

  Days before today are skipped (a client's past days hold what they actually
  ate). Returns `{:ok, draft}` (with `meals_created`), or
  `{:error, :not_pending | :not_assigned | :week_in_past | :no_meals_created |
  :replace_failed}`. On an error the draft stays pending, except `:not_pending`.
  """
  @doc """
  The client opened their calendar on `from`..`to` (5-J): approved drafts whose
  week overlaps it and that they hadn't seen are marked seen now. One update;
  later views leave the first time alone.
  """
  def mark_seen(client_id, %Date{} = from, %Date{} = to) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    {count, _} =
      from(d in PlanDraft,
        where:
          d.client_id == ^client_id and d.status == "approved" and is_nil(d.client_seen_at) and
            d.start_date <= ^to and d.start_date >= ^Date.add(from, -6)
      )
      |> Repo.update_all(set: [client_seen_at: now])

    count
  end

  @doc """
  Whether the week starting `week_start` was sent to the client, and whether
  they opened it, or nil: `%{sent_at, client_seen_at, seen_known?}`. Sent means
  an approved draft overlapping the week (5-J) or the week sent with "Send to
  client" (8-E), whichever is later. Only a draft records when the client opened
  it (`seen_known?`); a week sent by hand doesn't.
  """
  def delivery(professional_id, client_id, %Date{} = week_start) do
    draft =
      from(d in PlanDraft,
        where:
          d.professional_id == ^professional_id and d.client_id == ^client_id and
            d.status == "approved" and d.start_date <= ^Date.add(week_start, 6) and
            d.start_date >= ^Date.add(week_start, -6),
        order_by: [desc: d.approved_at],
        limit: 1,
        select: %{approved_at: d.approved_at, client_seen_at: d.client_seen_at}
      )
      |> Repo.one()

    sent =
      case last_sent_at(professional_id, client_id, week_start) do
        %NaiveDateTime{} = at -> DateTime.from_naive!(at, "Etc/UTC")
        nil -> nil
      end

    case {draft, sent} do
      {nil, nil} ->
        nil

      {nil, sent} ->
        %{sent_at: sent, client_seen_at: nil, seen_known?: false}

      {draft, sent} when is_nil(sent) ->
        %{sent_at: draft.approved_at, client_seen_at: draft.client_seen_at, seen_known?: true}

      {draft, sent} ->
        # Sent again after the draft: the draft's "seen" may predate it.
        if DateTime.compare(sent, draft.approved_at) == :gt and
             DateTime.diff(sent, draft.approved_at) > 60 do
          %{sent_at: sent, client_seen_at: nil, seen_known?: false}
        else
          %{sent_at: draft.approved_at, client_seen_at: draft.client_seen_at, seen_known?: true}
        end
    end
  end

  def approve(%PlanDraft{id: id}) do
    id
    |> approve_in_transaction()
    |> tap(fn
      # The calendar write pokes the client's open apps, but inside the
      # transaction; poke again now the meals are committed — and tell the
      # client, whose app may be closed (P1-11).
      {:ok, draft} ->
        Mehungry.History.broadcast_meals_changed(draft.client_id)
        notify_published(draft)

        Professionals.log_client_access(draft.professional_id, draft.client_id, "plan_approved",
          details: %{"week" => draft.start_date}
        )

        # Copies made for meals that were skipped (days already over, or taken
        # in fill-gaps mode) are not on the calendar: drop them.
        delete_unused_adapted_copies(draft)

      _ ->
        :ok
    end)
  end

  defp notify_published(%PlanDraft{} = draft) do
    notify_week(draft.professional_id, draft.client_id, draft.start_date, draft.meals_created)
  end

  # The client is told in the app (and by push) and, when they can be emailed,
  # by email; a client with no login yet is not (they can't open it).
  defp notify_week(professional_id, client_id, %Date{} = monday, meals) do
    Mehungry.Notifications.emit(client_id, "plan_published",
      actor_id: professional_id,
      subject_type: "meal_plan_week",
      data: %{
        "start_date" => Date.to_iso8601(monday),
        "meals_created" => meals,
        "professional_name" => Professionals.professional_display_name(professional_id)
      }
    )

    Mehungry.ObanWorkers.ClientConnectionMailerWorker.enqueue_plan_published(%{
      professional_id: professional_id,
      client_id: client_id,
      start_date: monday
    })
  end

  @doc """
  How a plan reaches `client` (worklist 8-E): `:app_and_email` (they can log in
  and have a real address), `:app`, or `:no_login` (a managed client who hasn't
  claimed their account — the plan reaches them only as a printout / PDF).
  """
  def client_reach(%Mehungry.Accounts.User{} = client) do
    cond do
      Mehungry.Accounts.managed_unclaimed?(client) -> :no_login
      Mehungry.ObanWorkers.ClientConnectionMailerWorker.emailable?(client) -> :app_and_email
      true -> :app
    end
  end

  @doc """
  Sends the client the week starting `monday` as it stands on their calendar
  (8-E "Send to client"): the same notice and email an approved draft sends.
  `{:ok, delivery}` (see `client_reach/1`), or `{:error, :not_assigned | :no_login
  | :empty_week}`.
  """
  def send_week(professional_id, client_id, %Date{} = monday) do
    if Professionals.get_assignment(professional_id, client_id) do
      client = Mehungry.Accounts.get_user!(client_id)
      sunday = Date.add(monday, 6)

      case {client_reach(client),
            Mehungry.History.count_user_meals_in_date_range(client_id, monday, sunday)} do
        {:no_login, _} ->
          {:error, :no_login}

        {_, 0} ->
          {:error, :empty_week}

        {delivery, meals} ->
          record_sent(professional_id, client_id, monday, "calendar")
          notify_week(professional_id, client_id, monday, meals)

          Professionals.log_client_access(professional_id, client_id, "plan_sent",
            details: %{"week" => monday}
          )

          {:ok, delivery}
      end
    else
      {:error, :not_assigned}
    end
  end

  @doc """
  When the client was last sent the week starting `monday` by this nutritionist
  (an approved draft or "Send to client"), or nil.
  """
  def last_sent_at(professional_id, client_id, %Date{} = monday) do
    week = Date.to_iso8601(monday)

    from(n in Mehungry.Notifications.Notification,
      where: n.recipient_id == ^client_id and n.actor_id == ^professional_id,
      where: n.type == "plan_published",
      where: fragment("?->>'start_date' = ?", n.data, ^week),
      select: max(n.inserted_at)
    )
    |> Repo.one()
  end

  # The plan history never blocks sending a week: a failed copy is logged.
  defp record_sent(professional_id, client_id, week_start, source, opts \\ []) do
    case Professionals.SentPlans.record(professional_id, client_id, week_start, source, opts) do
      {:ok, _sent} ->
        :ok

      {:error, reason} ->
        require Logger

        Logger.error(
          "plan history: week #{week_start} of client #{client_id} not recorded: #{inspect(reason)}"
        )

        :ok
    end
  end

  defp approve_in_transaction(id) do
    Repo.transaction(fn ->
      draft = Repo.one(from d in PlanDraft, where: d.id == ^id, lock: "FOR UPDATE")

      with %PlanDraft{status: "pending"} <- draft || {:error, :not_pending},
           %{} <-
             Professionals.get_assignment(draft.professional_id, draft.client_id) ||
               {:error, :not_assigned},
           true <- week_open?(draft.start_date) || {:error, :week_in_past},
           {:ok, [_ | _] = created, _skipped} <-
             MealPlanGenerator.persist_entries_to_calendar(
               entries(draft),
               draft.client_id,
               draft.start_date,
               MealPlanGenerator.parse_mode(draft.mode),
               # Without the client's health-data consent, replace clears only
               # the meals this nutritionist planned and the client never
               # changed — never meals they cannot see.
               [from: Date.utc_today()] ++
                 Professionals.client_calendar_scope(draft.professional_id, draft.client_id).opts
             ) do
        # The nutritionist prescribed these (the client calendar tells them
        # apart from what the client logged).
        Mehungry.History.mark_added_by(Enum.map(created, & &1.id), draft.professional_id)

        approved =
          draft
          |> PlanDraft.changeset(%{
            status: "approved",
            approved_at: now(),
            meals_created: length(created)
          })
          |> Repo.update!()

        # The week as the client now has it goes into the plan history (D-5).
        record_sent(draft.professional_id, draft.client_id, draft.start_date, "draft",
          plan_draft_id: draft.id
        )

        approved
      else
        %PlanDraft{} -> Repo.rollback(:not_pending)
        {:ok, [], _skipped} -> Repo.rollback(:no_meals_created)
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @doc "Discards a pending draft. The calendar is untouched."
  def discard(%PlanDraft{status: "pending"} = draft) do
    with {:ok, discarded} <- draft |> PlanDraft.changeset(%{status: "discarded"}) |> Repo.update() do
      delete_unused_adapted_copies(draft)
      {:ok, discarded}
    end
  end

  def discard(_draft), do: {:error, :not_pending}

  # Adapted copies (`meal_only`) made for this draft's meals that nothing uses
  # any more — not the draft as it now stands, not a calendar meal — are
  # deleted instead of piling up unseen in the client's account.
  defp delete_unused_adapted_copies(draft_before, draft_after \\ nil) do
    still_used = if draft_after, do: recipe_ids(draft_after), else: []

    (recipe_ids(draft_before) -- still_used)
    |> Mehungry.Food.delete_unused_meal_copies(draft_before.client_id)
  end

  defp recipe_ids(%PlanDraft{} = draft) do
    draft
    |> entries()
    |> Enum.flat_map(& &1.items)
    |> Enum.map(&Map.get(&1, :recipe_id))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  @doc "Can meals still be added for the week starting `start_date`?"
  def week_open?(%Date{} = start_date),
    do: Date.compare(Date.add(start_date, 6), Date.utc_today()) != :lt

  # ── jsonb <-> entries ──────────────────────────────────────────────────────────

  @item_keys ~w(recipe_id part leftover cooking_portions servings ingredient_id quantity measurement_unit_id ingredient_portion_id)a

  defp dump_entries(entries) do
    Enum.map(entries, fn entry ->
      %{
        "day_index" => entry.day_index,
        "meal_type" => entry.meal_type,
        "items" =>
          entry
          |> Mehungry.AI.Agents.MealPlanCore.entry_items()
          |> Enum.map(fn item ->
            for {k, v} <- item, k in @item_keys, into: %{}, do: {to_string(k), v}
          end)
      }
    end)
  end

  defp load_entry(entry) do
    %{
      day_index: entry["day_index"],
      meal_type: entry["meal_type"],
      items:
        Enum.map(entry["items"] || [], fn item ->
          for k <- @item_keys, Map.has_key?(item, to_string(k)), into: %{} do
            {k, item[to_string(k)]}
          end
        end)
    }
  end

  # ── labels ─────────────────────────────────────────────────────────────────────

  defp names_for(entries) do
    items = Enum.flat_map(entries, & &1.items)

    ids = fn key ->
      items |> Enum.map(&Map.get(&1, key)) |> Enum.reject(&is_nil/1) |> Enum.uniq()
    end

    %{
      recipes: names(Recipe, :title, ids.(:recipe_id)),
      ingredients: names(Ingredient, :name, ids.(:ingredient_id)),
      units: names(MeasurementUnit, :name, ids.(:measurement_unit_id))
    }
  end

  defp names(_schema, _field, []), do: %{}

  defp names(schema, column, ids) do
    Repo.all(from r in schema, where: r.id in ^ids, select: {r.id, field(r, ^column)})
    |> Map.new()
  end

  # Names in the workspace language over the catalogue's English (7-C).
  defp display_names(names, opts) do
    case opts[:locale] do
      locale when locale in [nil, "en", "En"] ->
        names

      locale ->
        recipe_titles =
          for {id, %{title: title}} <-
                Mehungry.Food.load_recipe_translations_map(Map.keys(names.recipes), locale),
              is_binary(title) and title != "",
              into: %{},
              do: {id, title}

        %{
          recipes: Map.merge(names.recipes, recipe_titles),
          ingredients:
            Map.merge(
              names.ingredients,
              Mehungry.Food.workspace_ingredient_names(Map.keys(names.ingredients), locale)
            ),
          units:
            Map.merge(
              names.units,
              Mehungry.Food.Localization.unit_display_names(Map.keys(names.units), locale)
            )
        }
    end
  end

  defp label(%{recipe_id: id} = item, names, opts) when is_integer(id) do
    title = Map.get(names.recipes, id, "Recipe ##{id}")
    servings = Map.get(item, :servings) || 1
    title = if servings > 1, do: "#{title} ×#{format_number(servings)}", else: title

    if Map.get(item, :leftover),
      do: "#{title} (#{Keyword.get(opts, :leftovers, "leftovers")})",
      else: title
  end

  defp label(%{ingredient_id: id} = item, names, _opts) do
    name = Map.get(names.ingredients, id, "Food ##{id}")
    unit = Map.get(names.units, Map.get(item, :measurement_unit_id))
    qty = Map.get(item, :quantity)

    case {qty, unit} do
      {q, u} when is_number(q) and is_binary(u) -> "#{name} · #{format_number(q)} #{u}"
      _ -> name
    end
  end

  defp label(_item, _names, _opts), do: "?"

  defp format_number(n) when is_float(n) do
    if n == Float.round(n),
      do: Integer.to_string(trunc(n)),
      else: :erlang.float_to_binary(n, decimals: 1)
  end

  defp format_number(n), do: to_string(n)

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
