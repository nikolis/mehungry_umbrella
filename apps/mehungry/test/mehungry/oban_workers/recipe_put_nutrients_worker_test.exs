defmodule Mehungry.RecipePutNutrientsWorkerTest do
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.Posts
  alias Mehungry.RecipePutNutrientsWorker

  defp perform(recipe_id) do
    RecipePutNutrientsWorker.perform(%Oban.Job{args: %{"recipe_id" => recipe_id}})
  end

  defp post_count(recipe_id) do
    import Ecto.Query

    Mehungry.Repo.aggregate(
      from(p in Posts.Post, where: p.reference_id == ^recipe_id and is_nil(p.language_name)),
      :count
    )
  end

  defp post_media_url(recipe_id) do
    import Ecto.Query

    Mehungry.Repo.one(
      from(p in Posts.Post,
        where: p.reference_id == ^recipe_id and is_nil(p.language_name),
        select: p.md_media_url
      )
    )
  end

  describe "recipes that fail the recipe form's rules" do
    import Ecto.Query

    test "still recomputes, replacing stale badges" do
      recipe = recipe_fixture(user_fixture())
      stale = [%{"nutrient" => "Vitamin D", "level" => "high", "percent_nrv" => 2079}]

      # An imported recipe with no cooking time: invalid for the form, but its
      # derived nutrients must still be recomputable.
      Mehungry.Repo.update_all(from(r in Mehungry.Food.Recipe, where: r.id == ^recipe.id),
        set: [cooking_time_lower_limit: nil, badges: stale]
      )

      assert {:ok, updated} = perform(recipe.id)
      refute updated.badges == stale
    end

    test "stores the nutrient-data coverage the nutrition tags are gated on" do
      recipe = recipe_fixture(user_fixture())
      assert is_nil(Mehungry.Repo.get!(Mehungry.Food.Recipe, recipe.id).nutrient_coverage)

      assert {:ok, updated} = perform(recipe.id)
      assert is_float(updated.nutrient_coverage)
    end
  end

  describe "post backfill" do
    setup do
      %{user: user_fixture()}
    end

    test "creates a post for a recipe that has an image but no post yet", %{user: user} do
      recipe = recipe_fixture(user, image_url: "https://example.com/image.jpg")
      # recipe_fixture -> create_recipe enqueues (not runs) the worker, so no post exists yet.
      assert post_count(recipe.id) == 0

      assert {:ok, _} = perform(recipe.id)
      assert post_count(recipe.id) == 1
    end

    test "does not create a duplicate post when run again (idempotent)", %{user: user} do
      recipe = recipe_fixture(user, image_url: "https://example.com/image.jpg")

      assert {:ok, _} = perform(recipe.id)
      assert {:ok, _} = perform(recipe.id)
      assert {:ok, _} = perform(recipe.id)

      assert post_count(recipe.id) == 1
    end

    test "backfills a post once an image-less recipe gains an image on update", %{user: user} do
      recipe = recipe_fixture(user, image_url: "")

      # No image at creation -> running the worker can't create a post (a post
      # requires md_media_url, sourced from image_url).
      assert {:ok, _} = perform(recipe.id)
      assert post_count(recipe.id) == 0

      {:ok, recipe} =
        Mehungry.Food.update_recipe(recipe, %{"image_url" => "https://example.com/i.jpg"})

      # Running the worker on the now-imaged recipe backfills the post.
      assert {:ok, _} = perform(recipe.id)
      assert post_count(recipe.id) == 1
    end

    test "repoints an existing post whose media drifted from the recipe image", %{user: user} do
      recipe = recipe_fixture(user, image_url: "https://example.com/ai.jpg")

      assert {:ok, _} = perform(recipe.id)
      assert post_media_url(recipe.id) == "https://example.com/ai.jpg"

      # Simulate the stale-snapshot case directly: the recipe's image is now a
      # user upload, but the feed post still carries the old (AI) url.
      {:ok, recipe} =
        Mehungry.Food.update_recipe(recipe, %{"image_url" => "https://example.com/upload.jpg"})

      import Ecto.Query

      post =
        Mehungry.Repo.one(
          from(p in Posts.Post,
            where: p.reference_id == ^recipe.id and is_nil(p.language_name)
          )
        )

      {:ok, _} = Posts.update_post(post, %{md_media_url: "https://example.com/ai.jpg"})
      assert post_media_url(recipe.id) == "https://example.com/ai.jpg"

      # The worker reconciles the drift without creating a duplicate.
      assert {:ok, _} = perform(recipe.id)
      assert post_media_url(recipe.id) == "https://example.com/upload.jpg"
      assert post_count(recipe.id) == 1
    end
  end
end
