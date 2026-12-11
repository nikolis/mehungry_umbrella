defmodule MehungryWeb.Api.V1.MealController do
  @moduledoc """
  Calendar / meal planner (spec §9). Weekly range, single day, CRUD, consume,
  and daily nutrition. Backed by `Mehungry.History` + `History.MealType`.
  """
  use MehungryWeb, :controller

  require Logger

  import MehungryWeb.Api.V1.JSON.Helpers

  alias Mehungry.History
  alias Mehungry.History.MealType
  alias Mehungry.AI.MealPlanGenerator
  alias Mehungry.MealPlanJobs
  alias Mehungry.NutrientUtils
  alias MehungryWeb.Api.MealPlanWorker
  alias MehungryWeb.Api.V1.Locale
  alias MehungryWeb.Api.V1.MealJSON

  action_fallback MehungryWeb.Api.V1.FallbackController

  def index(conn, params) do
    with {:ok, start_date} <- parse_date(params["start"]),
         {:ok, end_date} <- parse_date(params["end"]) do
      meals = History.list_user_meals_in_range(uid(conn), start_date, end_date)
      # A week their nutritionist sent is now seen (5-J), as on the web calendar.
      Mehungry.Professionals.PlanDrafts.mark_seen(uid(conn), start_date, end_date)
      json(conn, MealJSON.range(meals, start_date, end_date))
    end
  end

  def day(conn, %{"date" => date}) do
    meals = History.list_history_user_meals_for_user(uid(conn), date)

    with {:ok, d} <- Date.from_iso8601(to_string(date)),
         do: Mehungry.Professionals.PlanDrafts.mark_seen(uid(conn), d, d)

    json(conn, MealJSON.day(meals, date))
  end

  def create(conn, params) do
    with {:ok, attrs} <- meal_attrs(params, uid(conn)),
         {:ok, meal} <- History.create_user_meal(attrs, added_by: uid(conn)) do
      conn |> put_status(:created) |> json(data(MealJSON.meal(reload(meal.id, uid(conn)))))
    end
  end

  def update(conn, %{"id" => id} = params) do
    with {:ok, meal} <- fetch_meal(uid(conn), id),
         {:ok, attrs} <- meal_attrs(params, uid(conn), meal),
         {:ok, meal} <- History.update_user_meal(meal, attrs, changed_by: uid(conn)) do
      json(conn, data(MealJSON.meal(reload(meal.id, uid(conn)))))
    end
  end

  def delete(conn, %{"id" => id}) do
    with {:ok, meal} <- fetch_meal(uid(conn), id),
         {:ok, _} <- History.delete_user_meal(meal) do
      send_resp(conn, :no_content, "")
    end
  end

  def consume(conn, %{"id" => id} = params) do
    with {:ok, _meal} <- fetch_meal(uid(conn), id),
         {:ok, meal} <- add_consume(uid(conn), id, params) do
      json(conn, data(MealJSON.meal(reload(meal.id, uid(conn)))))
    end
  end

  def nutrition(conn, %{"date" => date} = params) do
    summary =
      History.list_history_user_meals_for_user(uid(conn), date)
      |> History.format_user_meals()
      |> NutrientUtils.summarize_meals_nutrients()
      # Localize the nutrient names to the request locale — the same labels the
      # web calendar's daily breakdown shows (spec §Language).
      |> localize_nutrients(Locale.resolve(conn, params))

    json(conn, data(%{date: date, nutrition: summary}))
  end

  @doc """
  POST /api/v1/meals/plan-with-ai — quota-gated async generation. Returns 202 +
  job id; the client watches `meal_plan:<user_id>` or polls `plan_status`.

  `existing_meals` chooses what happens to meals already in the target week:
  `"fill_gaps"` (default — keep them, fill only empty slots) or `"replace_week"`.
  Runs through the same `MealPlanWorker` the web calendar uses.
  """
  def plan_with_ai(conn, params) do
    user_id = uid(conn)

    case MealPlanJobs.check_quota(user_id) do
      :ok ->
        attrs = %{
          user_id: user_id,
          start_date: parse_optional_date(params["start"]),
          days: params["days"],
          notes: params["notes"],
          mode: params["existing_meals"] |> MealPlanGenerator.parse_mode() |> to_string()
        }

        # Row + Oban job commit together, so a 202 always has a job behind it.
        case MealPlanWorker.enqueue(attrs) do
          {:ok, job} ->
            conn |> put_status(:accepted) |> json(data(%{job_id: job.id, status: "queued"}))

          {:error, %Ecto.Changeset{} = changeset} ->
            {:error, changeset}

          {:error, reason} ->
            Logger.error("plan-with-ai enqueue failed: #{inspect(reason)}")
            {:error, :upstream_error}
        end

      {:error, :quota_exceeded} ->
        {:error, :quota_exceeded}
    end
  end

  @doc "GET /api/v1/meals/plan-with-ai/:job_id — poll async generation status."
  def plan_status(conn, %{"job_id" => id}) do
    case MealPlanJobs.get_job(parse_int(id), uid(conn)) do
      nil ->
        {:error, :not_found}

      job ->
        # An orphaned `generating` row (worker hard-killed) resolves to `error`
        # here, so the client never polls forever.
        job = MealPlanJobs.fail_if_stale(job)

        json(
          conn,
          data(%{job_id: job.id, status: job.status, result: job.result, error: job.error})
        )
    end
  end

  # ── attrs ──────────────────────────────────────────────────────────────

  defp meal_attrs(params, user_id, existing \\ nil) do
    meal_type = Map.get(params, "meal_type", existing && existing.meal_type)

    with {:ok, start_dt} <- start_dt(params, meal_type, existing) do
      attrs =
        %{
          "user_id" => user_id,
          "meal_type" => meal_type,
          "title" => params["title"],
          "start_dt" => start_dt,
          "end_dt" => NaiveDateTime.add(start_dt, 1800, :second)
        }
        |> put_if(
          params,
          "recipe_user_meals",
          &recipe_user_meals(&1, existing_recipe_user_meals(existing))
        )
        |> put_if(params, "ingredient_user_meals", &ingredient_user_meals/1)
        |> put_if(params, "free_food_user_meals", &free_food_user_meals/1)

      {:ok, attrs}
    end
  end

  defp start_dt(%{"date" => date} = _params, meal_type, _existing) when is_binary(date) do
    with {:ok, d} <- Date.from_iso8601(date) do
      {:ok, NaiveDateTime.new!(d, MealType.slot_time(meal_type))}
    else
      _ -> {:error, :bad_request}
    end
  end

  defp start_dt(_params, meal_type, %{start_dt: %NaiveDateTime{} = dt}) do
    {:ok, NaiveDateTime.new!(NaiveDateTime.to_date(dt), MealType.slot_time(meal_type))}
  end

  defp start_dt(_params, _meal_type, _existing), do: {:error, :bad_request}

  # Map the spec's `{recipe_id, servings}` onto the schema's required
  # consume_portions/cooking_portions.
  #
  # On edit the mobile body carries no child id, so we reconcile each incoming
  # recipe against the meal's existing `recipe_user_meals` (by `recipe_id`) and
  # carry forward the matched row's `id`. That makes `cast_assoc` *update* the row
  # in place instead of `on_replace: :delete`-ing and re-inserting it — which
  # would otherwise raise an FK violation when a `consume_recipe_user_meals` row
  # still references the deleted recipe_user_meal (a meal the user already logged
  # as eaten), and would also drop that consume history. `existing` is `[]` on
  # create, so new meals behave exactly as before.
  defp recipe_user_meals(list, existing) when is_list(list) do
    {mapped, _remaining} =
      Enum.map_reduce(list, existing, fn rum, remaining ->
        servings = rum["servings"] || rum["consume_portions"] || 1
        {matched, remaining} = pop_by_recipe(remaining, rum["recipe_id"])

        attrs =
          %{
            "recipe_id" => rum["recipe_id"],
            "consume_portions" => servings,
            # Cooked portions follow what is eaten (as before), rounded up to
            # whole portions since `servings` may be half a portion. A leftover
            # row cooks nothing and keeps that.
            "cooking_portions" => rum["cooking_portions"] || cooking_portions(matched, servings)
          }
          |> maybe_put_id(matched)

        {attrs, remaining}
      end)

    mapped
  end

  # Pop the first existing recipe_user_meal matching `recipe_id` (so duplicates of
  # the same recipe each bind to a distinct existing row), returning it + the rest.
  defp cooking_portions(%{cooking: false, cooking_portions: n}, _servings), do: n
  defp cooking_portions(_matched, servings), do: whole_portions(servings)

  defp whole_portions(n) when is_number(n), do: (n * 1.0) |> Float.ceil() |> trunc() |> max(0)

  defp whole_portions(n) when is_binary(n) do
    case Float.parse(n) do
      {f, _} -> whole_portions(f)
      :error -> 1
    end
  end

  defp whole_portions(_), do: 1

  defp pop_by_recipe(existing, recipe_id) do
    case Enum.find_index(existing, &(&1.recipe_id == recipe_id)) do
      nil -> {nil, existing}
      idx -> {Enum.at(existing, idx), List.delete_at(existing, idx)}
    end
  end

  defp maybe_put_id(attrs, %{id: id}), do: Map.put(attrs, "id", id)
  defp maybe_put_id(attrs, _), do: attrs

  defp existing_recipe_user_meals(%{recipe_user_meals: rums}) when is_list(rums), do: rums
  defp existing_recipe_user_meals(_), do: []

  # A logged ingredient resolves to a unit the same way the calendar form does:
  # the client may send the signed `unit_selection` (positive → measurement unit,
  # negative → `-ingredient_portion_id`) and let `IngredientUserMeal.changeset/2`
  # split it, or pass the resolved `measurement_unit_id` / `ingredient_portion_id`
  # FKs directly. Both are forwarded; a blank `unit_selection` is dropped by the
  # changeset so the explicit FKs win.
  defp ingredient_user_meals(list) when is_list(list) do
    Enum.map(list, fn ium ->
      %{
        "ingredient_id" => ium["ingredient_id"],
        "measurement_unit_id" => ium["measurement_unit_id"],
        "ingredient_portion_id" => ium["ingredient_portion_id"],
        "unit_selection" => ium["unit_selection"],
        "quantity" => ium["quantity"]
      }
    end)
  end

  # Arbitrary "free food" entries (fast food etc. not in our DB). The client is
  # the source of truth for the per-100g nutrition and the amount: either grams
  # directly, or portion_grams × portions. We resolve total grams here (the
  # scaling source of truth) and keep the portion metadata for display. Entries
  # with neither grams nor a portion pair resolve to nil grams and fail the
  # FreeFoodUserMeal changeset's `grams` required/positive check.
  defp free_food_user_meals(list) when is_list(list) do
    Enum.map(list, fn ff ->
      %{
        "name" => ff["name"],
        "grams" => resolve_grams(ff),
        "nutrients_per_100g" => normalize_per_100g(ff["nutrients_per_100g"]),
        "portion_name" => ff["portion_name"],
        "portion_grams" => ff["portion_grams"],
        "portions" => ff["portions"]
      }
    end)
  end

  # Grams mode wins when present; otherwise portion mode (portion_grams × portions).
  defp resolve_grams(%{"grams" => g}) when is_number(g), do: g

  defp resolve_grams(%{"portion_grams" => pg, "portions" => p})
       when is_number(pg) and is_number(p),
       do: pg * p

  defp resolve_grams(_), do: nil

  # Store the client's per-100g nutrients canonically as
  # %{"<name>" => %{"unit" => ..., "amount" => ...}} (the recipe.nutrients :map
  # convention) so the daily summary merges by nutrient name. Accepts the list
  # form `[{name,unit,amount}]` the client sends, or an already-canonical map.
  defp normalize_per_100g(list) when is_list(list) do
    for %{"name" => name} = n <- list, is_binary(name) and name != "", into: %{} do
      {name, %{"unit" => n["unit"], "amount" => n["amount"]}}
    end
  end

  defp normalize_per_100g(map) when is_map(map), do: map
  defp normalize_per_100g(_), do: %{}

  # The mobile tick posts `{recipe_id}` (the serialized recipe carries `recipe_id`,
  # not the internal `recipe_user_meal_id`). Resolve it against the meal's loaded
  # recipe rows and toggle that recipe's consumed state. 404 if the meal has no
  # such recipe.
  defp add_consume(user_id, id, params) do
    meal = History.get_user_meal_raw!(user_id, id)

    case Enum.find(meal.recipe_user_meals, &(&1.recipe_id == params["recipe_id"])) do
      nil -> {:error, :not_found}
      rum -> History.toggle_recipe_consumed(meal, rum)
    end
  end

  # ── helpers ──────────────────────────────────────────────────────────────

  defp fetch_meal(user_id, id) do
    {:ok, History.get_user_meal_raw!(user_id, id)}
  rescue
    Ecto.NoResultsError -> {:error, :not_found}
  end

  defp reload(id, user_id) do
    [start_date, end_date] = day_bounds(id, user_id)
    History.list_user_meals_in_range(user_id, start_date, end_date) |> Enum.find(&(&1.id == id))
  end

  defp day_bounds(id, user_id) do
    meal = History.get_user_meal!(user_id, id)
    date = NaiveDateTime.to_date(meal.start_dt)
    [date, date]
  end

  defp parse_date(nil), do: {:error, :bad_request}

  defp parse_date(str) do
    case Date.from_iso8601(str) do
      {:ok, d} -> {:ok, d}
      _ -> {:error, :bad_request}
    end
  end

  defp parse_optional_date(nil), do: nil

  defp parse_optional_date(str) do
    case Date.from_iso8601(str) do
      {:ok, d} -> d
      _ -> nil
    end
  end

  defp parse_int(v) when is_integer(v), do: v
  defp parse_int(v) when is_binary(v), do: String.to_integer(v)

  defp put_if(attrs, params, key, fun) do
    case Map.fetch(params, key) do
      {:ok, value} when is_list(value) -> Map.put(attrs, key, fun.(value))
      _ -> attrs
    end
  end

  defp uid(conn), do: conn.assigns.current_user.id
end
