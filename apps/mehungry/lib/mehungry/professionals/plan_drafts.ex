defmodule Mehungry.Professionals.PlanDrafts do
  @moduledoc """
  The review step between a nutritionist's AI meal-plan draft and the client's
  calendar. Nothing an AI draft proposes reaches the client until the
  nutritionist approves it here.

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
  """
  def preview(%PlanDraft{} = draft) do
    entries = entries(draft)
    names = names_for(entries)
    slot_order = MealType.ordered() |> Enum.with_index() |> Map.new()

    entries
    |> Enum.with_index()
    |> Enum.group_by(fn {entry, _i} -> Date.add(draft.start_date, entry.day_index - 1) end)
    |> Enum.sort_by(fn {date, _} -> date end, Date)
    |> Enum.map(fn {date, indexed} ->
      meals =
        indexed
        |> Enum.sort_by(fn {entry, _i} -> Map.get(slot_order, entry.meal_type, 99) end)
        |> Enum.map(fn {entry, i} ->
          %{index: i, meal_type: entry.meal_type, items: Enum.map(entry.items, &label(&1, names))}
        end)

      %{date: date, meals: meals}
    end)
  end

  @doc "Removes the entry at `index` from a pending draft."
  def remove_entry(%PlanDraft{status: "pending"} = draft, index) when is_integer(index) do
    if index >= 0 and index < length(draft.entries) do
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
  def approve(%PlanDraft{id: id}) do
    id
    |> approve_in_transaction()
    |> tap(fn
      # The calendar write pokes the client's open apps, but inside the
      # transaction; poke again now the meals are committed.
      {:ok, draft} -> Mehungry.History.broadcast_meals_changed(draft.client_id)
      _ -> :ok
    end)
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
               from: Date.utc_today()
             ) do
        draft
        |> PlanDraft.changeset(%{
          status: "approved",
          approved_at: now(),
          meals_created: length(created)
        })
        |> Repo.update!()
      else
        %PlanDraft{} -> Repo.rollback(:not_pending)
        {:ok, [], _skipped} -> Repo.rollback(:no_meals_created)
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @doc "Discards a pending draft. The calendar is untouched."
  def discard(%PlanDraft{status: "pending"} = draft) do
    draft |> PlanDraft.changeset(%{status: "discarded"}) |> Repo.update()
  end

  def discard(_draft), do: {:error, :not_pending}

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

  defp label(%{recipe_id: id} = item, names) when is_integer(id) do
    title = Map.get(names.recipes, id, "Recipe ##{id}")
    servings = Map.get(item, :servings) || 1
    title = if servings > 1, do: "#{title} ×#{format_number(servings)}", else: title
    if Map.get(item, :leftover), do: "#{title} (leftovers)", else: title
  end

  defp label(%{ingredient_id: id} = item, names) do
    name = Map.get(names.ingredients, id, "Food ##{id}")
    unit = Map.get(names.units, Map.get(item, :measurement_unit_id))
    qty = Map.get(item, :quantity)

    case {qty, unit} do
      {q, u} when is_number(q) and is_binary(u) -> "#{name} · #{format_number(q)} #{u}"
      _ -> name
    end
  end

  defp label(_item, _names), do: "?"

  defp format_number(n) when is_float(n) do
    if n == Float.round(n),
      do: Integer.to_string(trunc(n)),
      else: :erlang.float_to_binary(n, decimals: 1)
  end

  defp format_number(n), do: to_string(n)

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
