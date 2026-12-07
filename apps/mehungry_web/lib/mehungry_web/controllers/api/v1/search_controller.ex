defmodule MehungryWeb.Api.V1.SearchController do
  @moduledoc """
  Recipe full-text search (spec §8) and USDA-backed ingredient search for adding
  basket items / recipe ingredients (spec §10).
  """
  use MehungryWeb, :controller

  import MehungryWeb.Api.V1.JSON.Helpers

  alias Mehungry.Accounts
  alias Mehungry.Food
  alias Mehungry.FoodData.Usda.SearchClient
  alias MehungryWeb.Api.V1.BlueprintMatch
  alias MehungryWeb.Api.V1.Locale
  alias MehungryWeb.Api.V1.RecipeJSON

  action_fallback MehungryWeb.Api.V1.FallbackController

  @doc "GET /api/v1/search?q=…  — recipe search."
  def index(conn, params) do
    query = params["q"] || ""
    lang = language(conn)
    {_q, result} = Food.search_recipe(query, lang)
    # Recipes by users the (optional) viewer blocked are left out (spec §20).
    recipes =
      result
      |> recipes_from()
      |> Mehungry.Moderation.reject_blocked(conn.assigns[:current_user], & &1.user_id)

    blueprint = BlueprintMatch.blueprint(conn, params)
    reports = BlueprintMatch.recipe_reports(blueprint, recipes)

    cards =
      Enum.map(recipes, fn recipe ->
        RecipeJSON.card(recipe, BlueprintMatch.block(blueprint, reports, recipe.id))
      end)

    json(conn, data(cards))
  end

  @doc """
  GET /api/v1/ingredients/search?q=onion — ingredient search.

  Two modes selected by `source`:

  - default (`usda`) — USDA-backed search for *creating* a new ingredient /
    basket item (`{fdc_id, description, data_type, brand}`).
  - `source=local` — the app's **existing** ingredients (mirrors the calendar
    meal form's picker, `Food.IngredientSearch.search/3`), each carrying its
    `units` list and `default_unit_selection` (`Food.unit_pickers/2`, the meal
    dialog's own picker) so the client builds an `IngredientUserMeal` the same
    way the LiveView does.
  """
  def ingredients(conn, %{"q" => q, "source" => "local"} = params)
      when is_binary(q) and q != "" do
    owner_id = conn.assigns.current_user && conn.assigns.current_user.id
    # Exactly like the LiveView ingredient pickers (`IngredientSearchFns`): the
    # term is matched in whichever language it is typed in (Greek letters →
    # Greek translations, otherwise English base names) and `name` comes back in
    # the request locale. Same core function, so results never drift. Items
    # have `.id`/`.name`, so unit lookup + serialization below are unchanged.
    locale = Locale.resolve(conn, params)

    ingredients = Food.IngredientSearch.search_any_language(q, locale, owner_id)

    units_by_id = unit_options_by_id(ingredients, locale)
    icons_by_id = Food.ingredient_icons(Enum.map(ingredients, & &1.id))

    blueprint = BlueprintMatch.blueprint(conn, params)
    reports = BlueprintMatch.ingredient_reports(blueprint, ingredients)

    json(
      conn,
      data(
        Enum.map(ingredients, fn ing ->
          local_ingredient(
            ing,
            units_by_id,
            icons_by_id,
            BlueprintMatch.block(blueprint, reports, ing.id)
          )
        end)
      )
    )
  end

  def ingredients(conn, %{"q" => q}) when is_binary(q) and q != "" do
    case SearchClient.search_foods(q) do
      {:ok, foods} ->
        json(conn, data(Enum.map(foods, &usda_food/1)))

      {:error, {:rate_limited, _}} ->
        {:error, :rate_limited}

      {:error, _} ->
        {:error, :bad_request}
    end
  end

  def ingredients(conn, _params), do: json(conn, data([]))

  # The meal dialog's own unit picker, batched (`Food.unit_pickers/2`): the same
  # options (USDA's meaningless "Quantity not specified" hidden) and the same
  # starting unit, so an ingredient logs the same on web and mobile.
  defp unit_options_by_id(ingredients, locale) do
    ingredients |> Enum.map(& &1.id) |> Food.unit_pickers(locale)
  end

  defp local_ingredient(ingredient, unit_options_by_id, icons_by_id, blueprint_match) do
    %{
      id: ingredient.id,
      name: ingredient.name,
      icon: Map.get(icons_by_id, ingredient.id),
      units:
        Enum.map(
          (Map.get(unit_options_by_id, ingredient.id) || %{options: []}).options,
          &unit_option/1
        ),
      default_unit_selection: (Map.get(unit_options_by_id, ingredient.id) || %{})[:default]
    }
    |> maybe_blueprint_match(blueprint_match)
  end

  defp maybe_blueprint_match(map, nil), do: map
  defp maybe_blueprint_match(map, block), do: Map.put(map, :blueprint_match, block)

  defp unit_option(%{} = o) do
    %{
      unit_selection: o.unit_selection,
      measurement_unit_id: o.measurement_unit_id,
      ingredient_portion_id: o.ingredient_portion_id,
      label: o.label
    }
  end

  defp recipes_from({recipes, _cursor}), do: recipes
  defp recipes_from(recipes) when is_list(recipes), do: recipes
  defp recipes_from(_), do: []

  defp usda_food(food) do
    description = Map.get(food, :description) || food["description"]

    %{
      fdc_id: Map.get(food, :fdc_id) || food["fdc_id"],
      description: description,
      # Not yet a DB ingredient (no species link), so the emoji is derived purely
      # from the USDA description name — see `Mehungry.Food.SpeciesIcons`.
      icon: Mehungry.Food.SpeciesIcons.default_icon(%{name: description}),
      data_type: Map.get(food, :data_type) || food["data_type"],
      brand: Map.get(food, :brand) || food["brand"]
    }
  end

  defp language(conn) do
    case conn.assigns[:current_user] do
      nil -> nil
      user -> Accounts.get_user_language(user.id)
    end
  end
end
