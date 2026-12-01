defmodule Mehungry.AI.BotReviewVisibilityTest do
  @moduledoc """
  Bot recipes are saved public at generation, before review. Rejecting one
  must take it off the site; approving re-publishes it. Before this, a
  rejected recipe stayed browsable and in the sitemap (prod recipes 85, 118
  and 193).
  """
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.AI.Bot
  alias Mehungry.Food.Recipe

  setup do
    user = user_fixture()
    recipe = recipe_fixture(user)

    {:ok, config} =
      Bot.create_bot_config(%{
        theme: "summer",
        month: 7,
        year: 2026,
        bot_user_id: user.id,
        publish_times: %{"dinner" => %{"En" => "18:00"}}
      })

    {:ok, bot_recipe} =
      Bot.create_bot_recipe(%{
        recipe_id: recipe.id,
        bot_config_id: config.id,
        meal_type: "dinner",
        scheduled_date: ~D[2026-07-19],
        status: "pending_review"
      })

    %{recipe: recipe, bot_recipe: bot_recipe}
  end

  test "rejecting makes the recipe private; approving publishes it again",
       %{recipe: recipe, bot_recipe: bot_recipe} do
    refute Repo.get!(Recipe, recipe.id).private

    {:ok, rejected} = Bot.reject_recipe(bot_recipe)
    assert rejected.status == "rejected"
    assert Repo.get!(Recipe, recipe.id).private

    {:ok, approved} = Bot.approve_recipe(rejected)
    assert approved.status == "approved"
    refute Repo.get!(Recipe, recipe.id).private
  end
end
