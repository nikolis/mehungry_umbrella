defmodule MehungryWeb.Api.V1.RecipeQualityTest do
  @moduledoc """
  The recipe filter over the mobile API (`Mehungry.Food.RecipeQuality`): a saved
  entry that is not really a recipe comes back private with the reason, and the
  author cannot publish it by sending `private: false`.
  """
  # Switches the on-save check on through app config — not async.
  use MehungryWeb.ConnCase, async: false

  alias Mehungry.FoodFixtures

  setup :register_and_log_in_api_user

  setup do
    Application.put_env(:mehungry, :recipe_quality_on_save, true)
    on_exit(fn -> Application.put_env(:mehungry, :recipe_quality_on_save, false) end)
  end

  test "a non-recipe is returned private with the filter's verdict", %{conn: conn, user: user} do
    # One ingredient at 5 g and no steps: fails every rule.
    recipe = FoodFixtures.recipe_fixture(user, %{image_url: nil})

    assert %{"data" => data} = conn |> get(~p"/api/v1/recipes/#{recipe.id}") |> json_response(200)

    assert data["private"] == true
    assert data["quality_status"] == "failed"
    assert "too_few_ingredients" in data["quality_reasons"]
    assert data["quality_message"] =~ "didn't pass our recipe check"
    assert data["quality_message"] =~ "at least two ingredients"

    assert %{"data" => updated} =
             conn
             |> put(~p"/api/v1/recipes/#{recipe.id}", %{"title" => "Renamed", "private" => false})
             |> json_response(200)

    assert updated["private"] == true
    assert updated["quality_status"] == "failed"
  end

  test "a recipe the filter is not holding has no message", %{conn: conn, user: user} do
    Application.put_env(:mehungry, :recipe_quality_on_save, false)
    recipe = FoodFixtures.recipe_fixture(user)

    assert %{"data" => data} = conn |> get(~p"/api/v1/recipes/#{recipe.id}") |> json_response(200)
    assert data["quality_status"] == nil
    assert data["quality_reasons"] == []
    assert data["quality_message"] == nil
  end
end
