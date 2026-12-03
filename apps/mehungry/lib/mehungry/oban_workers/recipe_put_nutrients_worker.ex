defmodule Mehungry.RecipePutNutrientsWorker do
  use Oban.Worker,
    max_attempts: 3

  alias Mehungry.Repo
  alias Mehungry.Food
  alias Mehungry.Food.Recipe
  alias Mehungry.Food.NutrientRecalculationRuns

  @impl Oban.Worker
  def perform(%Oban.Job{args: args} = job) do
    recipe_id = args["recipe_id"]
    # Present only for the tracked "recompute all" batch; nil for single-recipe
    # enqueues, in which case the NutrientRecalculationRuns.record_* calls no-op.
    run_id = args["run_id"]

    try do
      case recompute(recipe_id) do
        {:ok, recipe} ->
          NutrientRecalculationRuns.record_success(run_id)
          {:ok, recipe}

        {:error, reason} ->
          # Non-raising failure (missing recipe / invalid changeset). Count it
          # against the run and stop — retrying won't fix a deleted recipe.
          NutrientRecalculationRuns.record_failure(run_id, reason)
          :ok
      end
    rescue
      e ->
        cond do
          # Preserve the original single-recipe behaviour: let Oban retry/discard.
          is_nil(run_id) ->
            reraise e, __STACKTRACE__

          # Last attempt of a tracked job: count it so the run can complete,
          # rather than leaving the progress bar stuck below 100%.
          job.attempt >= job.max_attempts ->
            NutrientRecalculationRuns.record_failure(run_id, e)
            :ok

          true ->
            reraise e, __STACKTRACE__
        end
    end
  end

  defp recompute(recipe_id) do
    case Repo.get(Recipe, recipe_id) do
      nil ->
        {:error, :recipe_not_found}

      recipe ->
        recipe =
          Repo.preload(recipe, [
            [recipe_ingredients: [:measurement_unit, :ingredient, :ingredient_portion]],
            :user,
            :recipe_hashtags,
            comments: [:user, votes: [:user], comment_answers: [:user, votes: [:user]]]
          ])

        # A bare changeset, not `Food.change_recipe/1`: only derived columns
        # (nutrients, badges) are written here, so the recipe form's rules must
        # not apply. A stored recipe that fails them — an import with no cooking
        # time, a recipe with no ingredients — made the form changeset invalid,
        # and `put_nutrient_info/2` (valid changesets only) raised, leaving that
        # recipe's nutrients and badges stale forever.
        changeset = Ecto.Changeset.change(recipe)

        # Keep the recipe's feed post(s) in sync with its image. This worker runs
        # on every create *and* update, so a recipe created without an image
        # (whose post couldn't be made then — a post requires md_media_url from
        # image_url) gets its post the first time an image is present, and an
        # existing post whose md_media_url has drifted from the current image
        # (e.g. an AI cover later replaced by a user upload) is repointed. Both
        # steps are idempotent — see Posts.sync_recipe_post_media/1.
        Mehungry.Posts.sync_recipe_post_media(recipe)

        result =
          changeset
          |> Food.put_nutrient_info(Map.from_struct(recipe))
          |> Repo.update()

        # Invalidate AFTER the write commits, not before. If we del first, a read
        # landing in the gap between the del and the commit would re-cache the
        # still-empty struct, leaving `nutrients` stale until the next update or
        # eviction. Deleting post-commit guarantees the next read reloads the
        # freshly-computed nutrients.
        case result do
          {:ok, _recipe} ->
            # The nutrition hashtags (#high-protein, #low-carb, …) are earned from
            # the numbers just written, so reconcile again now: the reconcile in
            # create/update ran before they existed.
            Food.ensure_recipe_hashtags(recipe_id)
            Cachex.del(:recipes_cache, {Mehungry.Food, recipe_id})

          _ ->
            :ok
        end

        result
    end
  end
end
