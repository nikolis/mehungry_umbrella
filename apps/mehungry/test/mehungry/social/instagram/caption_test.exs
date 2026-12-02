defmodule Mehungry.Social.Instagram.CaptionTest do
  use ExUnit.Case, async: true

  alias Mehungry.Social.Instagram.Caption

  @max_length 2200

  defp recipe(attrs \\ %{}) do
    Map.merge(
      %{
        title: "Greek Salad",
        description: "A fresh summer salad",
        recipe_ingredients: [
          %{
            quantity: 2,
            measurement_unit: %{name: "pieces"},
            ingredient: %{name: "tomato"}
          },
          %{
            quantity: 0.5,
            measurement_unit: %{name: "cup"},
            ingredient: %{name: "olive oil"}
          }
        ],
        steps: [%{title: "Chop", description: "Chop everything"}],
        nutrients: %{
          "protein" => %{"name" => "Protein", "amount" => 5, "measurement_unit" => "g"}
        }
      },
      attrs
    )
  end

  describe "format_number/1" do
    test "handles integers, floats, whole floats, and nil" do
      assert Caption.format_number(5) == "5"
      assert Caption.format_number(5.0) == "5"
      assert Caption.format_number(5.678) == "5.68"
      assert Caption.format_number(nil) == ""
    end
  end

  describe "build/1" do
    test "matches the Facebook post: ingredients and nutrition per serving" do
      caption =
        recipe(%{
          id: 42,
          servings: 2,
          nutrients: %{
            "kcal" => %{"name" => "Energy", "amount" => 500, "measurement_unit" => "kcal"},
            "protein" => %{"name" => "Protein", "amount" => 5, "measurement_unit" => "g"},
            "zinc" => %{"name" => "Zinc", "amount" => 1, "measurement_unit" => "mg"}
          }
        })
        |> Caption.build()

      assert caption ==
               Mehungry.Social.RecipeCaption.build(
                 recipe(%{
                   id: 42,
                   servings: 2,
                   nutrients: %{
                     "kcal" => %{
                       "name" => "Energy",
                       "amount" => 500,
                       "measurement_unit" => "kcal"
                     },
                     "protein" => %{"name" => "Protein", "amount" => 5, "measurement_unit" => "g"},
                     "zinc" => %{"name" => "Zinc", "amount" => 1, "measurement_unit" => "mg"}
                   }
                 })
               )

      assert caption =~ "Greek Salad\nA fresh summer salad"
      assert caption =~ "Ingredients  (2 servings)"
      assert caption =~ "• 2 pieces  tomato"
      assert caption =~ "• 0.5 cup  olive oil"
      assert caption =~ "Nutrition per serving"
      # Totals are divided by servings; energy leads; minor nutrients are left out.
      assert caption =~ "• Energy: 250 kcal\n  • Protein: 2.5 g"
      refute caption =~ "Zinc"
      refute caption =~ "Chop everything"
      assert caption =~ "https://www.m3hungry.com/browse/42"
      assert String.ends_with?(caption, "#m3hungry #recipe")
    end

    test "integer nutrient amounts do not crash (legacy Float.to_string bug)" do
      caption =
        recipe(%{
          nutrients: %{
            "kcal" => %{"name" => "Energy", "amount" => 250, "measurement_unit" => "kcal"}
          }
        })
        |> Caption.build()

      assert caption =~ "Energy: 250 kcal"
    end

    test "drops the description first to stay within the limit, keeping nutrition" do
      caption = Caption.build(recipe(%{description: String.duplicate("very tasty ", 300)}))

      assert String.length(caption) <= @max_length
      refute caption =~ "very tasty"
      assert caption =~ "• 2 pieces  tomato"
      assert caption =~ "Protein: 5.0 g"
      assert String.ends_with?(caption, "#m3hungry #recipe")
    end

    test "cuts the ingredient list short when it alone exceeds the limit" do
      many =
        for i <- 1..200 do
          %{
            quantity: 1,
            measurement_unit: %{name: "cup"},
            ingredient: %{name: "ingredient number #{i}"}
          }
        end

      caption = Caption.build(recipe(%{recipe_ingredients: many}))

      assert String.length(caption) <= @max_length
      assert caption =~ "ingredient number 1\n"
      assert caption =~ "…"
      assert caption =~ "Protein: 5.0 g"
      assert String.ends_with?(caption, "#m3hungry #recipe")
    end

    test "credits the creator, and the credit survives trimming" do
      long = String.duplicate("word ", 1000)

      caption =
        Caption.build(recipe(%{id: 42, description: long, user: %{id: 1, name: "Maria"}}))

      assert String.length(caption) <= @max_length
      assert caption =~ "Recipe by Maria\n🔗  https://www.m3hungry.com/browse/42"
    end

    test "an imported recipe carries its source, link and licence" do
      caption =
        Caption.build(
          recipe(%{
            id: 42,
            author: "UniTools — theunitools.com",
            original_url: "https://theunitools.com/r/1",
            license: "CC BY-SA 4.0"
          })
        )

      assert caption =~ "Source: UniTools — theunitools.com · Licensed under CC BY-SA 4.0"
      assert caption =~ "https://theunitools.com/r/1"
    end

    test "tolerates missing optional fields" do
      caption =
        Caption.build(%{
          title: "Bare",
          description: nil,
          recipe_ingredients: [],
          steps: nil,
          nutrients: nil
        })

      assert caption == "🍽️  Bare\n\n#m3hungry #recipe"
    end
  end
end
