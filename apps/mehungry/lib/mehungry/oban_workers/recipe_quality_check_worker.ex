defmodule Mehungry.ObanWorkers.RecipeQualityCheckWorker do
  @moduledoc """
  Runs the recipe filter (`Mehungry.Food.RecipeQuality`) in the background. Two
  modes, one worker:

    * **Single recipe** (`%{"recipe_id"}`) — the save hook: the AI judge's
      verdict on a recipe that passed the rules. Runs on `:default` (unique per
      recipe for 60 s, so a burst of edits folds into one call). If the judge
      cannot be reached on the last attempt the recipe is let through
      (`RecipeQuality.fail_open/1`) and left for the next sweep.
    * **Sweep batch** (`%{"run_id"}`) — the admin "Run recipe filter" action on
      `/professional/recipes`: checks the next 20 unchecked recipes, bumps the
      run's progress and re-enqueues itself until nothing is pending. It always
      terminates: every attempted recipe is stamped. Same self-re-enqueueing
      shape as `RecipeTimeEstimationWorker`.
  """

  use Oban.Worker, queue: :ai_agents, max_attempts: 3

  require Logger

  alias Mehungry.Food.RecipeQuality

  @batch_size 20

  @doc """
  Enqueues the judge for one recipe (deduplicated per recipe for 60 s).
  `keep_private: true` when the author asked for a private recipe.
  """
  def enqueue_recipe(recipe_id, opts \\ []) do
    %{"recipe_id" => recipe_id, "keep_private" => opts[:keep_private] == true}
    |> new(
      queue: :default,
      unique: [period: 60, keys: [:recipe_id], states: [:available, :scheduled]]
    )
    |> Oban.insert()
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"recipe_id" => recipe_id} = args} = job) do
    case RecipeQuality.judge_recipe(recipe_id, keep_private: args["keep_private"] == true) do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.warning("RecipeQualityCheckWorker: recipe #{recipe_id}: #{inspect(reason)}")
        if job.attempt >= job.max_attempts, do: RecipeQuality.fail_open(recipe_id)
        {:error, reason}
    end
  end

  def perform(%Oban.Job{args: %{"run_id" => run_id}}) do
    case RecipeQuality.run_batch(run_id, @batch_size) do
      {:ok, :done} ->
        :ok

      {:ok, :more} ->
        %{"run_id" => run_id} |> new() |> Oban.insert!()
        :ok

      {:error, reason} ->
        Logger.warning("RecipeQualityCheckWorker: batch failed: #{inspect(reason)}")
        {:error, reason}
    end
  end
end
