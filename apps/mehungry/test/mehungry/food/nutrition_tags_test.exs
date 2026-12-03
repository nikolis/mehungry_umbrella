defmodule Mehungry.Food.NutritionTagsTest do
  use ExUnit.Case, async: true

  alias Mehungry.Food.NutritionTags, as: Tags

  # A stored (string-keyed) recipe nutrient tree with the given whole-recipe
  # totals. Fibre nests under carbohydrates, as the real tree does.
  defp tree(kcal, protein, carbs, fiber, fat \\ 0.0) do
    node = fn name, amount, unit, children ->
      %{"name" => name, "amount" => amount, "measurement_unit" => unit, "children" => children}
    end

    %{
      "Energy" => node.("Energy", kcal, "kcal", []),
      "Protein" => node.("Protein", protein, "g", []),
      "Total Fat" => node.("Total Fat", fat, "g", []),
      "Carbohydrates" =>
        node.("Carbohydrates", carbs, "g", [
          node.("Complex Carbohydrates", fiber, "g", [node.("Dietary Fiber", fiber, "g", [])])
        ])
    }
  end

  defp recipe(nutrients, opts \\ []) do
    %{
      nutrients: nutrients,
      servings: Keyword.get(opts, :servings, 4),
      nutrient_coverage: Keyword.get(opts, :coverage, 1.0)
    }
  end

  describe "for_recipe/1" do
    test "high-protein at 20% of energy from protein, not below" do
      # 100 g protein = 400 kcal of 2000 = 20%.
      assert "high-protein" in Tags.for_recipe(recipe(tree(2000.0, 100.0, 300.0, 10.0)))
      refute "high-protein" in Tags.for_recipe(recipe(tree(2000.0, 95.0, 300.0, 10.0)))
    end

    test "high-fiber at 3 g per 100 kcal, not below" do
      assert "high-fiber" in Tags.for_recipe(recipe(tree(1000.0, 20.0, 150.0, 30.0)))
      refute "high-fiber" in Tags.for_recipe(recipe(tree(1000.0, 20.0, 150.0, 29.0)))
    end

    test "low-carb needs both the per-serving cap and the energy share" do
      # 80 g net carbs over 4 servings = 20 g each; 320 kcal of 2000 = 16%.
      assert "low-carb" in Tags.for_recipe(recipe(tree(2000.0, 150.0, 90.0, 10.0)))
      # 21 g net per serving.
      refute "low-carb" in Tags.for_recipe(recipe(tree(2000.0, 150.0, 94.0, 10.0)))
      # 20 g per serving but 32% of a small recipe's energy.
      refute "low-carb" in Tags.for_recipe(recipe(tree(1000.0, 50.0, 90.0, 10.0)))
    end

    test "low-carb is never given without a servings count" do
      refute "low-carb" in Tags.for_recipe(recipe(tree(2000.0, 150.0, 40.0, 10.0), servings: nil))

      assert "high-protein" in Tags.for_recipe(
               recipe(tree(2000.0, 150.0, 40.0, 10.0), servings: nil)
             )
    end

    test "nothing below the coverage floor, without coverage, or without energy" do
      rich = tree(2000.0, 150.0, 40.0, 70.0)
      floor = Mehungry.Food.NutrientClaims.coverage_floor()

      assert Tags.for_recipe(recipe(rich, coverage: floor)) != []
      assert Tags.for_recipe(recipe(rich, coverage: floor - 0.01)) == []
      assert Tags.for_recipe(recipe(rich, coverage: nil)) == []
      assert Tags.for_recipe(recipe(tree(0.0, 150.0, 40.0, 70.0))) == []
      assert Tags.for_recipe(recipe(%{})) == []
      assert Tags.for_recipe(recipe(nil)) == []
    end
  end

  describe "unearned_claims/2" do
    test "names the nutrition claims the numbers do not support, any spelling" do
      plain = recipe(tree(2000.0, 40.0, 300.0, 10.0))

      assert Tags.unearned_claims(plain, ~w(soup High-Protein lowcarb high-fibre vegan)) ==
               ~w(High-Protein lowcarb high-fibre)
    end

    test "keto is never earned" do
      assert Tags.unearned_claims(recipe(tree(2000.0, 150.0, 20.0, 10.0)), ["keto", "low-carb"]) ==
               ["keto"]
    end

    test "a recipe whose nutrients were never computed is left alone" do
      assert Tags.unearned_claims(recipe(%{}, coverage: nil), ~w(high-protein keto)) == []
    end
  end
end
