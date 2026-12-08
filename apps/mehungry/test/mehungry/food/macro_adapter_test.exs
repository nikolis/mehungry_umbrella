defmodule Mehungry.Food.MacroAdapterTest do
  use Mehungry.DataCase, async: true

  import Ecto.Query

  alias Mehungry.{Food, Repo}
  alias Mehungry.Food.{MacroAdapter, Recipe}
  alias Mehungry.{AccountsFixtures, FoodFixtures}

  setup do
    user = AccountsFixtures.user_fixture()
    {recipe, ids} = FoodFixtures.macro_recipe_fixture(user)
    %{recipe: recipe, user: user, ids: ids}
  end

  defp by_ingredient(adaptation, ids) do
    Map.new(ids, fn {key, id} ->
      {key, Enum.find(adaptation.ingredients, &(&1.ingredient_id == id))}
    end)
  end

  describe "parse_target/1" do
    test "accepts string or atom keys and numeric strings" do
      assert {:ok, %{kcal: 600.0, protein_pct: 30.0}} =
               MacroAdapter.parse_target(%{
                 "kcal" => "600",
                 "protein_pct" => "30",
                 "carbs_pct" => 40,
                 "fat_pct" => 30
               })
    end

    test "rejects a split that does not add up to 100" do
      assert {:error, :invalid_target} =
               MacroAdapter.parse_target(%{
                 kcal: 600,
                 protein_pct: 50,
                 carbs_pct: 40,
                 fat_pct: 30
               })
    end

    test "rejects out-of-range kcal and missing fields" do
      assert {:error, :invalid_target} =
               MacroAdapter.parse_target(%{kcal: 10, protein_pct: 30, carbs_pct: 40, fat_pct: 30})

      assert {:error, :invalid_target} = MacroAdapter.parse_target(%{kcal: 600})
    end
  end

  test "target_macros/1 converts the split to grams" do
    assert %{kcal: 600, protein_g: 45.0, carbs_g: 60.0, fat_g: 20.0} =
             MacroAdapter.target_macros(%{kcal: 600, protein_pct: 30, carbs_pct: 40, fat_pct: 30})
  end

  describe "adapt_recipe/3" do
    @high_protein %{kcal: 500, protein_pct: 45, carbs_pct: 30, fat_pct: 25}

    test "a high-protein target scales the drivers and leaves the rest", %{
      recipe: recipe,
      ids: ids
    } do
      assert {:ok, a} = Food.adapt_recipe(recipe, @high_protein)
      i = by_ingredient(a, ids)

      assert i.chicken.new_quantity > i.chicken.old_quantity
      assert i.rice.new_quantity < i.rice.old_quantity
      assert i.oil.adjustable

      # Salt (no data, tiny) and onion (a minor carb share) keep their quantity.
      refute i.salt.adjustable
      assert i.salt.new_quantity == 3.0
      refute i.onion.adjustable
      assert i.onion.new_quantity == 80.0

      assert a.fit in [:exact, :close]

      assert_in_delta a.adapted.protein_g,
                      a.target_macros.protein_g,
                      a.target_macros.protein_g * 0.1

      assert_in_delta a.adapted.carbs_g, a.target_macros.carbs_g, a.target_macros.carbs_g * 0.1
      assert_in_delta a.adapted.kcal, a.target_macros.kcal, a.target_macros.kcal * 0.1
    end

    test "rounds grams to steps of 5 and keeps factors inside the bounds", %{recipe: recipe} do
      {:ok, a} = Food.adapt_recipe(recipe, @high_protein)

      for i <- a.ingredients, i.adjustable, i.new_quantity >= 20 do
        assert rem(trunc(i.new_quantity), 5) == 0
      end

      for i <- a.ingredients do
        assert i.factor >= MacroAdapter.min_factor() - 0.05
        assert i.factor <= MacroAdapter.max_factor() + 0.05
      end
    end

    test "gives each ingredient's grams per serving, before and after", %{recipe: recipe} do
      {:ok, a} = Food.adapt_recipe(recipe, @high_protein)
      # Quantities are in grams for the whole 2-serving recipe.
      for i <- a.ingredients do
        assert i.old_grams_per_serving == round(i.old_quantity / 2)
        assert_in_delta i.new_grams_per_serving, i.new_quantity / 2, 1
      end
    end

    test "an ingredient with quantity 0 ('to taste') doesn't crash; it stays as it is",
         %{recipe: recipe, ids: ids} do
      Mehungry.Repo.update_all(
        from(ri in Mehungry.Food.RecipeIngredient,
          where: ri.recipe_id == ^recipe.id and ri.ingredient_id == ^ids.salt
        ),
        set: [quantity: 0.0]
      )

      {:ok, a} = Food.adapt_recipe(Mehungry.Repo.reload!(recipe), @high_protein)
      salt = Enum.find(a.ingredients, &(&1.ingredient_id == ids.salt))
      assert salt.factor == 1.0 and salt.new_quantity == 0.0
    end

    test "reports the original macros per serving", %{recipe: recipe} do
      {:ok, a} = Food.adapt_recipe(recipe, @high_protein)
      # (200 g chicken + 300 g rice + 20 g oil + 80 g onion) / 2 servings
      assert_in_delta a.original.protein_g, (62 + 8.1 + 0.88) / 2, 0.2
      assert_in_delta a.original.fat_g, (7.2 + 0.9 + 20 + 0.08) / 2, 0.2
    end

    test "is deterministic", %{recipe: recipe} do
      assert Food.adapt_recipe(recipe, @high_protein) == Food.adapt_recipe(recipe, @high_protein)
    end

    test "an unreachable target is :partial and says it hit the limits", %{recipe: recipe} do
      {:ok, a} =
        Food.adapt_recipe(recipe, %{kcal: 1500, protein_pct: 95, carbs_pct: 0, fat_pct: 5})

      assert a.fit == :partial
      assert :bounded_by_limits in a.notes
    end

    test "never changes the original recipe", %{recipe: recipe} do
      before = Repo.preload(Repo.get!(Recipe, recipe.id), :recipe_ingredients)
      {:ok, _} = Food.adapt_recipe(recipe, @high_protein)
      after_ = Repo.preload(Repo.get!(Recipe, recipe.id), :recipe_ingredients)

      assert Enum.map(before.recipe_ingredients, & &1.quantity) ==
               Enum.map(after_.recipe_ingredients, & &1.quantity)
    end

    test "an ingredient with quantity 0 keeps it instead of crashing", %{recipe: recipe, ids: ids} do
      from(ri in Mehungry.Food.RecipeIngredient,
        where: ri.recipe_id == ^recipe.id and ri.ingredient_id == ^ids.onion
      )
      |> Repo.update_all(set: [quantity: 0.0])

      assert {:ok, a} = Food.adapt_recipe(recipe.id, @high_protein)
      onion = Enum.find(a.ingredients, &(&1.ingredient_id == ids.onion))

      refute onion.adjustable
      refute onion.changed
      assert onion.new_quantity == 0.0
      assert onion.factor == 1.0
      assert is_nil(onion.new_grams_per_serving)
    end

    test "rejects an invalid target", %{recipe: recipe} do
      assert {:error, :invalid_target} = Food.adapt_recipe(recipe, %{kcal: 500})
    end

    test "a recipe without nutrient data cannot be adapted", %{user: user} do
      recipe = FoodFixtures.recipe_fixture(user)
      assert {:error, :no_nutrient_data} = Food.adapt_recipe(recipe, @high_protein)
    end
  end

  describe "locked and edited amounts" do
    @high_protein %{kcal: 500, protein_pct: 45, carbs_pct: 30, fat_pct: 25}

    defp ri_id(recipe, ingredient_id) do
      Repo.one!(
        from ri in Mehungry.Food.RecipeIngredient,
          where: ri.recipe_id == ^recipe.id and ri.ingredient_id == ^ingredient_id,
          select: ri.id
      )
    end

    test "a locked driver keeps its amount while the others still move", %{
      recipe: recipe,
      ids: ids
    } do
      chicken_ri = ri_id(recipe, ids.chicken)

      assert {:ok, a} = Food.adapt_recipe(recipe, @high_protein, locked: [to_string(chicken_ri)])
      i = by_ingredient(a, ids)

      assert i.chicken.locked
      assert i.chicken.adjustable
      assert i.chicken.new_quantity == 200.0
      refute i.chicken.changed
      refute i.rice.locked
      assert i.rice.changed
    end

    test "fixing every row only recalculates the macros", %{recipe: recipe, ids: ids} do
      quantities = %{
        ri_id(recipe, ids.chicken) => 200,
        ri_id(recipe, ids.rice) => "150",
        ri_id(recipe, ids.oil) => 20,
        ri_id(recipe, ids.onion) => 80,
        ri_id(recipe, ids.salt) => 3
      }

      assert {:ok, a} = Food.adapt_recipe(recipe, @high_protein, quantities: quantities)
      i = by_ingredient(a, ids)

      assert Enum.all?(a.ingredients, & &1.locked)
      assert i.rice.new_quantity == 150.0
      assert i.chicken.new_quantity == 200.0
      assert i.rice.new_grams_per_serving == 75
      # Carbs per serving: rice 150 g × 28% + onion 80 g × 9.3%, over 2 servings.
      assert a.adapted.carbs_g == Float.round((150 * 0.28 + 80 * 0.093) / 2, 1)
      assert a.notes == []
    end

    test "quantities win over locked", %{recipe: recipe, ids: ids} do
      rice_ri = ri_id(recipe, ids.rice)

      assert {:ok, a} =
               Food.adapt_recipe(recipe, @high_protein,
                 locked: [rice_ri],
                 quantities: %{rice_ri => 100}
               )

      assert by_ingredient(a, ids).rice.new_quantity == 100.0
    end

    test "a bad amount is rejected", %{recipe: recipe, ids: ids} do
      rice_ri = ri_id(recipe, ids.rice)

      for bad <- [-5, "abc", "", 1_000_000] do
        assert {:error, :invalid_quantity} =
                 Food.adapt_recipe(recipe, @high_protein, quantities: %{rice_ri => bad})
      end

      assert {:error, :invalid_quantity} =
               Food.adapt_recipe(recipe, @high_protein, locked: ["x"])
    end

    test "saving stores exactly the amounts given and leaves out an ingredient set to 0", %{
      recipe: recipe,
      user: user,
      ids: ids
    } do
      quantities = %{
        ri_id(recipe, ids.chicken) => 260,
        ri_id(recipe, ids.rice) => 180,
        ri_id(recipe, ids.oil) => 0,
        ri_id(recipe, ids.onion) => 80,
        ri_id(recipe, ids.salt) => 3
      }

      assert {:ok, copy, _a} =
               Food.save_adapted_copy(recipe.id, @high_protein, user.id, quantities: quantities)

      saved =
        copy
        |> Repo.preload(:recipe_ingredients, force: true)
        |> Map.fetch!(:recipe_ingredients)
        |> Map.new(&{&1.ingredient_id, &1.quantity})

      assert saved[ids.chicken] == 260.0
      assert saved[ids.rice] == 180.0
      refute Map.has_key?(saved, ids.oil)
    end
  end

  describe "rounding stays inside the bounds" do
    test "a counted portion never goes past 3× after rounding to halves", %{
      recipe: recipe,
      ids: ids
    } do
      portion =
        Repo.insert!(%Mehungry.Food.IngredientPortion{
          ingredient_id: ids.chicken,
          amount: 1.0,
          gram_weight: 100.0,
          description: "1 piece"
        })

      # 0.25 piece of chicken: ×3 is 0.75, which half-step rounding made 1.0 (×4).
      from(ri in Mehungry.Food.RecipeIngredient,
        where: ri.recipe_id == ^recipe.id and ri.ingredient_id == ^ids.chicken
      )
      |> Repo.update_all(
        set: [quantity: 0.25, measurement_unit_id: nil, ingredient_portion_id: portion.id]
      )

      target = %{kcal: 2000, protein_pct: 60, carbs_pct: 20, fat_pct: 20}
      assert {:ok, a} = Food.adapt_recipe(recipe.id, target)
      chicken = by_ingredient(a, ids).chicken

      assert chicken.adjustable
      assert chicken.new_quantity <= 0.25 * MacroAdapter.max_factor()
      assert chicken.new_quantity == 0.5
    end
  end

  describe "save_adapted_copy/4" do
    test "saves a private copy with the new quantities", %{recipe: recipe, user: user, ids: ids} do
      other = AccountsFixtures.user_fixture()
      target = %{"kcal" => "500", "protein_pct" => "45", "carbs_pct" => "30", "fat_pct" => "25"}

      assert {:ok, copy, adaptation} = Food.save_adapted_copy(recipe.id, target, other.id)

      copy = Repo.preload(copy, :recipe_ingredients)
      assert copy.private
      assert copy.user_id == other.id
      assert copy.adapted_from_recipe_id == recipe.id
      assert copy.title == "#{recipe.title} (adapted)"
      assert copy.servings == recipe.servings
      assert copy.nutrients != %{}

      chicken = Enum.find(copy.recipe_ingredients, &(&1.ingredient_id == ids.chicken))
      expected = Enum.find(adaptation.ingredients, &(&1.ingredient_id == ids.chicken))
      assert chicken.quantity == expected.new_quantity
      assert chicken.quantity > 200

      # The original is untouched, and a second save gets a fresh title.
      original = Repo.preload(Repo.get!(Recipe, recipe.id), :recipe_ingredients)

      assert Enum.find(original.recipe_ingredients, &(&1.ingredient_id == ids.chicken)).quantity ==
               200

      assert {:ok, second, _} = Food.save_adapted_copy(recipe.id, target, other.id)
      assert second.title == "#{recipe.title} (adapted 2)"
      _ = user
    end

    test "adapting a copy again does not stack the suffix", %{recipe: recipe} do
      client = AccountsFixtures.user_fixture()
      target = %{"kcal" => "500", "protein_pct" => "45", "carbs_pct" => "30", "fat_pct" => "25"}

      {:ok, copy, _} = Food.save_adapted_copy(recipe.id, target, client.id, meal_only: true)
      {:ok, again, _} = Food.save_adapted_copy(copy.id, target, client.id, meal_only: true)

      assert copy.title == "#{recipe.title} (adapted)"
      assert again.title == "#{recipe.title} (adapted 2)"
    end

    test "a title that already stacked suffixes is healed", %{recipe: recipe} do
      client = AccountsFixtures.user_fixture()
      target = %{"kcal" => "500", "protein_pct" => "45", "carbs_pct" => "30", "fat_pct" => "25"}

      {:ok, copy, _} = Food.save_adapted_copy(recipe.id, target, client.id, meal_only: true)
      # A copy named before the suffix stopped stacking.
      copy
      |> Ecto.Changeset.change(title: "#{recipe.title} (adapted) (adapted)")
      |> Repo.update!()

      {:ok, again, _} = Food.save_adapted_copy(copy.id, target, client.id, meal_only: true)
      assert again.title == "#{recipe.title} (adapted)"
    end
  end

  describe "meal_kcal/2" do
    test "splits the daily target by meal type" do
      assert MacroAdapter.meal_kcal(2000, "breakfast") == 500
      assert MacroAdapter.meal_kcal(2000, "morning_snack") == 200
      assert MacroAdapter.meal_kcal(2000, "lunch") == 600
      assert MacroAdapter.meal_kcal(2000, "afternoon_snack") == 200
      assert MacroAdapter.meal_kcal(2000, "dinner") == 500
      assert MacroAdapter.meal_kcal(2000, nil) == 670
    end

    test "is nil without a daily target" do
      assert MacroAdapter.meal_kcal(nil, "lunch") == nil
      assert MacroAdapter.meal_kcal(0, "lunch") == nil
    end
  end

  describe "per_serving_macros/1 and ingredient_macros_per_100g/1" do
    test "a recipe's macros per serving match the adapter's original", %{recipe: recipe} do
      {:ok, a} = Food.adapt_recipe(recipe, @high_protein)
      assert MacroAdapter.per_serving_macros(recipe) == a.original
    end

    test "per 100 g of each ingredient, in one batch", %{ids: ids} do
      m = Food.ingredient_macros_per_100g([ids.chicken, ids.oil, ids.salt])

      assert %{kcal: 165} = m[ids.chicken]
      assert_in_delta m[ids.chicken].protein_g, 31.0, 0.1
      assert_in_delta m[ids.oil].fat_g, 100.0, 0.1
      # No energy data → left out.
      refute Map.has_key?(m, ids.salt)
      assert Food.ingredient_macros_per_100g([]) == %{}
    end
  end

  test "suggested split never has negative carbs (no-carb recipe rounding)" do
    # 50 g protein, 0 carbs, 22.3 g fat: 200 + 200.7 kcal → 49.9% / 50.1% → 50 + 50.
    recipe = %Recipe{
      servings: 1,
      nutrients: %{
        "Energy" => %{
          "name" => "Energy",
          "amount" => 401,
          "measurement_unit" => "kcal",
          "children" => []
        },
        "Protein" => %{
          "name" => "Protein",
          "amount" => 50.12,
          "measurement_unit" => "gram",
          "children" => []
        },
        "Total Fat" => %{
          "name" => "Total Fat",
          "amount" => 22.25,
          "measurement_unit" => "gram",
          "children" => []
        }
      }
    }

    %{protein_pct: p, carbs_pct: c, fat_pct: f} = MacroAdapter.suggested_target(recipe)
    assert c >= 0
    assert p + c + f == 100
  end

  describe "per_serving_kcal/2" do
    test "splits a meal target over the portions eaten" do
      assert MacroAdapter.per_serving_kcal(450, 2) == 225
      assert MacroAdapter.per_serving_kcal(450, 2.0) == 225
      assert MacroAdapter.per_serving_kcal(200, 0.5) == 400
      assert MacroAdapter.per_serving_kcal(450, 1) == 450
    end

    test "treats missing or non-positive portions as one serving" do
      assert MacroAdapter.per_serving_kcal(450, nil) == 450
      assert MacroAdapter.per_serving_kcal(450, 0) == 450
    end

    test "is nil without a meal target" do
      assert MacroAdapter.per_serving_kcal(nil, 2) == nil
    end

    test "is nil when a serving would be below the adapter's minimum" do
      assert MacroAdapter.per_serving_kcal(120, 3) == nil
    end
  end

  test "adapted_from_title hides a private original from viewers who can't see it", %{
    recipe: recipe,
    user: user
  } do
    recipe = recipe |> Ecto.Changeset.change(private: true) |> Repo.update!()
    copy = %Recipe{adapted_from_recipe_id: recipe.id}

    assert MacroAdapter.adapted_from_title(copy, user) == recipe.title
    assert MacroAdapter.adapted_from_title(copy, AccountsFixtures.user_fixture()) == nil
    assert MacroAdapter.adapted_from_title(copy, nil) == nil
  end

  describe "adapted_from_recipe_id" do
    test "is set by the adapter only, never from recipe params", %{recipe: recipe, user: user} do
      changeset = Recipe.changeset(%Recipe{}, %{"adapted_from_recipe_id" => recipe.id})
      assert Ecto.Changeset.get_change(changeset, :adapted_from_recipe_id) == nil

      target = %{kcal: 500, protein_pct: 45, carbs_pct: 30, fat_pct: 25}
      {:ok, copy, _} = Food.save_adapted_copy(recipe.id, target, user.id)
      assert copy.adapted_from_recipe_id == recipe.id
    end
  end

  describe "an adapted copy" do
    use Oban.Testing, repo: Mehungry.Repo

    test "queues no AI work (translation, embedding, roles, filter judge)", %{
      recipe: recipe,
      user: user
    } do
      target = %{kcal: 500, protein_pct: 45, carbs_pct: 30, fat_pct: 25}
      {:ok, copy, _} = Food.save_adapted_copy(recipe.id, target, user.id, meal_only: true)

      for worker <- [
            Mehungry.ObanWorkers.RecipeTranslationWorker,
            Mehungry.ObanWorkers.RecipeEmbeddingWorker,
            Mehungry.ObanWorkers.RecipeMealRoleClassificationWorker,
            Mehungry.ObanWorkers.RecipeQualityCheckWorker
          ] do
        refute_enqueued(worker: worker, args: %{recipe_id: copy.id})
      end
    end
  end

  describe "save_adapted_copy/4 with meal_only" do
    test "the copy stays out of the owner's recipe lists", %{recipe: recipe} do
      client = AccountsFixtures.user_fixture()
      target = %{kcal: 500, protein_pct: 45, carbs_pct: 30, fat_pct: 25}

      assert {:ok, copy, _} =
               Food.save_adapted_copy(recipe.id, target, client.id, meal_only: true)

      assert copy.meal_only

      assert Mehungry.Accounts.UserContent.list_user_created_recipes(client) == []
      assert Food.count_user_created_recipes(client.id) == 0
      assert Food.adapted_from_title(copy) == recipe.title

      # The viewer's own "Save as my copy" is a normal recipe of theirs.
      assert {:ok, own, _} = Food.save_adapted_copy(recipe.id, target, client.id)
      refute own.meal_only
      assert Food.count_user_created_recipes(client.id) == 1
    end
  end
end
