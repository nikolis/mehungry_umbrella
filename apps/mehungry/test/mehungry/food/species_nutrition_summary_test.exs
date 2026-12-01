defmodule Mehungry.Food.SpeciesNutritionSummaryTest do
  use ExUnit.Case, async: true

  alias Mehungry.Food.SpeciesNutritionSummary, as: Summary

  defp node(name, amount, unit, children \\ []) do
    %{"name" => name, "amount" => amount, "measurement_unit" => unit, "children" => children}
  end

  defp tree do
    %{
      "Carbohydrates" =>
        node("Carbohydrates", 8.1, "gram", [
          node("Total Sugars", 3.2, "gram", [
            node("Glucose", 1.5, "gram"),
            node("Fructose", 1.4, "gram")
          ])
        ]),
      "Total Fat" =>
        node("Total Fat", 2.0, "gram", [
          node("Saturated Fat", 0.3, "gram"),
          node("Monounsaturated Fat", 1.0, "gram")
        ]),
      "Minerals" =>
        node("Minerals", 0, "milligram", [
          node("Potassium, K", 123.0, "milligram"),
          node("Iron, Fe", 0.25, "milligram"),
          node("Sodium, Na", 0.0, "milligram")
        ]),
      "Vitamins" => node("Vitamins", 0, "milligram", [node("Vitamin C", 1.3, "milligram")])
    }
  end

  test "composition_summary/2 names the sugars and the fat quality" do
    assert Summary.composition_summary("Eggplant, raw", tree()) ==
             "Per 100 g, Eggplant, raw contains 3.2 g of total sugars, led by glucose and fructose. " <>
               "Its fat is mostly unsaturated."
  end

  test "composition_summary/2 is nil for an empty tree" do
    assert Summary.composition_summary("Eggplant", %{}) == nil
  end

  test "micronutrient_summary/2 lists positive micros in priority order" do
    assert Summary.micronutrient_summary("Eggplant", tree()) ==
             "Per 100 g, Eggplant also provides 0.250 mg iron, 123.0 mg potassium and 1.3 mg vitamin C."
  end

  test "micronutrient_summary/2 is nil without mineral/vitamin groups" do
    assert Summary.micronutrient_summary("Eggplant", %{}) == nil
  end

  describe "default_ingredient/1" do
    defp ing(id, name, class \\ "SR Legacy"), do: %{id: id, name: name, food_class: class}

    test "prefers the plain raw food over cooked-with-salt variants" do
      cooked = ing(1, "Kale, cooked, boiled, drained, with salt")
      frozen = ing(2, "Kale, frozen, unprepared")
      raw = ing(3, "Kale, raw")

      assert Summary.default_ingredient([cooked, frozen, raw]) == raw
    end

    test "a raw food beats a Foundation-class processed one" do
      frozen = ing(1, "Carrots, frozen, unprepared", "Foundation")
      baby = ing(2, "Carrots, baby, raw")
      raw = ing(3, "Carrots, raw")

      assert Summary.default_ingredient([frozen, baby, raw]) == raw
    end

    test "Foundation breaks a tie between equally plain foods" do
      a = ing(1, "Fennel, bulb, raw")
      b = ing(2, "Fennel, leaves, raw", "Foundation")

      assert Summary.default_ingredient([a, b]) == b
    end

    test "'oil'/'meal' match whole words only" do
      boiled = ing(1, "Celery, cooked, boiled, drained, without salt")
      oil = ing(2, "Celery seed oil")

      assert Summary.default_ingredient([oil, boiled]) == boiled
    end

    test "raw tomato beats tomato paste and juice (prod showed paste kcal as 'Tomato')" do
      paste = ing(1, "Tomato products, canned, paste, without salt added", "Foundation")
      juice = ing(2, "Tomato juice, canned, without salt added")
      raw = ing(3, "Tomatoes, red, ripe, raw, year round average")

      assert Summary.default_ingredient([paste, juice, raw]) == raw
    end

    test "almonds beat almond milk" do
      milk = ing(1, "Beverages, almond milk, unsweetened, shelf stable")
      nuts = ing(2, "Nuts, almonds")

      assert Summary.default_ingredient([milk, nuts]) == nuts
    end

    test "a raw apple beats apple juice with added vitamin C" do
      juice = ing(1, "Apple juice, with added vitamin C, from concentrate, shelf stable")
      raw = ing(2, "Apples, fuji, with skin, raw")

      assert Summary.default_ingredient([juice, raw]) == raw
    end

    test "an uncooked food beats a cooked one even without a 'raw' marker" do
      boiled = ing(1, "Broccoli, cooked, boiled, drained, without salt")
      plain = ing(2, "Broccoli, leaves")

      assert Summary.default_ingredient([boiled, plain]) == plain
    end

    test "the whole egg beats egg white and yolk (prod showed egg white's 52 kcal as 'Egg')" do
      white = ing(1, "Egg, white, raw, fresh")
      yolk = ing(2, "Egg, yolk, raw, fresh")
      whole = ing(3, "Egg, whole, raw, fresh")

      assert Summary.default_ingredient([white, yolk, whole]) == whole
    end

    test "'white' is not penalised: white mushrooms stay the default" do
      white = ing(1, "Mushrooms, white, raw")
      cooked = ing(2, "Mushrooms, white, cooked, boiled, drained, without salt")

      assert Summary.default_ingredient([cooked, white]) == white
    end

    test "falls back to a processed form when that's all there is" do
      juice = ing(1, "Cherry juice, tart")
      assert Summary.default_ingredient([juice]) == juice
    end

    test "nil for an empty list" do
      assert Summary.default_ingredient([]) == nil
    end

    test "with no plain entry, frozen unsweetened beats canned in heavy syrup" do
      canned = ing(1, "Boysenberries, canned, heavy syrup")
      frozen = ing(2, "Boysenberries, frozen, unsweetened")

      assert Summary.default_ingredient([canned, frozen]) == frozen
    end

    test "a preserved whole food beats a derived product" do
      oil = ing(1, "Fish oil, cod liver")
      canned = ing(2, "Fish, cod, Atlantic, canned, solids and liquid")

      assert Summary.default_ingredient([oil, canned]) == canned
    end

    test "an alcoholic drink is not a 'processed' beverage of something else" do
      cocktail = ing(1, "Cranberry juice cocktail, bottled")
      drink = ing(2, "Alcoholic beverage, distilled, all (gin, rum, vodka, whiskey) 80 proof")

      assert Summary.default_ingredient([cocktail, drink]) == drink
    end
  end

  describe "ingredient_form/1" do
    test "classifies plain, cooked and processed names" do
      assert Summary.ingredient_form(%{name: "Collards, raw"}) == :plain
      assert Summary.ingredient_form(%{name: "Nuts, almonds"}) == :plain
      assert Summary.ingredient_form(%{name: "Alcoholic beverages, wine, rose"}) == :plain
      assert Summary.ingredient_form(%{name: "Dove, cooked (includes squab)"}) == :cooked

      assert Summary.ingredient_form(%{name: "Almond milk, unsweetened, plain, refrigerated"}) ==
               :processed

      assert Summary.ingredient_form(%{name: "Collards, cooked, boiled, drained, with salt"}) ==
               :processed

      assert Summary.ingredient_form(%{name: "Boysenberries, canned, heavy syrup"}) == :processed
      assert Summary.ingredient_form(nil) == :plain
    end
  end

  describe "headline_name/2" do
    test "a plain food speaks for its species" do
      assert Summary.headline_name("Collards", %{name: "Collards, raw"}) == "Collards"
      assert Summary.headline_name("Collards", nil) == "Collards"
    end

    test "a processed or cooked food is named by its form (prod: almond milk kcal as 'almond')" do
      milk = %{name: "Almond milk, unsweetened, plain, refrigerated"}
      assert Summary.headline_name("almond", milk) == "almond (milk)"
      assert Summary.headline_name("Cherry", %{name: "Cherry juice, tart"}) == "Cherry (juice)"

      assert Summary.headline_name("Escarole", %{
               name: "Escarole, cooked, boiled, drained, no salt added"
             }) == "Escarole (cooked)"

      assert Summary.headline_name("Boysenberries", %{name: "Boysenberries, frozen, unsweetened"}) ==
               "Boysenberries (frozen)"
    end
  end

  test "species_ingredients/1 leads with the default, rest name-sorted" do
    foods =
      for name <- [
            "Kale, frozen, unprepared",
            "Kale, raw",
            "Kale, cooked, boiled, drained, with salt"
          ],
          do: %{ingredient: %{name: name, food_class: "SR Legacy"}}

    assert Summary.species_ingredients(%{foundemental_foods: foods}) |> Enum.map(& &1.name) ==
             ["Kale, raw", "Kale, cooked, boiled, drained, with salt", "Kale, frozen, unprepared"]
  end
end
