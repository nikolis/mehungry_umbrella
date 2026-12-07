defmodule Mehungry.Social.Instagram.CaptionTest do
  use ExUnit.Case, async: true

  alias Mehungry.Social.Instagram.Caption
  alias Mehungry.Social.RecipeCaption

  @max_length 2200

  defp nutrients(overrides \\ %{}) do
    Map.merge(
      %{
        "Energy" => %{"name" => "Energy", "amount" => 500, "measurement_unit" => "kcal"},
        "Protein" => %{"name" => "Protein", "amount" => 5, "measurement_unit" => "g"},
        "Zinc" => %{"name" => "Zinc", "amount" => 1, "measurement_unit" => "mg"}
      },
      overrides
    )
  end

  defp recipe(attrs \\ %{}) do
    Map.merge(
      %{
        title: "Greek Salad",
        description: "A fresh summer salad",
        servings: 2,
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
        steps: [%{title: "Chop", description: "Chop  everything\nand toss."}],
        nutrients: nutrients()
      },
      attrs
    )
  end

  defp tags(titles), do: Enum.map(titles, &%{hashtag: %{title: &1}})

  describe "format_number/1" do
    test "handles integers, floats, whole floats, and nil" do
      assert Caption.format_number(5) == "5"
      assert Caption.format_number(5.0) == "5"
      assert Caption.format_number(5.678) == "5.68"
      assert Caption.format_number(nil) == ""
    end
  end

  describe "build/1 (Instagram)" do
    test "the whole recipe: hook, ingredients, method, nutrition, save prompt, hashtags" do
      caption =
        recipe(%{
          id: 42,
          preperation_time_lower_limit: 5,
          cooking_time_lower_limit: 15,
          recipe_hashtags: tags(["greek salad", "vegan", "vegetarian", "dairy-free"])
        })
        |> Caption.build()

      assert caption ==
               """
               Greek Salad · Vegan · 20 min
               250 kcal per serving

               A fresh summer salad

               🛒 Ingredients (2 servings)
               • 2 pieces tomato
               • 0.5 cup olive oil

               👩‍🍳 Method
               1. Chop everything and toss.

               📊 Per serving: 250 kcal · 2.5 g protein

               Save this for later 📌
               Want a week of meals like this? Plan it at m3hungry.com.
               #vegan #vegetarian #dairyfree #greeksalad #m3hungry\
               """

      # A caption link cannot be clicked on Instagram: none is printed.
      refute caption =~ "https://"
      refute caption =~ "Zinc"
    end

    test "prints only the claims the numbers earn" do
      earned =
        recipe(%{
          nutrient_coverage: 0.9,
          nutrients:
            nutrients(%{
              "Protein" => %{"name" => "Protein", "amount" => 40, "measurement_unit" => "g"}
            })
        })

      assert Caption.build(earned) =~ "Greek Salad · High in protein\n250 kcal per serving"

      # Same numbers, but too little of the recipe has nutrient data to trust them.
      refute Caption.build(%{earned | nutrient_coverage: 0.4}) =~ "High in protein"
      # 5 g protein in 500 kcal is nowhere near 20% of the energy.
      refute Caption.build(recipe(%{nutrient_coverage: 0.9})) =~ "High in protein"
    end

    test "no per-serving numbers when the servings count is unknown" do
      caption = Caption.build(recipe(%{servings: nil}))

      refute caption =~ "kcal"
      assert caption =~ "🛒 Ingredients\n• 2 pieces tomato"
    end

    test "never more than five hashtags, and those in the description are taken out" do
      caption =
        recipe(%{
          description: "A #vegan classic. #summer #salad",
          recipe_hashtags: tags(~w(one two three four five six high-protein))
        })
        |> Caption.build()

      assert caption =~ "A vegan classic."
      assert String.ends_with?(caption, "#highprotein #one #two #three #m3hungry")
      assert caption |> String.graphemes() |> Enum.count(&(&1 == "#")) == 5
    end

    test "a Greek post uses Greek labels" do
      caption = Caption.build(recipe(%{id: 1, language_name: "Gr"}))

      assert caption =~ "250 kcal ανά μερίδα"
      assert caption =~ "🛒 Υλικά (2 μερίδες)"
      assert caption =~ "👩‍🍳 Εκτέλεση"
      assert caption =~ "📊 Ανά μερίδα: 250 kcal · 2.5 g πρωτεΐνη"

      assert Caption.build(recipe(%{id: 1}), language: "el") == caption
    end

    test "integer nutrient amounts do not crash (legacy Float.to_string bug)" do
      assert Caption.build(recipe()) =~ "Per serving: 250 kcal"
    end

    test "drops the description first to stay within the limit, keeping the method" do
      caption = Caption.build(recipe(%{description: String.duplicate("very tasty ", 300)}))

      assert String.length(caption) <= @max_length
      refute caption =~ "very tasty"
      assert caption =~ "• 2 pieces tomato"
      assert caption =~ "1. Chop everything and toss."
      assert caption =~ "2.5 g protein"
      assert String.ends_with?(caption, "#m3hungry")
    end

    test "then replaces a method that does not fit with a pointer to the site" do
      steps = for i <- 1..40, do: %{description: "Step #{i} " <> String.duplicate("stir ", 20)}
      caption = Caption.build(recipe(%{steps: steps}))

      assert String.length(caption) <= @max_length
      refute caption =~ "stir"
      assert caption =~ "Full method at m3hungry.com"
      assert caption =~ "• 0.5 cup olive oil"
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
      assert caption =~ "2.5 g protein"
      assert String.ends_with?(caption, "#m3hungry")
    end

    test "credits the creator, and the credit survives trimming" do
      long = String.duplicate("word ", 1000)

      caption =
        Caption.build(recipe(%{id: 42, description: long, user: %{id: 1, name: "Maria"}}))

      assert String.length(caption) <= @max_length
      assert caption =~ "Recipe by Maria\n#m3hungry"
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

      assert caption ==
               "Bare\n\nSave this for later 📌\n" <>
                 "Got your own recipe? Add it at m3hungry.com and get its nutrition calculated.\n" <>
                 "#m3hungry"
    end
  end

  describe "without the brand (`brand: false`, TikTok)" do
    test "nothing that promotes m3hungry: no invitation, no brand hashtag, no link" do
      caption =
        RecipeCaption.build(
          recipe(%{
            id: 42,
            user: %{id: 1, name: "Maria"},
            recipe_hashtags: tags(~w(vegan summer))
          }),
          network: :tiktok,
          brand: false,
          max_length: @max_length
        )

      refute caption =~ "m3hungry"
      refute caption =~ "http"
      assert caption =~ "Greek Salad"
      assert caption =~ "Chop everything and toss."
      assert caption =~ "#vegan #summer"
      # The branded form of the same caption does carry them.
      assert RecipeCaption.build(recipe(%{id: 42}), network: :tiktok) =~ "#m3hungry"
    end

    test "all five hashtags are the recipe's own" do
      caption =
        RecipeCaption.build(recipe(%{recipe_hashtags: tags(~w(one two three four five six))}),
          network: :tiktok,
          brand: false
        )

      assert caption =~ "#one #two #three #four #five"
      refute caption =~ "#six"
    end

    test "a method too long to fit is dropped, not replaced by a pointer to the site" do
      long = recipe(%{steps: [%{title: "Cook", description: String.duplicate("stir ", 600)}]})

      caption = RecipeCaption.build(long, network: :tiktok, brand: false, max_length: @max_length)

      assert String.length(caption) <= @max_length
      refute caption =~ "m3hungry"
      refute caption =~ "stir stir"
      assert caption =~ "tomato"
    end
  end

  describe "RecipeCaption.build/2 (Facebook)" do
    test "no method and no link; it points to the first comment; two hashtags" do
      caption =
        recipe(%{id: 42, recipe_hashtags: tags(["greek salad", "summer"])})
        |> RecipeCaption.build()

      refute caption =~ "Method\n"
      refute caption =~ "Chop everything"
      refute caption =~ "Save this"
      refute caption =~ "https://"

      assert caption =~ "Full method in the first comment 👇"
      assert String.ends_with?(caption, "#greeksalad #m3hungry")
    end

    test "a Greek post points to the first comment in Greek" do
      caption = RecipeCaption.build(recipe(%{id: 42}), language: "Gr")

      assert caption =~ "Όλη η συνταγή στο πρώτο σχόλιο 👇"
    end

    test "a recipe with no address points nowhere" do
      refute RecipeCaption.build(recipe(%{id: nil})) =~ "first comment"
    end
  end

  describe "RecipeCaption.link_comment/2" do
    test "a short line and the tagged, locale-prefixed link" do
      assert RecipeCaption.link_comment(recipe(%{id: 42})) ==
               "Full recipe and nutrition 👉 https://www.m3hungry.com/en/browse/42" <>
                 "?utm_source=facebook&utm_medium=social&utm_campaign=recipe"
    end

    test "a Greek post links to the Greek page" do
      assert RecipeCaption.link_comment(recipe(%{id: 42}), language: "Gr") =~
               "Όλη η συνταγή και η διατροφική της αξία 👉 https://www.m3hungry.com/el/browse/42?utm_source=facebook"
    end

    test "no address, no comment" do
      assert RecipeCaption.link_comment(recipe(%{id: nil})) == nil
    end
  end
end
