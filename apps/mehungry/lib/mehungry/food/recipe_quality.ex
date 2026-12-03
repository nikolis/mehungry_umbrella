defmodule Mehungry.Food.RecipeQuality do
  @moduledoc """
  The **recipe filter**: a saved entry that is not really a recipe stays private
  and gets no cover image. See `docs/implementation/food/recipe_quality_filter.md`.

  Two stages, one verdict stored on the recipe (`recipes.quality_status`):

    1. **Rules** (`rule_reasons/1`) — instant, at save: fewer than 2 ingredients,
       almost no food by weight per serving, or steps with almost no text.
    2. **AI judge** (`Mehungry.AI.RecipeQualityJudge`) — in the background, only
       for recipes that pass the rules.

  Statuses: `nil` unchecked · `"passed"` · `"failed"` (forced private) ·
  `"rechecking"` (a failed recipe whose edit passes the rules and awaits the
  judge — still private) · `"approved"` (admin override, never re-failed).

  Imports (`recipes.source` set) and approved recipes are exempt.

    * `check_after_save/3` is the hook `Food.create_recipe/1` and
      `Food.update_recipe/2` call. It also owns the cover-image enqueue: a new
      recipe gets its image only after the judge passes it.
    * `judge_recipe/2` is the single-recipe background check
      (`RecipeQualityCheckWorker`).
    * `enqueue_sweep/0` + `run_batch/1` check every unchecked recipe from
      `/professional/recipes` — the Oban-UI-connected pattern
      (`docs/reference_architecture/oban_ui_connected_worker.md`): a durable
      `RecipeQualityRun`, a self-re-enqueueing worker on `:ai_agents`, and
      `{:recipe_quality_run, run}` broadcasts on `topic/0`.
  """

  import Ecto.Query
  require Logger

  alias Mehungry.AI.RecipeQualityJudge
  alias Mehungry.Food.{Recipe, RecipeQualityRun}
  alias Mehungry.Food.NutrientCalculation
  alias Mehungry.ObanWorkers.RecipeQualityCheckWorker
  alias Mehungry.Repo

  @topic "recipe_quality_runs"

  @min_ingredients 2
  @min_grams_per_serving 20
  @min_step_chars 40

  @reasons ~w(too_few_ingredients too_little_food no_real_steps ai_not_a_recipe)

  # Attrs that change what the recipe says; a save touching none of them (the
  # image worker writing `image_url`, say) does not need a new AI verdict.
  @content_keys ~w(title description servings steps recipe_ingredients)

  def topic, do: @topic

  @doc "Every reason code the filter can give."
  def reasons, do: @reasons

  @doc "Is the save-time check on? (Off in the test env unless a test enables it.)"
  def enabled_on_save?, do: Application.get_env(:mehungry, :recipe_quality_on_save, true)

  # ── rules ────────────────────────────────────────────────────────────────────

  @doc """
  The rule-stage reasons a recipe fails for (`[]` = passes). Pure; the recipe
  needs `recipe_ingredients: [ingredient: :ingredient_portions]` loaded —
  `load/1` does that. `gram_unit_ids` can be passed in to avoid re-querying it
  per recipe.
  """
  def rule_reasons(%Recipe{} = recipe, gram_unit_ids \\ nil) do
    rows = loaded(recipe.recipe_ingredients)

    []
    |> add_if(no_real_steps?(recipe), "no_real_steps")
    |> add_if(too_little_food?(recipe, rows, gram_unit_ids), "too_little_food")
    |> add_if(too_few_ingredients?(rows), "too_few_ingredients")
  end

  defp too_few_ingredients?(rows) do
    rows |> Enum.map(& &1.ingredient_id) |> Enum.reject(&is_nil/1) |> Enum.uniq() |> length() <
      @min_ingredients
  end

  # Skipped (false) when any row's weight cannot be resolved: an unknown portion
  # contributes 0 g, which would fail a perfectly good recipe.
  defp too_little_food?(_recipe, [], _gram_unit_ids), do: false

  defp too_little_food?(recipe, rows, gram_unit_ids) do
    gram_unit_ids = gram_unit_ids || NutrientCalculation.gram_unit_ids()
    weights = Enum.map(rows, &row_grams(&1, gram_unit_ids))

    if Enum.any?(weights, &(&1 == :unknown)) do
      false
    else
      servings =
        if is_integer(recipe.servings) and recipe.servings > 0, do: recipe.servings, else: 1

      Enum.sum(weights) / servings < @min_grams_per_serving
    end
  end

  defp row_grams(row, gram_unit_ids) do
    quantity = NutrientCalculation.safe_to_float(row.quantity)

    cond do
      quantity <= 0 ->
        0.0

      MapSet.member?(gram_unit_ids, row.measurement_unit_id) ->
        quantity

      not match?(%{ingredient_portions: [_ | _]}, row.ingredient) ->
        :unknown

      true ->
        case NutrientCalculation.calculate_gram_weight(
               row.ingredient,
               row.measurement_unit_id,
               row.ingredient_portion_id,
               quantity,
               gram_unit_ids
             ) do
          grams when grams > 0 -> grams
          _ -> :unknown
        end
    end
  end

  defp no_real_steps?(recipe) do
    text =
      (recipe.steps || [])
      |> Enum.map_join(" ", &(&1.description || ""))
      |> String.replace(~r/\s+/u, " ")
      |> String.trim()

    String.length(text) < @min_step_chars
  end

  defp add_if(list, true, reason), do: [reason | list]
  defp add_if(list, _false, _reason), do: list

  defp loaded(rows) when is_list(rows), do: rows
  defp loaded(_not_loaded), do: []

  @doc "The recipe with what the rules and the judge need preloaded, or nil."
  def load(recipe_id) do
    case load_many([recipe_id]) do
      [recipe] -> recipe
      [] -> nil
    end
  end

  defp load_many(ids) do
    from(r in Recipe, where: r.id in ^ids, order_by: r.id)
    |> Repo.all()
    |> Repo.preload(recipe_ingredients: [:measurement_unit, ingredient: :ingredient_portions])
  end

  @doc "Imports and admin-approved recipes are never filtered."
  def exempt?(%Recipe{quality_status: "approved"}), do: true
  def exempt?(%Recipe{source: source}) when is_binary(source) and source != "", do: true
  def exempt?(%Recipe{}), do: false

  # ── save hook ────────────────────────────────────────────────────────────────

  @doc """
  Runs after a successful `create_recipe/1` (`:create`) or `update_recipe/2`
  (`:update`) and returns the recipe with its verdict fields current, so the
  caller can tell the author what happened.

    * rules fail → forced private, `"failed"`, no image, no AI call
    * rules pass → the judge is queued (when the content changed); a recipe that
      was failed stays private as `"rechecking"` until the judge passes it. The
      cover image of a new recipe is queued by the judge, after a pass.
  """
  def check_after_save(%Recipe{} = saved, attrs, action) when action in [:create, :update] do
    cond do
      not enabled_on_save?() or exempt?(saved) ->
        if action == :create, do: enqueue_image(saved)
        saved

      true ->
        case rule_reasons(load(saved.id)) do
          [] -> rules_passed(saved, attrs, action)
          reasons -> mark_failed(saved, reasons, nil)
        end
    end
  end

  defp rules_passed(saved, attrs, action) do
    held? = saved.quality_status in ["failed", "rechecking"]

    cond do
      held? ->
        saved =
          write(saved,
            private: true,
            quality_status: "rechecking",
            quality_reasons: [],
            quality_note: nil,
            quality_checked_at: nil
          )

        enqueue_judge(saved.id, attrs)
        saved

      action == :create or content_change?(attrs) ->
        # Unstamp, so the sweep picks the recipe up if the judge never answers.
        saved = write(saved, quality_checked_at: nil)
        enqueue_judge(saved.id, attrs)
        saved

      true ->
        saved
    end
  end

  defp content_change?(attrs) when is_map(attrs) do
    Enum.any?(Map.keys(attrs), &(to_string(&1) in @content_keys))
  end

  defp content_change?(_), do: true

  defp enqueue_judge(recipe_id, attrs) do
    RecipeQualityCheckWorker.enqueue_recipe(recipe_id, keep_private: asked_private?(attrs))
  end

  defp asked_private?(attrs) when is_map(attrs),
    do: (attrs["private"] || attrs[:private]) in [true, "true"]

  defp asked_private?(_), do: false

  # ── verdicts ─────────────────────────────────────────────────────────────────

  @doc """
  The background check of one recipe: rules again (the recipe may have changed
  since it was queued), then the AI judge. `{:error, reason}` when the judge
  could not be reached — the worker retries, then calls `fail_open/1`.

  Options: `:keep_private` — the author asked for a private recipe, so a pass
  does not publish it.
  """
  def judge_recipe(recipe_id, opts \\ []) do
    case load(recipe_id) do
      nil ->
        :ok

      recipe ->
        cond do
          exempt?(recipe) ->
            :ok

          (reasons = rule_reasons(recipe)) != [] ->
            mark_failed(recipe, reasons, nil, notify: true)
            :ok

          true ->
            with {:ok, verdicts} <- RecipeQualityJudge.impl().judge(judge_inputs([recipe])) do
              apply_verdict(recipe, Map.get(verdicts, recipe.id, %{real: true}),
                notify: true,
                image: true,
                keep_private: opts[:keep_private] == true
              )

              :ok
            end
        end
    end
  end

  @doc """
  The judge could not be reached after every retry: let the recipe through (a
  recipe held for a re-check is published, a new one gets its image) but leave
  it unstamped, so the next sweep judges it.
  """
  def fail_open(recipe_id) do
    case Repo.get(Recipe, recipe_id) do
      nil ->
        :ok

      %Recipe{quality_status: "rechecking"} = recipe ->
        recipe = write(recipe, private: false, quality_status: nil)
        enqueue_image(recipe)
        :ok

      %Recipe{quality_status: "failed"} ->
        :ok

      recipe ->
        enqueue_image(recipe)
        :ok
    end
  end

  # Writes the judge's verdict. A pass publishes a recipe the filter was holding
  # private (unless `:keep_private`) and, with `:image`, queues its cover image.
  defp apply_verdict(recipe, %{real: false} = verdict, opts) do
    mark_failed(recipe, ["ai_not_a_recipe"], verdict[:reason], opts)
  end

  defp apply_verdict(recipe, _pass, opts) do
    held? = recipe.quality_status in ["failed", "rechecking"]

    set = [
      quality_status: "passed",
      quality_reasons: [],
      quality_note: nil,
      quality_checked_at: now()
    ]

    set = if held? and not (opts[:keep_private] == true), do: [{:private, false} | set], else: set

    recipe = write(recipe, set)
    if opts[:image], do: enqueue_image(recipe)
    recipe
  end

  @doc """
  Marks a recipe as failing the filter: private, with the reason codes and the
  judge's note. With `notify: true` the owner gets a `recipe_filter_failed`
  notification — once, not on every re-check of a recipe that was already failed.
  """
  def mark_failed(%Recipe{} = recipe, reasons, note, opts \\ []) do
    already_failed? = recipe.quality_status == "failed"

    updated =
      write(recipe,
        private: true,
        quality_status: "failed",
        quality_reasons: reasons,
        quality_note: note,
        quality_checked_at: now()
      )

    if opts[:notify] && not already_failed? && recipe.user_id do
      Mehungry.Notifications.emit(recipe.user_id, "recipe_filter_failed",
        subject_type: "recipe",
        subject_id: recipe.id,
        data: %{"recipe_title" => recipe.title, "reasons" => reasons}
      )
    end

    updated
  end

  @doc """
  Admin override: the recipe is accepted as it is, made public, gets a cover
  image if it has none, and is never filtered again.
  """
  def approve(recipe_id) do
    case Repo.get(Recipe, recipe_id) do
      nil ->
        {:error, :not_found}

      recipe ->
        recipe =
          write(recipe,
            private: false,
            quality_status: "approved",
            quality_reasons: [],
            quality_note: nil,
            quality_checked_at: now()
          )

        enqueue_image(recipe)
        {:ok, recipe}
    end
  end

  # `update_all`, not `Food.update_recipe/2`: the verdict fields are derived, and
  # this must not re-run the save hooks (nutrients, translations, this filter).
  defp write(%Recipe{} = recipe, set) do
    from(r in Recipe, where: r.id == ^recipe.id) |> Repo.update_all(set: set)
    Mehungry.Food.Recipes.invalidate_recipe_cache(recipe.id)
    struct(recipe, set)
  end

  defp enqueue_image(%Recipe{image_url: url, id: id}) when url in [nil, ""] do
    %{recipe_id: id} |> Mehungry.RecipeImageWorker.new() |> Oban.insert()
    :ok
  end

  defp enqueue_image(_recipe), do: :ok

  # ── judge inputs ─────────────────────────────────────────────────────────────

  @doc "What the judge sees for each recipe: title, description, servings, ingredients, steps."
  def judge_inputs(recipes) do
    Enum.map(recipes, fn r ->
      %{
        id: r.id,
        title: r.title,
        description: truncate(r.description, 300),
        servings: r.servings,
        ingredients:
          r.recipe_ingredients
          |> loaded()
          |> Enum.map(&ingredient_line/1)
          |> Enum.reject(&is_nil/1)
          |> Enum.take(25),
        steps:
          (r.steps || [])
          |> Enum.sort_by(&(&1.index || 0))
          |> Enum.map(&truncate(&1.description, 300))
          |> Enum.take(15)
      }
    end)
  end

  defp ingredient_line(%{ingredient: %{name: name}} = row) when is_binary(name) do
    unit = if match?(%{name: _}, row.measurement_unit), do: row.measurement_unit.name, else: nil

    [row.quantity && to_string(row.quantity), unit, name]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" ")
  end

  defp ingredient_line(_), do: nil

  # ── admin reads ──────────────────────────────────────────────────────────────

  @doc "Ids of recipes the sweep still has to check, oldest first."
  def pending_ids(opts \\ []) do
    query = from r in pending_query(), order_by: r.id, select: r.id
    query = if limit = opts[:limit], do: limit(query, ^limit), else: query
    Repo.all(query)
  end

  defp pending_query do
    from r in Recipe,
      where: is_nil(r.quality_checked_at),
      where: is_nil(r.quality_status) or r.quality_status != "approved",
      where: is_nil(r.source) or r.source == ""
  end

  @doc "`%{unchecked, failed}` — what the admin page shows next to its buttons."
  def counts do
    %{
      unchecked: Repo.aggregate(pending_query(), :count, :id),
      failed: Repo.aggregate(from(r in Recipe, where: r.quality_status == "failed"), :count, :id)
    }
  end

  @doc "Recipes that failed the filter, newest verdict first, with their owner."
  def list_failed(limit \\ 200) do
    from(r in Recipe,
      where: r.quality_status == "failed",
      order_by: [desc: r.quality_checked_at, desc: r.id],
      limit: ^limit,
      preload: [:user]
    )
    |> Repo.all()
  end

  # ── sweep runs ───────────────────────────────────────────────────────────────

  @doc """
  Starts a tracked "Run recipe filter" sweep over every unchecked recipe and
  enqueues its first batch. `{:ok, run}`, `{:error, :already_running}` or
  `{:error, :nothing_pending}`.
  """
  def enqueue_sweep do
    total = if running?(latest_run()), do: :running, else: length(pending_ids())

    case total do
      :running ->
        {:error, :already_running}

      0 ->
        {:error, :nothing_pending}

      total ->
        {:ok, run} =
          %RecipeQualityRun{}
          |> RecipeQualityRun.changeset(%{status: "pending", total: total, started_at: now()})
          |> Repo.insert()

        {:ok, _job} = %{"run_id" => run.id} |> RecipeQualityCheckWorker.new() |> Oban.insert()
        {:ok, broadcast(run)}
    end
  end

  @doc """
  One sweep batch: rules first (no AI call for the recipes they fail), then the
  judge for the rest. Every attempted recipe is stamped, so a run terminates.
  Existing recipes keep whatever image they have and are not sent for a new one.

  `{:ok, :done}` when nothing is pending, `{:ok, :more}` after a batch,
  `{:error, reason}` when the judge failed (the run is marked failed).
  """
  def run_batch(run_id, batch_size \\ 20) do
    mark_processing(run_id)

    case pending_ids(limit: batch_size) do
      [] ->
        mark_completed(run_id)
        {:ok, :done}

      ids ->
        gram_unit_ids = NutrientCalculation.gram_unit_ids()

        {rule_failed, rest} =
          ids
          |> load_many()
          |> Enum.map(&{&1, rule_reasons(&1, gram_unit_ids)})
          |> Enum.split_with(fn {_recipe, reasons} -> reasons != [] end)

        Enum.each(rule_failed, fn {recipe, reasons} ->
          mark_failed(recipe, reasons, nil, notify: true)
        end)

        rest = Enum.map(rest, &elem(&1, 0))

        case RecipeQualityJudge.impl().judge(judge_inputs(rest)) do
          {:ok, verdicts} ->
            ai_failed =
              Enum.count(rest, fn recipe ->
                verdict = Map.get(verdicts, recipe.id, %{real: true})
                apply_verdict(recipe, verdict, notify: true)
                verdict.real == false
              end)

            add_processed(run_id, length(ids), length(rule_failed) + ai_failed)
            {:ok, :more}

          {:error, reason} ->
            add_processed(run_id, length(rule_failed), length(rule_failed))
            mark_failed_run(run_id, reason)
            {:error, reason}
        end
    end
  end

  def latest_run do
    Repo.one(from r in RecipeQualityRun, order_by: [desc: r.id], limit: 1)
  end

  def get_run(id), do: Repo.get(RecipeQualityRun, id)

  def running?(%RecipeQualityRun{status: s}) when s in ["pending", "processing"], do: true
  def running?(_), do: false

  def mark_processing(run_id), do: update_run(run_id, %{status: "processing"})
  def mark_completed(run_id), do: update_run(run_id, %{status: "completed", completed_at: now()})

  def mark_failed_run(run_id, reason),
    do: update_run(run_id, %{status: "failed", error: inspect(reason), completed_at: now()})

  @doc "Atomically adds to `processed` / `failed_count`, then broadcasts the fresh row."
  def add_processed(run_id, processed, failed) do
    from(r in RecipeQualityRun, where: r.id == ^run_id)
    |> Repo.update_all(
      inc: [processed: processed, failed_count: failed],
      set: [updated_at: NaiveDateTime.utc_now(:second)]
    )

    case get_run(run_id) do
      nil -> nil
      run -> broadcast(run)
    end
  end

  defp update_run(run_id, attrs) do
    case get_run(run_id) do
      nil ->
        Logger.info("[RecipeQuality] update skipped — run ##{run_id} is gone")
        nil

      run ->
        run |> RecipeQualityRun.changeset(attrs) |> Repo.update!() |> broadcast()
    end
  end

  defp broadcast(run) do
    Phoenix.PubSub.broadcast(Mehungry.PubSub, @topic, {:recipe_quality_run, run})
    run
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  defp truncate(nil, _), do: nil
  defp truncate(text, max) when byte_size(text) <= max, do: text
  defp truncate(text, max), do: String.slice(text, 0, max) <> "…"
end
