defmodule Mehungry.FoodTest do
  use Mehungry.DataCase
  use Oban.Testing, repo: Mehungry.Repo

  alias Mehungry.History.{UserMeal}
  alias Mehungry.History
  alias Mehungry.Food
  import Mehungry.{FoodFixtures, AccountsFixtures}

  @invalid_params_recipe %{
    servings: nil,
    title: nil,
    recipe_ingredients: [],
    difficulty: 1,
    cooking_time_lower_limit: 5,
    preperation_time_lower_limit: 5
  }
  @create_params_recipe %{servings: 3, title: "Title Recipe", language_name: "En"}

  defp create_user(_) do
    user = user_fixture()
    %{user: user}
  end

  defp create_ingredient(_) do
    ingredient = ingredient_fixture()
    %{ingredient: ingredient}
  end

  defp create_measurement_unit(_) do
    measurement_unit = measurement_unit_fixture()
    %{measurement_unit: measurement_unit}
  end

  describe "Recipe Tests" do
    setup [:create_user, :create_ingredient, :create_measurement_unit]

    test "Test Create Recipe Valid arguments", %{
      ingredient: ingredient,
      measurement_unit: measurement_unit,
      user: user
    } do
      ingredients = [
        %{ingredient_id: ingredient.id, measurement_unit_id: measurement_unit.id, quantity: 33}
      ]

      recipe_params =
        @create_params_recipe
        |> Enum.into(%{
          recipe_ingredients: ingredients,
          user_id: user.id,
          cooking_time_lower_limit: 15,
          preperation_time_lower_limit: 15,
          difficulty: 1,
          description: "#greek_cusine"
          # recipe_hashtags: [%{hashtag: %{title: "greek_cusine"}}]
        })

      result = Food.create_recipe(recipe_params)
      {:ok, recipe} = result
      _recipe = Food.get_recipe_no_caching!(recipe.id)
      # assert _recipe = Food.create_recipe(recipe_params)
    end

    test "Creating a recipe auto-enqueues translation into the other locale", %{
      ingredient: ingredient,
      measurement_unit: measurement_unit,
      user: user
    } do
      ingredients = [
        %{ingredient_id: ingredient.id, measurement_unit_id: measurement_unit.id, quantity: 33}
      ]

      base_params =
        %{
          recipe_ingredients: ingredients,
          user_id: user.id,
          cooking_time_lower_limit: 15,
          preperation_time_lower_limit: 15,
          difficulty: 1,
          servings: 3
        }

      # English recipe → queues a Greek ("el") translation.
      {:ok, en_recipe} =
        base_params
        |> Map.merge(%{title: "English recipe", language_name: "En"})
        |> Food.create_recipe()

      assert_enqueued(
        worker: Mehungry.ObanWorkers.RecipeTranslationWorker,
        args: %{recipe_id: en_recipe.id, language_name: "el"}
      )

      # Greek recipe → queues an English ("en") translation, never Greek-into-Greek.
      {:ok, el_recipe} =
        base_params
        |> Map.merge(%{title: "Ελληνική συνταγή", language_name: "Gr"})
        |> Food.create_recipe()

      assert_enqueued(
        worker: Mehungry.ObanWorkers.RecipeTranslationWorker,
        args: %{recipe_id: el_recipe.id, language_name: "en"}
      )

      refute_enqueued(
        worker: Mehungry.ObanWorkers.RecipeTranslationWorker,
        args: %{recipe_id: el_recipe.id, language_name: "el"}
      )
    end

    test "Create Recipe with invalid arguments should provide feedback", %{
      ingredient: ingredient,
      measurement_unit: measurement_unit
    } do
      ingredients = [
        %{ingredient_id: ingredient.id, measurement_unit_id: measurement_unit.id, quantity: 33}
      ]

      recipe_params =
        @invalid_params_recipe
        |> Enum.into(%{recipe_ingredients: ingredients})

      assert {:error, changeset} = Food.create_recipe(recipe_params)

      assert changeset.errors == [
               {:recipe_ingredients, {"can't be blank", [validation: :required]}},
               {:title, {"can't be blank", [validation: :required]}},
               {:language_name, {"can't be blank", [validation: :required]}},
               {:user_id, {"can't be blank", [validation: :required]}}
             ]
    end

    test "list_sample_recipes_for_ingredients aggregates recipes across ingredient ids", %{
      ingredient: ingredient,
      measurement_unit: measurement_unit,
      user: user
    } do
      {:ok, recipe} =
        @create_params_recipe
        |> Enum.into(%{
          recipe_ingredients: [
            %{
              ingredient_id: ingredient.id,
              measurement_unit_id: measurement_unit.id,
              quantity: 33
            }
          ],
          user_id: user.id,
          cooking_time_lower_limit: 15,
          preperation_time_lower_limit: 15,
          difficulty: 1,
          description: "uses the food"
        })
        |> Food.create_recipe()

      other_ingredient = ingredient_fixture()

      result = Food.list_sample_recipes_for_ingredients([ingredient.id])
      assert Enum.map(result, & &1.id) == [recipe.id]

      # An unrelated ingredient surfaces nothing; the empty set short-circuits.
      assert Food.list_sample_recipes_for_ingredients([other_ingredient.id]) == []
      assert Food.list_sample_recipes_for_ingredients([]) == []
    end

    test "count_recipes_for_ingredients returns the true distinct recipe count", %{
      ingredient: ingredient,
      measurement_unit: measurement_unit,
      user: user
    } do
      {:ok, _recipe} =
        @create_params_recipe
        |> Enum.into(%{
          recipe_ingredients: [
            %{
              ingredient_id: ingredient.id,
              measurement_unit_id: measurement_unit.id,
              quantity: 33
            }
          ],
          user_id: user.id,
          cooking_time_lower_limit: 15,
          preperation_time_lower_limit: 15,
          difficulty: 1,
          description: "uses the food"
        })
        |> Food.create_recipe()

      other_ingredient = ingredient_fixture()

      assert Food.count_recipes_for_ingredients([ingredient.id]) == 1
      assert Food.count_recipes_for_ingredients([other_ingredient.id]) == 0
      assert Food.count_recipes_for_ingredients([]) == 0
    end

    test "Test Update Recipe Valid arguments", %{user: user} do
      recipe = recipe_fixture(user)
      assert {:ok, new_recipe} = Food.update_recipe(recipe, %{title: "New recipe title"})
      recipe_test = Food.get_recipe!(recipe.id)

      assert recipe_test.title == new_recipe.title
    end

    test "Test Update Recipe Invalid arguments", %{user: user} do
      recipe = recipe_fixture(user)
      assert {:error, changeset} = Food.update_recipe(recipe, %{recipe_ingredients: []})

      assert changeset.errors == [
               {:recipe_ingredients, {"can't be blank", [validation: :required]}}
             ]
    end

    test "non-gram recipe ingredient resolves ingredient_portion_id from its unit", %{
      ingredient: ingredient,
      user: user
    } do
      cup = measurement_unit_fixture(%{name: "cup"})

      {:ok, portion} =
        Food.create_ingredient_portion(%{
          ingredient_id: ingredient.id,
          measurement_unit_id: cup.id,
          gram_weight: 240.0,
          amount: 1.0
        })

      ingredients = [%{ingredient_id: ingredient.id, measurement_unit_id: cup.id, quantity: 2}]

      recipe_params =
        @create_params_recipe
        |> Enum.into(%{
          recipe_ingredients: ingredients,
          user_id: user.id,
          cooking_time_lower_limit: 15,
          preperation_time_lower_limit: 15,
          difficulty: 1,
          description: "portion linkage"
        })

      assert {:ok, recipe} = Food.create_recipe(recipe_params)
      recipe = Food.get_recipe_no_caching!(recipe.id)
      assert [ri] = recipe.recipe_ingredients
      assert ri.ingredient_portion_id == portion.id
    end

    test "gram-family recipe ingredient leaves ingredient_portion_id nil", %{
      ingredient: ingredient,
      measurement_unit: gram_unit,
      user: user
    } do
      ingredients = [
        %{ingredient_id: ingredient.id, measurement_unit_id: gram_unit.id, quantity: 100}
      ]

      recipe_params =
        @create_params_recipe
        |> Enum.into(%{
          recipe_ingredients: ingredients,
          user_id: user.id,
          cooking_time_lower_limit: 15,
          preperation_time_lower_limit: 15,
          difficulty: 1,
          description: "gram linkage"
        })

      assert {:ok, recipe} = Food.create_recipe(recipe_params)
      recipe = Food.get_recipe_no_caching!(recipe.id)
      assert [ri] = recipe.recipe_ingredients
      assert is_nil(ri.ingredient_portion_id)
    end

    test "recipe parts persist via ingredient component_name + step title", %{
      ingredient: ingredient,
      measurement_unit: gram_unit,
      user: user
    } do
      ingredients = [
        %{
          ingredient_id: ingredient.id,
          measurement_unit_id: gram_unit.id,
          quantity: 100,
          component_name: "Dressing"
        }
      ]

      recipe_params =
        @create_params_recipe
        |> Enum.into(%{
          recipe_ingredients: ingredients,
          steps: [%{index: 1, title: "Dressing", description: "Whisk it all together"}],
          user_id: user.id,
          cooking_time_lower_limit: 15,
          preperation_time_lower_limit: 15,
          difficulty: 1,
          description: "parts linkage"
        })

      assert {:ok, recipe} = Food.create_recipe(recipe_params)
      recipe = Food.get_recipe_no_caching!(recipe.id)

      assert [ri] = recipe.recipe_ingredients
      assert ri.component_name == "Dressing"
      assert [step] = recipe.steps
      assert step.title == "Dressing"
    end

    test "updating a recipe re-resolves ingredient_portion_id", %{
      ingredient: ingredient,
      measurement_unit: gram_unit,
      user: user
    } do
      cup = measurement_unit_fixture(%{name: "cup"})

      {:ok, portion} =
        Food.create_ingredient_portion(%{
          ingredient_id: ingredient.id,
          measurement_unit_id: cup.id,
          gram_weight: 240.0,
          amount: 1.0
        })

      recipe_params =
        @create_params_recipe
        |> Enum.into(%{
          recipe_ingredients: [
            %{ingredient_id: ingredient.id, measurement_unit_id: cup.id, quantity: 2}
          ],
          user_id: user.id,
          cooking_time_lower_limit: 15,
          preperation_time_lower_limit: 15,
          difficulty: 1,
          description: "reresolve"
        })

      assert {:ok, recipe} = Food.create_recipe(recipe_params)
      recipe = Food.get_recipe_no_caching!(recipe.id)
      assert [ri] = recipe.recipe_ingredients
      assert ri.ingredient_portion_id == portion.id

      # Switch the same row to grams — the FK must clear back to nil.
      assert {:ok, _} =
               Food.update_recipe(recipe, %{
                 recipe_ingredients: [
                   %{
                     id: ri.id,
                     ingredient_id: ingredient.id,
                     measurement_unit_id: gram_unit.id,
                     quantity: 100
                   }
                 ]
               })

      updated = Food.get_recipe_no_caching!(recipe.id)
      assert [updated_ri] = updated.recipe_ingredients
      assert is_nil(updated_ri.ingredient_portion_id)
    end

    test "description-only portion selection persists via unit_selection and clears the unit", %{
      ingredient: ingredient,
      user: user
    } do
      {:ok, portion} =
        Food.create_ingredient_portion(%{
          ingredient_id: ingredient.id,
          gram_weight: 118.0,
          amount: 1.0,
          description: "1 medium"
        })

      ingredients = [
        %{ingredient_id: ingredient.id, unit_selection: -portion.id, quantity: 1}
      ]

      recipe_params =
        @create_params_recipe
        |> Enum.into(%{
          recipe_ingredients: ingredients,
          user_id: user.id,
          cooking_time_lower_limit: 15,
          preperation_time_lower_limit: 15,
          difficulty: 1,
          description: "desc-only"
        })

      assert {:ok, recipe} = Food.create_recipe(recipe_params)
      recipe = Food.get_recipe_no_caching!(recipe.id)
      assert [ri] = recipe.recipe_ingredients
      assert ri.ingredient_portion_id == portion.id
      assert is_nil(ri.measurement_unit_id)

      # unit_label falls back to the portion's free-text description with the
      # leading quantity stripped (the count lives in the sibling quantity field);
      # the dropdown re-selection value is the -portion_id encoding.
      ri = %{ri | ingredient_portion: portion}
      assert Mehungry.Food.RecipeIngredient.unit_label(ri) == "medium"
      assert Mehungry.Food.RecipeIngredient.unit_selection_value(ri) == -portion.id
    end

    test "Test recipe search_hashtag", %{user: user} do
      _recipe = recipe_fixture(user, %{description: "some description with #hashtag"})
      _recipe2 = recipe_fixture(user, %{description: "some description"})
      result = Food.search_hashtag("hashtag")
      assert length(result.recipe_hashtags) == 1
    end

    test "hashtag parsing strips surrounding punctuation", %{user: user} do
      recipe =
        recipe_fixture(user, %{description: "great #vegan, and (#dinner) too!"})
        |> Mehungry.Repo.preload(recipe_hashtags: :hashtag)

      titles = recipe.recipe_hashtags |> Enum.map(& &1.hashtag.title)
      # The description tags survive with punctuation stripped. (The recipe may
      # also earn auto-added diet tags via ensure_recipe_hashtags, so assert the
      # parsed tags are present rather than an exact set.)
      assert "vegan" in titles
      assert "dinner" in titles
      refute Enum.any?(titles, &String.contains?(&1, [",", "(", ")", "!", " "]))
    end

    test "hashtag parsing dedupes repeats and splits across newlines", %{user: user} do
      recipe =
        recipe_fixture(user, %{description: "line one #vegan\n#vegan\n#dinner"})
        |> Mehungry.Repo.preload(recipe_hashtags: :hashtag)

      titles = recipe.recipe_hashtags |> Enum.map(& &1.hashtag.title)
      # A repeated tag collapses to a single join row even though the classifier
      # may also independently want "vegan".
      assert Enum.count(titles, &(&1 == "vegan")) == 1
      assert "dinner" in titles
    end

    test "search_hashtag1 returns every recipe sharing a #tag (Rule 1)", %{user: user} do
      for _ <- 1..3 do
        recipe_fixture(user, %{description: "shared tag #reunion here"})
      end

      recipe_fixture(user, %{description: "no tag here"})

      {_query, {recipes, _cursor}} = Food.search_hashtag1("#reunion")
      assert length(recipes) == 3
    end

    test "deleting a recipe keeps the Hashtag and other recipes' links (Rule 2)", %{user: user} do
      recipes =
        for _ <- 1..3 do
          recipe_fixture(user, %{description: "keep me #persistent"})
        end

      assert Mehungry.Hashtag.get_hashtag_by_title("persistent")

      [victim | _rest] = recipes
      Food.delete_recipe(victim.id)

      # The hashtag row itself survives (stale tags are fine to leave behind)...
      assert Mehungry.Hashtag.get_hashtag_by_title("persistent")
      # ...and the remaining 2 recipes are still found through it.
      {_query, {remaining, _cursor}} = Food.search_hashtag1("#persistent")
      assert length(remaining) == 2
    end

    test "delete_user_recipe/2 removes a recipe the user owns", %{user: user} do
      recipe = recipe_fixture(user)

      assert {:ok, _} = Food.delete_user_recipe(user, recipe.id)
      refute Food.get_recipe_no_caching!(recipe.id)
    end

    test "delete_user_recipe/2 deletes a recipe referenced by a like and a meal", %{user: user} do
      recipe = recipe_fixture(user)
      # Blocking refs (FK on_delete: :nothing) that previously made the recipe
      # undeletable: a like and a calendar/meal-plan meal entry.
      {:ok, _} = Food.like_recipe(user.id, recipe.id)

      Mehungry.Repo.insert!(%Mehungry.Plans.Meal{
        recipe_id: recipe.id,
        meal_title: "Lunch"
      })

      assert {:ok, _} = Food.delete_user_recipe(user, recipe.id)
      refute Food.get_recipe_no_caching!(recipe.id)
    end

    test "delete_user_recipe/2 refuses a recipe owned by someone else", %{user: user} do
      other = user_fixture()
      recipe = recipe_fixture(other)

      assert {:error, :not_found} = Food.delete_user_recipe(user, recipe.id)
      # The other user's recipe is untouched.
      assert Food.get_recipe_no_caching!(recipe.id)
    end

    test "non-Latin (Greek) hashtags round-trip through search", %{user: user} do
      recipe_fixture(user, %{description: "παραδοσιακό #φαγητό today"})

      {_query, {recipes, _cursor}} = Food.search_hashtag1("#φαγητό")
      assert length(recipes) == 1
    end

    test "plant-only recipe is auto-tagged #vegan and #vegetarian (Rule 5)", %{user: user} do
      # Default ingredient_fixture category ("category") is not animal-derived.
      recipe = recipe_fixture(user, %{description: "simple salad"})
      # Reload from DB: the fixture struct's recipe_hashtags assoc was loaded
      # (empty) at insert, before ensure_recipe_hashtags attached the diet tags.
      recipe = Food.get_recipe_no_caching!(recipe.id)

      titles = recipe.recipe_hashtags |> Enum.map(& &1.hashtag.title)
      assert "vegan" in titles
      assert "vegetarian" in titles
    end

    # The Fasolada case: an author/AI-written #vegetarian #dairy-free on a recipe
    # that lists anchovies. The claim must not be linked, must be unlinked if a
    # past save linked it, and must leave the description.
    test "a diet tag the ingredients contradict is retracted", %{user: user} do
      {:ok, fish} =
        case Food.get_category_by_name("Finfish and Shellfish Products") do
          nil -> Food.create_category(%{name: "Finfish and Shellfish Products", description: "x"})
          category -> {:ok, category}
        end

      recipe =
        recipe_fixture(user, %{description: "Bean soup. #greek #vegetarian #dairy-free #soup"})

      [ri | _] = Mehungry.Repo.preload(recipe, :recipe_ingredients).recipe_ingredients
      ingredient = Food.get_ingredient!(ri.ingredient_id)
      {:ok, _} = Food.update_ingredient(ingredient, %{category_id: fish.id})

      assert {:ok, _} = Food.ensure_recipe_hashtags(recipe.id)

      recipe = Food.get_recipe_no_caching!(recipe.id)
      titles = Enum.map(recipe.recipe_hashtags, & &1.hashtag.title)

      refute "vegetarian" in titles
      refute "vegan" in titles
      assert "dairy-free" in titles
      assert "greek" in titles
      assert "soup" in titles
      assert recipe.description == "Bean soup. #greek #dairy-free #soup"

      # Idempotent, and the planner's diet gate no longer sees it.
      assert {:ok, 0} = Food.ensure_recipe_hashtags(recipe.id)
      assert MapSet.size(Food.recipe_ids_with_diet_tag([recipe.id], :vegetarian)) == 0
    end

    # Nutrition tags are earned from the stored numbers: linked when the rule
    # holds, and a claimed one the numbers don't support is retracted.
    test "nutrition tags follow the recipe's numbers", %{user: user} do
      import Ecto.Query

      node = fn name, amount, unit ->
        %{"name" => name, "amount" => amount, "measurement_unit" => unit, "children" => []}
      end

      # 2000 kcal, 150 g protein (30% of energy), 300 g carbs.
      nutrients = %{
        "Energy" => node.("Energy", 2000.0, "kcal"),
        "Protein" => node.("Protein", 150.0, "g"),
        "Carbohydrates" => node.("Carbohydrates", 300.0, "g")
      }

      recipe = recipe_fixture(user, %{description: "Hearty stew #dinner #low-carb #keto"})

      # Never computed yet → the claims are unknown, not contradicted.
      assert {:ok, _} = Food.ensure_recipe_hashtags(recipe.id)
      assert Food.get_recipe_no_caching!(recipe.id).description =~ "#low-carb"

      Mehungry.Repo.update_all(from(r in Mehungry.Food.Recipe, where: r.id == ^recipe.id),
        set: [nutrients: nutrients, nutrient_coverage: 1.0]
      )

      assert {:ok, _} = Food.ensure_recipe_hashtags(recipe.id)

      recipe = Food.get_recipe_no_caching!(recipe.id)
      titles = Enum.map(recipe.recipe_hashtags, & &1.hashtag.title)

      assert "high-protein" in titles
      assert "dinner" in titles
      refute "low-carb" in titles
      refute "keto" in titles
      assert recipe.description == "Hearty stew #dinner"

      # Data coverage drops below the floor → the earned tag goes too.
      Mehungry.Repo.update_all(from(r in Mehungry.Food.Recipe, where: r.id == ^recipe.id),
        set: [nutrient_coverage: 0.2]
      )

      assert {:ok, _} = Food.ensure_recipe_hashtags(recipe.id)

      titles =
        Food.get_recipe_no_caching!(recipe.id).recipe_hashtags |> Enum.map(& &1.hashtag.title)

      refute "high-protein" in titles
    end

    test "recipe with a meat ingredient is not auto-tagged vegan/vegetarian (Rule 5)", %{
      user: user
    } do
      mu = measurement_unit_fixture()

      # Ensure a vegan-excluded animal category exists (the env is seeded with the
      # USDA set, e.g. "Beef Products"), then use whatever id the classifier treats
      # as vegan-excluded so this doesn't collide with the seeded name.
      unless Food.get_category_by_name("Beef"),
        do: Food.create_category(%{name: "Beef", description: "meat"})

      beef_category_id = List.first(Food.diet_category_ids(:vegan))

      beef =
        ingredient_fixture(%{name: unique_ingredient()})
        |> then(fn ing ->
          {:ok, ing} = Food.update_ingredient(ing, %{category_id: beef_category_id})
          ing
        end)

      recipe =
        recipe_fixture(user, %{
          description: "hearty stew",
          recipe_ingredients: [
            %{ingredient_id: beef.id, measurement_unit_id: mu.id, quantity: 5}
          ]
        })

      recipe = Food.get_recipe_no_caching!(recipe.id)

      titles = recipe.recipe_hashtags |> Enum.map(& &1.hashtag.title)
      refute "vegan" in titles
      refute "vegetarian" in titles
    end
  end

  describe "User Meal Test" do
    setup [:create_user]

    test "Create User Meal", %{user: user} do
      recipe = recipe_fixture(user)
      dt_now = NaiveDateTime.utc_now()

      user_meal_params = %{
        start_dt: dt_now,
        end_dt: dt_now,
        title: "Breakfast",
        consume_portions: 3,
        cooking_portions: 5,
        user_id: user.id,
        recipe_user_meals: [%{recipe_id: recipe.id, consume_portions: 3, cooking_portions: 5}]
      }

      assert {:ok, %UserMeal{} = _user_meal} = History.create_user_meal(user_meal_params)
    end
  end

  # Property-based: these hold against whatever categories the DB carries (the
  # test DB is seeded with the real category catalogue), without pinning ids.
  describe "diet_category_ids/2" do
    test "omnivore excludes nothing" do
      assert Food.diet_category_ids(:omnivore) == []
    end

    test "vegan is a superset of vegetarian (vegan additionally excludes dairy)" do
      veg = MapSet.new(Food.diet_category_ids(:vegetarian))
      vegan = MapSet.new(Food.diet_category_ids(:vegan))
      assert MapSet.subset?(veg, vegan)
    end

    test "the lactose flag is additive and deduped: vegetarian + lactose == vegan" do
      veg_lactose = Food.diet_category_ids(:vegetarian, [:lactose_intolerant])
      vegan = Food.diet_category_ids(:vegan)

      # vegan = vegetarian ∪ {dairy}, so adding the lactose (dairy) flag to the
      # vegetarian set yields exactly the vegan set — and stays deduped.
      assert Enum.sort(veg_lactose) == Enum.sort(vegan)
      assert veg_lactose == Enum.uniq(veg_lactose)
    end

    test "lactose flag alone yields at most the single dairy category, within the vegan set" do
      lactose = Food.diet_category_ids(:omnivore, [:lactose_intolerant])
      vegan = MapSet.new(Food.diet_category_ids(:vegan))

      assert length(lactose) <= 1
      assert MapSet.subset?(MapSet.new(lactose), vegan)
    end
  end
end
