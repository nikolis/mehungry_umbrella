defmodule Mehungry.Social.RecipeFactsTest do
  use ExUnit.Case, async: true

  alias Mehungry.Social.RecipeFacts

  defp nutrient(name, amount, unit \\ "g"),
    do: %{"name" => name, "amount" => amount, "measurement_unit" => unit}

  defp recipe(attrs \\ %{}) do
    Map.merge(
      %{
        id: 7,
        servings: 4,
        nutrient_coverage: 0.9,
        preperation_time_lower_limit: 10,
        cooking_time_lower_limit: 35,
        nutrients: %{
          "Energy" => nutrient("Energy", 1200, "kcal"),
          "Protein" => nutrient("Protein", 72),
          "Total Fat" => nutrient("Total Fat", 32),
          "Total Carbohydrates" =>
            Map.put(nutrient("Total Carbohydrates", 180), "children", [nutrient("Fiber", 48)])
        },
        recipe_hashtags: []
      },
      attrs
    )
  end

  defp tags(titles), do: Enum.map(titles, &%{hashtag: %{title: &1}})

  test "per-serving numbers, time and the earned claims" do
    facts = RecipeFacts.build(recipe())

    assert facts.minutes == 45
    assert facts.servings == 4

    assert facts.per_serving == %{
             kcal: 300.0,
             protein_g: 18.0,
             fat_g: 8.0,
             carbs_g: 45.0,
             fiber_g: 12.0
           }

    # 72 g protein × 4 kcal = 24% of 1200 kcal; 48 g fibre = 4 g per 100 kcal.
    assert facts.claims == [:high_protein, :high_fiber]
  end

  test "no claims below the nutrient-coverage floor, no numbers without servings" do
    assert RecipeFacts.build(recipe(%{nutrient_coverage: 0.5})).claims == []
    assert RecipeFacts.build(recipe(%{nutrient_coverage: nil})).claims == []
    assert RecipeFacts.build(recipe(%{servings: nil})).per_serving == nil
    assert RecipeFacts.build(recipe(%{servings: 0})).per_serving == nil
  end

  test "low-carb is never a claim in the text" do
    low_carb =
      recipe(%{
        nutrients: %{
          "Energy" => nutrient("Energy", 1200, "kcal"),
          "Protein" => nutrient("Protein", 10),
          "Total Carbohydrates" => nutrient("Total Carbohydrates", 20)
        }
      })

    assert "low-carb" in Mehungry.Food.NutritionTags.for_recipe(low_carb)
    assert RecipeFacts.build(low_carb).claims == []
  end

  test "diets come from the linked hashtags, most specific only" do
    diets = fn titles -> RecipeFacts.build(recipe(%{recipe_hashtags: tags(titles)})).diets end

    assert diets.(["vegan", "vegetarian", "dairy-free"]) == [:vegan]
    assert diets.(["vegetarian", "dairy-free"]) == [:vegetarian, :dairy_free]
    assert diets.(["pescatarian"]) == [:pescatarian]
    assert diets.(["dinner"]) == []
    assert RecipeFacts.build(recipe(%{recipe_hashtags: nil})).diets == []
  end

  test "hashtags: bare words, claim and diet tags first, brand tags left to the caller" do
    facts =
      RecipeFacts.build(
        recipe(%{
          recipe_hashtags: tags(["Pasta Night", "m3hungry", "high-protein", "#vegan", "recipe"])
        })
      )

    assert facts.hashtags == ["highprotein", "vegan", "pastanight"]
  end

  test "language: the option, else the recipe's own, else English" do
    assert RecipeFacts.language(recipe()) == :en
    assert RecipeFacts.language(recipe(%{language_name: "Gr"})) == :el
    assert RecipeFacts.language(recipe(%{language_name: "el"})) == :el
    assert RecipeFacts.language(recipe(%{language_name: "Gr"}), language: "En") == :en
    assert RecipeFacts.language(recipe(), language: "Greek") == :el
  end

  test "url: the locale-prefixed page, tagged with the network" do
    assert RecipeFacts.url(recipe(), :pinterest, :el) ==
             "https://www.m3hungry.com/el/browse/7" <>
               "?utm_source=pinterest&utm_medium=social&utm_campaign=recipe"

    assert RecipeFacts.url(%{}, :facebook, :en) == nil
  end
end
