defmodule Mehungry.Food.DietClassifierTest do
  use Mehungry.DataCase

  alias Mehungry.Food
  alias Mehungry.Food.DietClassifier

  # classify/1 only reads `recipe_ingredients[].ingredient.category_id`, so we hand
  # it lightweight maps. The excluded-category ids come from Food.diet_category_ids/2,
  # so this test adapts to whatever animal categories exist (the seeded USDA set,
  # e.g. "Beef Products"/"Dairy and Egg Products") rather than assuming a clean DB.
  setup do
    # Guarantee the diet vocabulary exists so the test is independent of seeding.
    ensure_category("Beef")
    ensure_category("Dairy")

    # A meat category is excluded by *both* diets, so it lives in the
    # vegetarian-excluded set; Dairy is the vegan-only extra (vegan minus
    # vegetarian). Picking `animal_category_id` from the vegetarian set (rather
    # than `List.first(vegan_excluded)`, which can be Dairy) guarantees a true
    # meat category regardless of which categories happen to be seeded.
    meat_only = Food.diet_category_ids(:vegetarian)
    dairy_only = Food.diet_category_ids(:vegan) -- Food.diet_category_ids(:vegetarian)

    %{
      animal_category_id: List.first(meat_only),
      dairy_category_id: List.first(dairy_only)
    }
  end

  defp ensure_category(name) do
    Food.get_category_by_name(name) ||
      Food.create_category(%{name: name, description: "x"}) |> elem(1)
  end

  defp plant_category_id do
    {:ok, category} =
      Food.create_category(%{
        name: "Leafy Greens #{System.unique_integer([:positive])}",
        description: "x"
      })

    category.id
  end

  defp recipe_with_categories(category_ids) do
    %{
      recipe_ingredients: Enum.map(category_ids, fn cid -> %{ingredient: %{category_id: cid}} end)
    }
  end

  test "a recipe with no animal categories is vegan and vegetarian" do
    assert DietClassifier.classify(recipe_with_categories([plant_category_id()])) ==
             ["vegan", "vegetarian"]
  end

  test "a recipe containing a meat category is neither", %{animal_category_id: beef_id} do
    refute is_nil(beef_id)
    assert DietClassifier.classify(recipe_with_categories([plant_category_id(), beef_id])) == []
  end

  test "a recipe whose only animal product is dairy is vegetarian but not vegan", %{
    dairy_category_id: dairy_id
  } do
    refute is_nil(dairy_id)

    assert DietClassifier.classify(recipe_with_categories([plant_category_id(), dairy_id])) ==
             ["vegetarian"]
  end

  test "every category a diet keyword matches is excluded, not just the first" do
    # "Lamb" substring-matches several seeded meat categories; all are meat, so a
    # recipe using an ingredient from any of them must not be tagged vegan/veg.
    ensure_category("Lamb, Veal, and Game Products")
    ensure_category("Lamb, goat, game")

    for name <- ["Lamb, Veal, and Game Products", "Lamb, goat, game"] do
      cid = Food.get_category_by_name(name).id

      assert DietClassifier.classify(recipe_with_categories([plant_category_id(), cid])) == [],
             "#{name} should count as meat"
    end
  end

  test "an ingredient with no category is not classified (conservative)" do
    recipe = recipe_with_categories([plant_category_id()])

    recipe = %{
      recipe
      | recipe_ingredients: recipe.recipe_ingredients ++ [%{ingredient: %{category_id: nil}}]
    }

    assert DietClassifier.classify(recipe) == []
  end

  test "a recipe with no ingredients is not classified" do
    assert DietClassifier.classify(%{recipe_ingredients: []}) == []
  end

  test "a recipe without loaded ingredients is not classified" do
    assert DietClassifier.classify(%{}) == []
  end

  describe "category coverage (FNDDS survey categories)" do
    # The FNDDS names carry none of the SR keywords ("Beef", "Dairy"…), so they
    # used to pass as plant foods: "Pepper steak" is in "Meat mixed dishes".
    test "meat, fish, dairy and egg survey categories are excluded" do
      ids = fn names -> Enum.map(names, &ensure_category(&1).id) end

      meat = ids.(["Meat mixed dishes", "Chicken, whole pieces", "Bacon", "Burgers"])
      fish = ids.(["Seafood mixed dishes", "Finfish and Shellfish Products"])

      dairy =
        ids.([
          "Cheese",
          "Milk, whole",
          "Yogurt, Greek",
          "Cream cheese, sour cream, whipped cream"
        ])

      egg = ids.(["Eggs and omelets"])

      vegan = Food.diet_category_ids(:vegan)
      vegetarian = Food.diet_category_ids(:vegetarian)
      pescatarian = Food.diet_category_ids(:pescatarian)
      dairy_free = Food.diet_category_ids(:dairy_free)

      assert (meat ++ fish ++ dairy ++ egg) -- vegan == []
      assert (meat ++ fish) -- vegetarian == []
      assert (dairy ++ egg) -- vegetarian == dairy ++ egg
      assert meat -- pescatarian == []
      assert fish -- pescatarian == fish
      assert dairy -- dairy_free == []
      assert (meat ++ fish ++ egg) -- dairy_free == meat ++ fish ++ egg
    end

    test "plant foods named after animal ones are not excluded" do
      plant =
        Enum.map(
          [
            "Plant-based milk",
            "Plant-based yogurt",
            "Soy and meat-alternative products",
            "Peanut butter and jelly sandwiches",
            "Vegetable sandwiches/burgers"
          ],
          &ensure_category(&1).id
        )

      assert plant -- Food.diet_category_ids(:vegan) == plant
    end
  end

  describe "unearned_claims/2" do
    test "names the claimed diet tags the ingredients contradict" do
      fish_id = ensure_category("Finfish and Shellfish Products").id
      cheese_id = ensure_category("Cheese").id
      recipe = recipe_with_categories([plant_category_id(), fish_id, cheese_id])

      assert DietClassifier.unearned_claims(recipe, ~w(greek soup Vegetarian dairy-free vegan)) ==
               ~w(Vegetarian dairy-free vegan)
    end

    test "a plant-only recipe keeps every diet claim" do
      recipe = recipe_with_categories([plant_category_id()])
      assert DietClassifier.unearned_claims(recipe, ~w(vegan vegetarian dairy-free soup)) == []
    end

    test "nothing is earned when an ingredient has no category" do
      recipe = recipe_with_categories([plant_category_id(), nil])
      assert DietClassifier.unearned_claims(recipe, ~w(vegan soup)) == ["vegan"]
    end
  end
end
