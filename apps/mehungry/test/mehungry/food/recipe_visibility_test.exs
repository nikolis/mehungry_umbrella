defmodule Mehungry.Food.RecipeVisibilityTest do
  # Sets the admin email in app config, so not async.
  use Mehungry.DataCase, async: false

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.{Food, Posts, Repo, Search, Users}
  alias Mehungry.History.{RecipeUserMeal, UserMeal}
  alias Mehungry.Posts.Post

  setup do
    owner = user_fixture()

    %{
      owner: owner,
      public: recipe_fixture(owner),
      private: recipe_fixture(owner, %{private: true})
    }
  end

  defp put_on_calendar(user, recipe) do
    now = NaiveDateTime.truncate(NaiveDateTime.utc_now(), :second)

    meal =
      Repo.insert!(%UserMeal{
        user_id: user.id,
        title: "Lunch",
        meal_type: "Lunch",
        start_dt: now,
        end_dt: now
      })

    Repo.insert!(%RecipeUserMeal{user_meal_id: meal.id, recipe_id: recipe.id})
  end

  defp post_about(recipe) do
    Repo.insert!(%Post{
      user_id: recipe.user_id,
      reference_id: recipe.id,
      title: recipe.title,
      type_: "RECIPE"
    })
  end

  describe "can_view_recipe?/2" do
    test "a public recipe is visible to everyone", %{public: recipe} do
      assert Food.can_view_recipe?(recipe, nil)
      assert Food.can_view_recipe?(recipe, user_fixture())
    end

    test "a private recipe is visible to its owner only", %{owner: owner, private: recipe} do
      assert Food.can_view_recipe?(recipe, owner)
      refute Food.can_view_recipe?(recipe, user_fixture())
      refute Food.can_view_recipe?(recipe, nil)
    end

    test "the admin sees every private recipe", %{private: recipe} do
      admin = user_fixture()
      previous = Application.get_env(:mehungry, :admin_email)
      Application.put_env(:mehungry, :admin_email, admin.email)
      on_exit(fn -> Application.put_env(:mehungry, :admin_email, previous) end)

      assert Food.can_view_recipe?(recipe, admin)
    end

    test "a person sees a private recipe that is on their calendar", %{private: recipe} do
      client = user_fixture()
      refute Food.can_view_recipe?(recipe, client)

      put_on_calendar(client, recipe)

      assert Food.can_view_recipe?(recipe, client)
    end

    test "a missing recipe is not visible" do
      refute Food.can_view_recipe?(nil, user_fixture())
    end
  end

  describe "public listings" do
    test "browse and search leave private recipes out", %{public: public, private: private} do
      {recipes, _cursor} = Food.list_recipes(nil, nil, nil)
      ids = Enum.map(recipes, & &1.id)

      assert public.id in ids
      refute private.id in ids

      found = private.title |> Search.search_recipe() |> Enum.map(& &1.id)
      refute private.id in found
    end

    test "the feed leaves posts about private recipes out", %{public: public, private: private} do
      shown = post_about(public)
      hidden = post_about(private)

      for viewer <- [nil, user_fixture()] do
        ids = viewer |> Posts.list_posts() |> Enum.map(& &1.id)

        assert shown.id in ids
        refute hidden.id in ids
      end
    end

    test "a person's created recipes are filtered for other viewers", %{
      owner: owner,
      public: public,
      private: private
    } do
      ids = fn viewer ->
        owner |> Users.list_user_created_recipes(viewer) |> Enum.map(& &1.id) |> Enum.sort()
      end

      assert ids.(owner) == Enum.sort([public.id, private.id])
      assert ids.(user_fixture()) == [public.id]
      assert ids.(nil) == [public.id]
    end
  end
end
