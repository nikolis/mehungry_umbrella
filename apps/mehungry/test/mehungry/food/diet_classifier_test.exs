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

    # A meat category is excluded by every diet, so it lives in the
    # pescatarian-excluded set (the vegetarian set also holds fish); dairy/egg is
    # the vegan-only extra (vegan minus vegetarian). Picking `animal_category_id`
    # from the pescatarian set guarantees a true meat category regardless of
    # which categories happen to be seeded.
    meat_only = Food.diet_category_ids(:pescatarian)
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

  test "a recipe with no animal categories is vegan, vegetarian and dairy-free" do
    assert DietClassifier.classify(recipe_with_categories([plant_category_id()])) ==
             ["vegan", "vegetarian", "dairy-free"]
  end

  test "a recipe containing a meat category is neither", %{animal_category_id: beef_id} do
    refute is_nil(beef_id)
    # Meat rules out every meat-free diet; it is still dairy-free.
    assert DietClassifier.classify(recipe_with_categories([plant_category_id(), beef_id])) ==
             ["dairy-free"]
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

      # Meat earns no meat-free diet tag (it is still dairy-free).
      assert DietClassifier.classify(recipe_with_categories([plant_category_id(), cid])) ==
               ["dairy-free"],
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

  # ── strict mode: opaque categories, ingredient names, pescatarian ────────────

  defp recipe_with(ingredients) do
    %{
      recipe_ingredients:
        Enum.map(ingredients, fn {name, category} ->
          %{ingredient: %{name: name, category_id: ensure_category(category).id}}
        end)
    }
  end

  describe "classify/1 — what each recipe earns" do
    test "plain plant foods: vegan, vegetarian, dairy-free" do
      recipe =
        recipe_with([
          {"Beans, white, mature seeds, raw", "Legumes and Legume Products"},
          {"Carrots, raw", "Vegetables and Vegetable Products"},
          {"Oil, olive, salad or cooking", "Fats and Oils"}
        ])

      assert DietClassifier.classify(recipe) == ["vegan", "vegetarian", "dairy-free"]
    end

    test "cheese: vegetarian only" do
      recipe =
        recipe_with([
          {"Carrots, raw", "Vegetables and Vegetable Products"},
          {"Cheese, feta", "Cheese"}
        ])

      assert DietClassifier.classify(recipe) == ["vegetarian"]
    end

    test "an egg filed under 'Dairy and Egg Products' is vegetarian and dairy-free, not vegan" do
      recipe =
        recipe_with([
          {"Egg, whole, raw, fresh", "Dairy and Egg Products"},
          {"Spinach, raw", "Vegetables and Vegetable Products"}
        ])

      assert DietClassifier.classify(recipe) == ["vegetarian", "dairy-free"]

      butter = recipe_with([{"Butter, salted", "Dairy and Egg Products"}])
      assert DietClassifier.classify(butter) == ["vegetarian"]
    end

    test "fish and no meat: pescatarian (and dairy-free)" do
      recipe =
        recipe_with([
          {"Fish, salmon, Atlantic, wild, raw", "Finfish and Shellfish Products"},
          {"Lemons, raw, without peel", "Fruits and Fruit Juices"}
        ])

      assert DietClassifier.classify(recipe) == ["pescatarian", "dairy-free"]
    end

    test "a plant recipe is not tagged pescatarian, though it may claim it" do
      recipe = recipe_with([{"Carrots, raw", "Vegetables and Vegetable Products"}])

      refute "pescatarian" in DietClassifier.classify(recipe)
      assert DietClassifier.unearned_claims(recipe, ["pescatarian"]) == []
    end

    test "meat: nothing but dairy-free" do
      recipe =
        recipe_with([
          {"Chicken, broilers or fryers, breast, raw", "Poultry Products"},
          {"Fish, salmon, Atlantic, wild, raw", "Finfish and Shellfish Products"}
        ])

      assert DietClassifier.classify(recipe) == ["dairy-free"]
    end

    test "honey keeps a recipe vegetarian but not vegan" do
      recipe = recipe_with([{"Honey", "Sweets"}, {"Oats", "Breakfast Cereals"}])
      assert DietClassifier.classify(recipe) == ["vegetarian", "dairy-free"]
    end
  end

  describe "classify/1 — opaque (ready-made / mixed) categories" do
    test "a soup or sauce base blocks every diet tag" do
      for category <- ["Soups, Sauces, and Gravies", "Rice mixed dishes", "Pizza", "Fast Foods"] do
        recipe =
          recipe_with([
            {"Something ready-made", category},
            {"Carrots, raw", "Vegetables and Vegetable Products"}
          ])

        assert DietClassifier.classify(recipe) == [], "#{category} should block all diet tags"
      end
    end

    test "baked goods block vegan and dairy-free, not vegetarian" do
      recipe =
        recipe_with([
          {"Bread, white, commercially prepared", "Baked Products"},
          {"Tomatoes, red, ripe, raw", "Vegetables and Vegetable Products"}
        ])

      assert DietClassifier.classify(recipe) == ["vegetarian"]
    end
  end

  describe "classify/1 — ingredient names" do
    test "an animal word in the name blocks the tag even in a plain category" do
      plain = "Vegetables and Vegetable Products"

      assert DietClassifier.classify(recipe_with([{"Beans, baked, with pork", plain}])) ==
               ["dairy-free"]

      assert DietClassifier.classify(recipe_with([{"Anchovies, canned in oil", plain}])) ==
               ["pescatarian", "dairy-free"]

      assert DietClassifier.classify(recipe_with([{"Potatoes, with cheeses", plain}])) ==
               ["vegetarian"]

      assert DietClassifier.classify(recipe_with([{"Noodles, egg, dry", plain}])) ==
               ["vegetarian", "dairy-free"]
    end

    test "plant foods named after animal ones do not block" do
      recipe =
        recipe_with([
          {"Peanut butter, smooth style", "Legumes and Legume Products"},
          {"Nuts, coconut milk, raw (liquid expressed from grated meat and water)",
           "Nut and Seed Products"},
          {"Eggplant, raw", "Vegetables and Vegetable Products"},
          {"Squash, winter, butternut, raw", "Vegetables and Vegetable Products"},
          {"Melons, honeydew, raw", "Fruits and Fruit Juices"},
          {"Beans, butter beans, canned", "Legumes and Legume Products"}
        ])

      assert DietClassifier.classify(recipe) == ["vegan", "vegetarian", "dairy-free"]
    end
  end

  describe "classify/1 — the recipe's own words" do
    # An import whose "egg whites" line matched no ingredient leaves a cake that
    # looks vegan from its ingredient list alone.
    test "an animal word in the title or a method step blocks the tag" do
      plants =
        recipe_with([{"Sugars, granulated", "Sweets"}, {"Salt, table", "Spices and Herbs"}])

      assert DietClassifier.classify(plants) == ["vegan", "vegetarian", "dairy-free"]

      cake =
        Map.merge(plants, %{
          title: "Angel Food Cake",
          steps: [%{title: "Whip", description: "Beat the egg whites until stiff peaks form."}]
        })

      assert DietClassifier.classify(cake) == ["vegetarian", "dairy-free"]

      assert DietClassifier.classify(Map.put(plants, :title, "Chicken Salad")) == ["dairy-free"]

      garnish =
        Map.put(plants, :steps, [%{title: nil, description: "Serve with feta and anchovies."}])

      # Fish and cheese, no meat: pescatarian, and neither vegetarian nor dairy-free.
      assert DietClassifier.classify(garnish) == ["pescatarian"]
    end

    test "plant phrases in the method do not block" do
      recipe =
        Map.merge(recipe_with([{"Carrots, raw", "Vegetables and Vegetable Products"}]), %{
          title: "Coconut milk carrot curry",
          steps: [%{title: nil, description: "Add the vegetable stock and peanut butter."}]
        })

      assert DietClassifier.classify(recipe) == ["vegan", "vegetarian", "dairy-free"]
    end

    test "baking powder and yeast do not count as a baked product" do
      recipe =
        recipe_with([
          {"Leavening agents, baking powder, low-sodium", "Baked Products"},
          {"Wheat flour, white, all-purpose", "Cereal Grains and Pasta"}
        ])

      assert DietClassifier.classify(recipe) == ["vegan", "vegetarian", "dairy-free"]
    end
  end
end
