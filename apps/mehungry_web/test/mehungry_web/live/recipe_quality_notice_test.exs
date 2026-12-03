defmodule MehungryWeb.RecipeQualityNoticeTest do
  @moduledoc """
  A recipe that failed the recipe filter (`Mehungry.Food.RecipeQuality`) is
  private, and its page tells the author why.
  """
  use MehungryWeb.ConnCase

  import Mehungry.{AccountsFixtures, FoodFixtures}
  import Phoenix.LiveViewTest

  alias Mehungry.Accounts
  alias Mehungry.Food.RecipeQuality

  defp complete_onboarding(user) do
    profile = Accounts.get_user_profile_by_user_id(user.id)
    {:ok, _} = Accounts.update_user_profile(profile, %{onboarding_level: 1})
    user
  end

  setup do
    owner = complete_onboarding(user_fixture())
    recipe = recipe_fixture(owner)
    RecipeQuality.mark_failed(recipe, ["too_few_ingredients", "no_real_steps"], nil)
    %{owner: owner, recipe: recipe}
  end

  test "the author sees why the recipe is private", %{conn: conn, owner: owner, recipe: recipe} do
    {:ok, view, _html} = conn |> log_in_user(owner) |> live("/browse/#{recipe.id}")

    assert has_element?(view, "#recipe-quality-notice", "didn't pass our recipe check")
    assert has_element?(view, "#recipe-quality-notice", "at least two ingredients")
    assert has_element?(view, "#recipe-quality-notice", "steps don't explain")
  end

  test "nobody else can open it", %{conn: conn, recipe: recipe} do
    assert_raise Ecto.NoResultsError, fn -> get(conn, "/browse/#{recipe.id}") end
  end

  test "a recipe that passed shows no notice", %{conn: conn, owner: owner} do
    recipe = recipe_fixture(owner)
    {:ok, view, _html} = conn |> log_in_user(owner) |> live("/browse/#{recipe.id}")

    refute has_element?(view, "#recipe-quality-notice")
  end
end
