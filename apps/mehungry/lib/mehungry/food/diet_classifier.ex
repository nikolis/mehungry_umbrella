defmodule Mehungry.Food.DietClassifier do
  @moduledoc """
  Deterministic diet classification of a recipe from its ingredient
  **categories** — no AI, no per-ingredient dietary flag (none exists).

  A recipe is considered *vegan* when none of its ingredients fall into a
  vegan-excluded category (meat, fish, dairy, eggs), *vegetarian* when none fall
  into a vegetarian-excluded category (meat, fish), *pescatarian* when none fall
  into a meat category, and *dairy-free* when none fall into a dairy category.
  The excluded-category vocabulary is the very same one the profile diet presets
  write via `Mehungry.Food.Categories.diet_category_ids/2`, so the tags a recipe
  earns stay in sync with what a diet-restricted user filters on.

  Because the vegan-excluded set is a superset of the vegetarian-excluded set, a
  recipe with no vegan-excluded ingredients is also vegetarian, so `classify/1`
  returns `["vegan", "vegetarian"]` in that case.

  Conservative on unknowns: if the recipe has no ingredients, or **any**
  ingredient is missing a category, nothing is satisfied — we only assert a
  diet when we can see every ingredient's category.

  ## Diet claims are earned, never taken on trust

  A diet hashtag is a safety statement: the meal planner serves a vegetarian
  client only recipes tagged `#vegetarian`. So a diet tag written in a recipe's
  description (by an author or by the AI) counts for nothing on its own —
  `unearned_claims/2` names the claimed titles the ingredients contradict, and
  `Recipes.ensure_recipe_hashtags/1` refuses to link them, unlinks them if they
  are already linked, and removes them from the description. (This is what let
  a Fasolada listing anchovies and pepper steak stand as `#vegetarian
  #dairy-free`.) `claim/1` lists the guarded spellings.

  Expects the recipe to be preloaded with `recipe_ingredients: [ingredient: :category]`
  (only `ingredient.category_id` is read).
  """

  alias Mehungry.Food.Categories

  @diets [:vegan, :vegetarian, :pescatarian, :dairy_free]

  # Hashtag title (downcased) => the diet it claims. Every spelling here is
  # guarded; anything else (#gluten-free, #healthy) can't be checked from
  # ingredient categories and passes through untouched.
  @claims %{
    "vegan" => :vegan,
    "plant-based" => :vegan,
    "plantbased" => :vegan,
    "βίγκαν" => :vegan,
    "βιγκαν" => :vegan,
    "vegetarian" => :vegetarian,
    "veggie" => :vegetarian,
    "meatless" => :vegetarian,
    "meat-free" => :vegetarian,
    "meatfree" => :vegetarian,
    "χορτοφαγικό" => :vegetarian,
    "χορτοφαγικο" => :vegetarian,
    "χορτοφαγική" => :vegetarian,
    "χορτοφαγικη" => :vegetarian,
    "pescatarian" => :pescatarian,
    "pescetarian" => :pescatarian,
    "dairy-free" => :dairy_free,
    "dairyfree" => :dairy_free,
    "dairy_free" => :dairy_free,
    "lactose-free" => :dairy_free,
    "lactosefree" => :dairy_free
  }

  @doc """
  Returns the list of diet hashtag titles a recipe qualifies for:
  `["vegan", "vegetarian"]`, `["vegetarian"]`, or `[]`.
  """
  def classify(recipe) do
    satisfied = satisfied_diets(recipe)

    cond do
      MapSet.member?(satisfied, :vegan) -> ["vegan", "vegetarian"]
      MapSet.member?(satisfied, :vegetarian) -> ["vegetarian"]
      true -> []
    end
  end

  @doc """
  The diets (`:vegan | :vegetarian | :pescatarian | :dairy_free`) the recipe's
  ingredients satisfy, as a `MapSet`. Empty when the recipe has no ingredients or
  any ingredient has no category.
  """
  def satisfied_diets(%{recipe_ingredients: recipe_ingredients})
      when is_list(recipe_ingredients) do
    ingredients = Enum.map(recipe_ingredients, & &1.ingredient)

    if ingredients == [] or Enum.any?(ingredients, &missing_category?/1) do
      MapSet.new()
    else
      category_ids = ingredients |> Enum.map(& &1.category_id) |> MapSet.new()

      @diets
      |> Enum.filter(fn diet ->
        MapSet.disjoint?(category_ids, MapSet.new(Categories.diet_category_ids(diet)))
      end)
      |> MapSet.new()
    end
  end

  def satisfied_diets(_), do: MapSet.new()

  @doc """
  The diet a hashtag title claims (`"Vegetarian"` => `:vegetarian`,
  `"dairy-free"` => `:dairy_free`), or `nil` for a title that makes no checkable
  diet claim. Case-insensitive.
  """
  def claim(title) when is_binary(title), do: Map.get(@claims, String.downcase(title))
  def claim(_), do: nil

  @doc """
  The subset of `titles` that claim a diet the recipe's ingredients do not
  satisfy — e.g. `["vegetarian", "dairy-free"]` for a recipe with anchovies and
  cream cheese. Titles that make no diet claim are never returned.
  """
  def unearned_claims(recipe, titles) do
    satisfied = satisfied_diets(recipe)

    Enum.filter(titles, fn title ->
      case claim(title) do
        nil -> false
        diet -> not MapSet.member?(satisfied, diet)
      end
    end)
  end

  defp missing_category?(nil), do: true
  defp missing_category?(%{category_id: nil}), do: true
  defp missing_category?(_), do: false
end
