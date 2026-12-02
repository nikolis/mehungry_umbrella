defmodule Mehungry.Social.RecipePostsTest do
  # Flips global app config (platform switches, stats stub), so not async.
  use Mehungry.DataCase, async: false
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.Accounts
  alias Mehungry.ObanWorkers.SocialPostStatsWorker
  alias Mehungry.Social
  alias Mehungry.Social.Instagram.Token
  alias Mehungry.Social.RecipePosts

  setup do
    previous = Application.get_env(:mehungry, :social_platforms)

    on_exit(fn ->
      Application.put_env(:mehungry, :social_platforms, previous)
      Application.delete_env(:mehungry, :post_stats_stub)
    end)

    Application.put_env(:mehungry, :social_platforms, facebook: true, instagram: true)

    user = user_fixture()
    %{user: user, recipe: recipe_fixture(user)}
  end

  defp with_instagram(user) do
    token =
      %{"access_token" => "page-token", "token_type" => "bearer"}
      |> Token.build("17890")
      |> Map.merge(%{"via" => "facebook", "username" => "m3hungry"})

    {:ok, user} = Accounts.update_user_tokens(user, %{"instagram_token" => token})
    user
  end

  defp post_fixture(user, recipe, attrs \\ %{}) do
    {:ok, post} =
      RecipePosts.record(
        Map.merge(
          %{
            user_id: user.id,
            recipe_id: recipe.id,
            platform: "instagram",
            remote_id: "media-#{System.unique_integer([:positive])}"
          },
          attrs
        )
      )

    post
  end

  describe "share_recipe/4" do
    test "posts the person's own recipe and remembers where it went", %{
      user: user,
      recipe: recipe
    } do
      user = with_instagram(user)

      assert [{"Instagram", {:ok, post}}] = Social.share_recipe(user, recipe, "instagram")

      assert post.platform == "instagram"
      assert post.remote_id == "stub-media-id"
      assert post.target_id == "17890"
      assert post.target_name == "@m3hungry"
      assert post.recipe_id == recipe.id
      assert [%{id: id}] = RecipePosts.list_for_user(user.id)
      assert id == post.id

      assert_enqueued(worker: SocialPostStatsWorker, args: %{"user_id" => user.id})
    end

    test "refuses a recipe that belongs to someone else", %{recipe: recipe} do
      other = with_instagram(user_fixture())

      assert Social.share_recipe(other, recipe, "instagram") == {:error, :not_owner}
      assert RecipePosts.list_for_user(other.id) == []
    end

    test "refuses a private recipe, even the person's own", %{user: user, recipe: recipe} do
      user = with_instagram(user)

      assert Social.share_recipe(user, %{recipe | private: true}, "instagram") ==
               {:error, :private_recipe}

      assert RecipePosts.list_for_user(user.id) == []
    end

    test "refuses a network that is switched off for the person", %{user: user, recipe: recipe} do
      Application.put_env(:mehungry, :social_platforms, instagram: :owner_only)

      assert Social.share_recipe(with_instagram(user), recipe, "instagram") ==
               {:error, :platform_disabled}
    end

    test "records nothing when the network refuses the post", %{user: user, recipe: recipe} do
      assert [{"Instagram", {:error, :not_connected}}] =
               Social.share_recipe(user, recipe, "instagram")

      assert RecipePosts.list_for_user(user.id) == []
      refute_enqueued(worker: SocialPostStatsWorker)
    end
  end

  describe "record/1 and totals/1" do
    test "the same network post is recorded once", %{user: user, recipe: recipe} do
      first = post_fixture(user, recipe, %{remote_id: "m1"})
      again = post_fixture(user, recipe, %{remote_id: "m1"})

      assert first.id == again.id
      assert length(RecipePosts.list_for_user(user.id)) == 1
    end

    test "sums what the networks reported and leaves the rest unknown", %{
      user: user,
      recipe: recipe
    } do
      a = post_fixture(user, recipe)
      b = post_fixture(user, recipe, %{platform: "facebook"})
      {:ok, _} = RecipePosts.put_stats(a, %{"likes" => 4, "reach" => 100, "bogus" => 9})
      {:ok, _} = RecipePosts.put_stats(b, %{"likes" => 6})

      totals = user.id |> RecipePosts.list_for_user() |> RecipePosts.totals()

      assert %{posts: 2, recipes: 1, likes: 10, reach: 100, saves: nil} = totals
      assert totals.refreshed_at
      assert RecipePosts.by_recipe(user.id) |> Map.keys() == [recipe.id]
    end
  end

  describe "SocialPostStatsWorker" do
    test "reads the numbers, stores them and announces the change", %{user: user, recipe: recipe} do
      post = post_fixture(user, recipe)
      RecipePosts.subscribe(user.id)

      assert :ok = perform_job(SocialPostStatsWorker, %{"user_id" => user.id})

      assert [updated] = RecipePosts.list_for_user(user.id)
      assert updated.id == post.id
      assert updated.stats == %{"likes" => 3, "comments" => 1}
      assert updated.permalink == "https://example.com/p"
      assert updated.stats_fetched_at
      assert_receive {:social_posts_updated, _}

      # Fresh numbers are left alone until they age, unless forced.
      Application.put_env(:mehungry, :post_stats_stub, fn _, _ ->
        {:ok, %{stats: %{"likes" => 9}}}
      end)

      assert :ok = perform_job(SocialPostStatsWorker, %{"user_id" => user.id})
      assert [%{stats: %{"likes" => 3}}] = RecipePosts.list_for_user(user.id)

      assert :ok = perform_job(SocialPostStatsWorker, %{"user_id" => user.id, "force" => true})
      assert [%{stats: stats}] = RecipePosts.list_for_user(user.id)
      assert stats == %{"likes" => 9, "comments" => 1}
    end

    test "a failed read keeps the last numbers and notes why", %{user: user, recipe: recipe} do
      post = post_fixture(user, recipe)
      {:ok, _} = RecipePosts.put_stats(post, %{"likes" => 2})
      Application.put_env(:mehungry, :post_stats_stub, fn _, _ -> {:error, "HTTP 400: nope"} end)

      assert :ok = perform_job(SocialPostStatsWorker, %{"user_id" => user.id, "force" => true})

      assert [%{stats: %{"likes" => 2}, stats_error: "HTTP 400: nope"}] =
               RecipePosts.list_for_user(user.id)
    end
  end
end
