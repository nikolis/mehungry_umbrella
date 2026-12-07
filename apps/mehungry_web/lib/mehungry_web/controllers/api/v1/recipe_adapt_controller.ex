defmodule MehungryWeb.Api.V1.RecipeAdaptController do
  @moduledoc """
  The macro adapter (spec §4, Adapt a recipe to macros): rescale a recipe's driver ingredients to a
  kcal-per-serving + protein/carbs/fat split target. Both actions call the
  same `Food.adapt_recipe/3` / `Food.save_adapted_copy/4` as the web panel
  (`MehungryWeb.MacroAdapterComponent`).
  """
  use MehungryWeb, :controller

  alias Mehungry.Food
  alias Mehungry.Posts
  alias MehungryWeb.Api.V1.{RecipeAdaptJSON, RecipeController, RecipeJSON}

  action_fallback MehungryWeb.Api.V1.FallbackController

  # POST /api/v1/recipes/:id/adapt — preview only, nothing is saved.
  def create(conn, %{"id" => id} = params) do
    user = conn.assigns.current_user

    with {:ok, recipe} <- fetch_viewable(id, user),
         {:ok, adaptation} <- Food.adapt_recipe(recipe, params, fixed_opts(params)) do
      json(conn, %{data: RecipeAdaptJSON.adaptation(adaptation)})
    end
  end

  # POST /api/v1/recipes/:id/adapt/save — the same body; saves a private copy
  # owned by the caller and returns it as a recipe detail plus `adaptation`.
  def save(conn, %{"id" => id} = params) do
    user = conn.assigns.current_user

    with {:ok, recipe} <- fetch_viewable(id, user),
         {:ok, copy, adaptation} <-
           Food.save_adapted_copy(recipe, params, user.id, fixed_opts(params)) do
      copy = Food.get_recipe!(copy.id)

      conn
      |> put_status(:created)
      |> json(
        copy
        |> RecipeJSON.detail(
          Posts.get_recipe_engagement(copy.id, user.id),
          RecipeController.viewer_ctx(user, conn, params)
        )
        |> Map.update!(:data, &Map.put(&1, :adaptation, RecipeAdaptJSON.adaptation(adaptation)))
      )
    end
  end

  # Optional `locked` (recipe-ingredient ids kept at their original amount) and
  # `quantities` (`{"<recipe_ingredient_id>": amount}` kept at that amount).
  # Validated by `MacroAdapter.parse_fixed/1` (`invalid_quantity` → 422).
  defp fixed_opts(params) do
    [locked: Map.get(params, "locked"), quantities: Map.get(params, "quantities")]
  end

  # Same visibility rule as GET /recipes/:id: a recipe you can't see is a 404.
  defp fetch_viewable(id, user) do
    case Integer.parse(to_string(id)) do
      {int, ""} ->
        case Mehungry.Repo.get(Mehungry.Food.Recipe, int) do
          nil ->
            {:error, :not_found}

          recipe ->
            if Food.can_view_recipe?(recipe, user), do: {:ok, recipe}, else: {:error, :not_found}
        end

      _ ->
        {:error, :not_found}
    end
  end
end
