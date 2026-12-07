defmodule MehungryWeb.Api.V1.RecipeAdaptTest do
  @moduledoc "The macro adapter over the mobile API (spec §4, Adapt a recipe to macros, `Food.MacroAdapter`)."
  use MehungryWeb.ConnCase

  alias Mehungry.{AccountsFixtures, FoodFixtures, Repo}
  alias Mehungry.Food.Recipe

  setup :register_and_log_in_api_user

  @target %{"kcal" => 500, "protein_pct" => 45, "carbs_pct" => 30, "fat_pct" => 25}

  setup do
    author = AccountsFixtures.user_fixture()
    {recipe, ids} = FoodFixtures.macro_recipe_fixture(author)
    %{recipe: recipe, ids: ids, author: author}
  end

  test "previews the adapted quantities without saving", %{conn: conn, recipe: recipe, ids: ids} do
    assert %{"data" => data} =
             conn |> post(~p"/api/v1/recipes/#{recipe.id}/adapt", @target) |> json_response(200)

    assert data["recipe_id"] == recipe.id
    assert data["fit"] in ["exact", "close"]
    assert data["target_macros"]["protein_g"] == 56.3
    assert %{"energy_kcal" => _, "protein_g" => _} = data["adapted"]

    chicken = Enum.find(data["ingredients"], &(&1["ingredient_id"] == ids.chicken))
    assert chicken["changed"]
    assert chicken["new_quantity"] > chicken["old_quantity"]

    refute Repo.get_by(Recipe, adapted_from_recipe_id: recipe.id)
  end

  test "saves a private copy for the caller", %{conn: conn, user: user, recipe: recipe, ids: ids} do
    assert %{"data" => data} =
             conn
             |> post(~p"/api/v1/recipes/#{recipe.id}/adapt/save", @target)
             |> json_response(201)

    copy = Repo.get!(Recipe, data["id"]) |> Repo.preload(:recipe_ingredients)
    assert copy.user_id == user.id
    assert copy.private
    assert copy.adapted_from_recipe_id == recipe.id
    assert data["adaptation"]["fit"] in ["exact", "close"]

    chicken = Enum.find(copy.recipe_ingredients, &(&1.ingredient_id == ids.chicken))
    assert chicken.quantity > 200
  end

  test "locked and quantities hold rows; save stores those amounts", %{
    conn: conn,
    recipe: recipe,
    ids: ids
  } do
    ri = fn ingredient_id ->
      Repo.get_by!(Mehungry.Food.RecipeIngredient,
        recipe_id: recipe.id,
        ingredient_id: ingredient_id
      ).id
    end

    body =
      Map.merge(@target, %{
        "locked" => [ri.(ids.oil)],
        "quantities" => %{"#{ri.(ids.chicken)}" => 250}
      })

    assert %{"data" => data} =
             conn |> post(~p"/api/v1/recipes/#{recipe.id}/adapt", body) |> json_response(200)

    row = fn id -> Enum.find(data["ingredients"], &(&1["ingredient_id"] == id)) end
    assert row.(ids.chicken)["new_quantity"] == 250.0
    assert row.(ids.chicken)["locked"]
    assert row.(ids.oil)["new_quantity"] == 20.0
    assert row.(ids.oil)["locked"]
    refute row.(ids.rice)["locked"]
    assert is_integer(row.(ids.chicken)["new_grams_per_serving"])

    assert %{"data" => saved} =
             conn |> post(~p"/api/v1/recipes/#{recipe.id}/adapt/save", body) |> json_response(201)

    copy = Repo.get!(Recipe, saved["id"]) |> Repo.preload(:recipe_ingredients)

    assert Enum.find(copy.recipe_ingredients, &(&1.ingredient_id == ids.chicken)).quantity ==
             250.0
  end

  test "a bad amount is a 422", %{conn: conn, recipe: recipe} do
    body =
      conn
      |> post(
        ~p"/api/v1/recipes/#{recipe.id}/adapt",
        Map.put(@target, "quantities", %{"1" => -3})
      )
      |> json_response(422)

    assert inspect(body) =~ "invalid_quantity"
  end

  test "an invalid target is a 422", %{conn: conn, recipe: recipe} do
    body =
      conn
      |> post(~p"/api/v1/recipes/#{recipe.id}/adapt", %{@target | "fat_pct" => 50})
      |> json_response(422)

    assert inspect(body) =~ "invalid_target"
  end

  test "someone else's private recipe is a 404", %{conn: conn, author: author} do
    {private, _ids} = FoodFixtures.macro_recipe_fixture(author, %{private: true})
    assert conn |> post(~p"/api/v1/recipes/#{private.id}/adapt", @target) |> json_response(404)
  end

  test "requires a signed-in user", %{recipe: recipe} do
    conn = build_conn() |> put_req_header("accept", "application/json")
    assert conn |> post(~p"/api/v1/recipes/#{recipe.id}/adapt", @target) |> json_response(401)
  end
end
