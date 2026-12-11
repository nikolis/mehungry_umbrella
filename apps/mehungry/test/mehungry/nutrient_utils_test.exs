defmodule Mehungry.NutrientUtilsTest do
  use ExUnit.Case, async: true

  alias Mehungry.NutrientUtils, as: Nu

  describe "to_grams/2" do
    test "keeps grams unchanged" do
      assert {:ok, 20.0} = Nu.to_grams(20, "g")
      assert {:ok, 20.0} = Nu.to_grams(20, "grams")
    end

    test "converts milligrams to grams" do
      assert {:ok, grams} = Nu.to_grams(500, "mg")
      assert_in_delta grams, 0.5, 1.0e-9
    end

    test "converts micrograms to grams (µg / mcg / ug)" do
      for unit <- ["µg", "mcg", "ug"] do
        assert {:ok, grams} = Nu.to_grams(900, unit)
        assert_in_delta grams, 0.0009, 1.0e-9
      end
    end

    test "is case- and whitespace-insensitive on the unit" do
      assert {:ok, 1.0} = Nu.to_grams(1000, " MG ")
    end

    test "returns :error for non-mass units" do
      assert :error = Nu.to_grams(200, "kcal")
      assert :error = Nu.to_grams(300, "IU")
    end

    test "returns :error for a missing or non-string unit" do
      assert :error = Nu.to_grams(5, nil)
      assert :error = Nu.to_grams(5, "")
    end

    test "returns :error when amount is not a number" do
      assert :error = Nu.to_grams(nil, "g")
    end
  end

  describe "macronutrient?/1" do
    test "classifies macronutrients (incl. fat subtypes) as true" do
      for label <- [
            "Protein",
            "Carbohydrates",
            "Total Fat",
            "Saturated Fat",
            "Total Sugars",
            "Added Sugars",
            "Fiber"
          ] do
        assert Nu.macronutrient?(label), "expected #{label} to be a macronutrient"
      end
    end

    test "classifies vitamins and minerals as micronutrients (false)" do
      for label <- ["Sodium", "Calcium", "Iron", "Potassium", "Vitamin C", "Cholesterol"] do
        refute Nu.macronutrient?(label), "expected #{label} to be a micronutrient"
      end
    end

    test "is case-insensitive" do
      assert Nu.macronutrient?("total fat")
    end

    test "returns false for non-binary input" do
      refute Nu.macronutrient?(nil)
    end
  end

  describe "consumed_fraction/1" do
    test "scales by consume_portions / servings" do
      assert Nu.consumed_fraction(%{consume_portions: 1, servings: 4}) == 0.25
      assert Nu.consumed_fraction(%{consume_portions: 3, servings: 2}) == 1.5
    end

    test "reads servings from a nested recipe when not hoisted" do
      rum = %{consume_portions: 2, recipe: %{servings: 4}}
      assert Nu.consumed_fraction(rum) == 0.5
    end

    test "falls back to 1.0 when servings or portions are missing or non-positive" do
      assert Nu.consumed_fraction(%{consume_portions: 2}) == 1.0
      assert Nu.consumed_fraction(%{servings: 4}) == 1.0
      assert Nu.consumed_fraction(%{consume_portions: 2, servings: 0}) == 1.0
      assert Nu.consumed_fraction(%{consume_portions: nil, servings: 4}) == 1.0
    end
  end

  describe "scale_nutrient_map/2" do
    test "scales top-level and nested children amounts, leaving other fields intact" do
      nutrients = %{
        "Total Fat" => %{
          "name" => "Total Fat",
          "amount" => 10.0,
          "measurement_unit" => "g",
          "children" => [
            %{"name" => "Saturated Fat", "amount" => 4.0, "measurement_unit" => "g"}
          ]
        }
      }

      scaled = Nu.scale_nutrient_map(nutrients, 0.25)

      fat = scaled["Total Fat"]
      assert fat["amount"] == 2.5
      assert fat["measurement_unit"] == "g"
      assert [%{"amount" => child_amount, "name" => "Saturated Fat"}] = fat["children"]
      assert child_amount == 1.0
    end

    test "leaves entries without a numeric amount untouched" do
      nutrients = %{"Water" => %{"name" => "Water", "measurement_unit" => "g"}}
      assert Nu.scale_nutrient_map(nutrients, 0.5) == nutrients
    end
  end

  describe "summarize_meals_nutrients/1 with portions" do
    test "aggregates recipe nutrients scaled to the consumed portions" do
      meal = %{
        recipe_user_meals: [
          %{
            consume_portions: 1,
            servings: 4,
            recipe_nutrients: %{
              "Protein" => %{"name" => "Protein", "amount" => 40.0, "measurement_unit" => "g"}
            }
          }
        ],
        ingredient_user_meals: []
      }

      summary = Nu.summarize_meals_nutrients([meal])

      assert %{"Protein" => %{"amount" => amount}} = summary
      assert_in_delta amount, 10.0, 1.0e-9
    end

    test "merges the same nutrient across recipes and ingredient meals" do
      meals = [
        %{
          recipe_user_meals: [
            %{
              consume_portions: 2,
              servings: 2,
              recipe_nutrients: %{
                "Protein" => %{"name" => "Protein", "amount" => 10.0, "measurement_unit" => "g"}
              }
            }
          ],
          ingredient_user_meals: [
            %{
              # Logged ingredients now carry the same structured, pre-scaled
              # nutrient tree a recipe does (see scaled_ingredient_nutrient_tree/2).
              recipe: %{
                nutrients: %{
                  "Protein" => %{"name" => "Protein", "amount" => 5.0, "measurement_unit" => "g"}
                }
              }
            }
          ]
        }
      ]

      assert %{"Protein" => %{"amount" => amount}} = Nu.summarize_meals_nutrients(meals)
      assert_in_delta amount, 15.0, 1.0e-9
    end

    test "normalizes divergent source names from different meals into one canonical bucket" do
      meal = %{
        recipe_user_meals: [
          %{
            consume_portions: 1,
            servings: 1,
            recipe_nutrients: %{
              "Total lipid (fat)" => %{
                "name" => "Total lipid (fat)",
                "amount" => 8.0,
                "measurement_unit" => "g"
              }
            }
          },
          %{
            consume_portions: 1,
            servings: 1,
            recipe_nutrients: %{
              "Fat" => %{"name" => "Fat", "amount" => 2.0, "measurement_unit" => "g"}
            }
          }
        ],
        ingredient_user_meals: []
      }

      summary = Nu.summarize_meals_nutrients([meal])
      assert %{"Total Fat" => %{"amount" => amount}} = summary
      assert_in_delta amount, 10.0, 1.0e-9
    end

    test "returns an empty map for empty meals" do
      assert Nu.summarize_meals_nutrients([]) == %{}
    end

    test "preserves the individual fatty-acid breakdown when merging fat trees across meals" do
      fat_tree = fn poly, epa ->
        %{
          "Total Fat" => %{
            "name" => "Total Fat",
            "amount" => 20.0,
            "measurement_unit" => "g",
            "children" => [
              %{
                "name" => "Polyunsaturated Fat",
                "amount" => poly,
                "measurement_unit" => "g",
                "children" => [
                  %{"name" => "PUFA 20:5 n-3 (EPA)", "amount" => epa, "measurement_unit" => "g"}
                ]
              }
            ]
          }
        }
      end

      meals =
        for {poly, epa} <- [{5.0, 1.0}, {3.0, 0.5}] do
          %{
            recipe_user_meals: [
              %{consume_portions: 1, servings: 1, recipe_nutrients: fat_tree.(poly, epa)}
            ],
            ingredient_user_meals: []
          }
        end

      summary = Nu.summarize_meals_nutrients(meals)

      total_fat = summary["Total Fat"]
      assert_in_delta total_fat["amount"], 40.0, 1.0e-9

      [poly] = total_fat["children"]
      assert poly["name"] == "Polyunsaturated Fat"
      assert_in_delta poly["amount"], 8.0, 1.0e-9

      # The individual n-3 acid survives the merge (summed) rather than being
      # collapsed away — so Omega-3 stays visible in the daily summary.
      [epa] = poly["children"]
      assert epa["name"] == "PUFA 20:5 n-3 (EPA)"
      assert_in_delta epa["amount"], 1.5, 1.0e-9
    end
  end

  describe "normalize_nutrient_name/1" do
    test "maps known synonyms to their canonical form" do
      assert Nu.normalize_nutrient_name("Total lipid (fat)") == "Total Fat"
      assert Nu.normalize_nutrient_name("carbohydrate (by difference)") == "Carbohydrates"
      assert Nu.normalize_nutrient_name("Energy (Atwater Specific Factors)") == "Energy"
      assert Nu.normalize_nutrient_name("ascorbic acid") == "Vitamin C"
      assert Nu.normalize_nutrient_name("thiamin") == "Vitamin B1 (Thiamin)"
    end

    test "maps trans-fat variants to Trans Fat" do
      assert Nu.normalize_nutrient_name("Fatty acids, total trans") == "Trans Fat"
      assert Nu.normalize_nutrient_name("trans fat") == "Trans Fat"
      assert Nu.normalize_nutrient_name("Total trans fatty acids") == "Trans Fat"
    end

    test "resolves single-letter mineral symbols via fuzzy fallback" do
      assert Nu.normalize_nutrient_name("na") == "Sodium"
      assert Nu.normalize_nutrient_name("fe") == "Iron"
      assert Nu.normalize_nutrient_name("se") == "Selenium"
    end

    test "capitalizes unknown names as a last resort" do
      assert Nu.normalize_nutrient_name("some mystery nutrient") == "Some Mystery Nutrient"
    end

    test "returns Unknown for non-binary input" do
      assert Nu.normalize_nutrient_name(nil) == "Unknown"
      assert Nu.normalize_nutrient_name(123) == "Unknown"
    end
  end

  describe "merge_nutrients_with_normalization/1" do
    test "sums amounts of synonym-named nutrients and merges children" do
      list = [
        %{
          "Total lipid (fat)" => %{
            "name" => "Total lipid (fat)",
            "amount" => 10.0,
            "measurement_unit" => "g",
            "children" => [
              %{"name" => "Saturated Fat", "amount" => 3.0, "measurement_unit" => "g"}
            ]
          }
        },
        %{
          "Fat" => %{
            "name" => "Fat",
            "amount" => 5.0,
            "measurement_unit" => "g",
            "children" => [
              %{"name" => "Saturated Fat", "amount" => 2.0, "measurement_unit" => "g"}
            ]
          }
        }
      ]

      merged = Nu.merge_nutrients_with_normalization(list)

      assert %{"Total Fat" => fat} = merged
      assert fat["amount"] == 15.0
      assert [%{"name" => "Saturated Fat", "amount" => 5.0}] = fat["children"]
    end
  end

  describe "macro_bucket/1" do
    test "classifies clean and messy labels into the five buckets" do
      assert Nu.macro_bucket("Protein") == :protein
      assert Nu.macro_bucket("Total lipid (fat)") == :fat
      assert Nu.macro_bucket("Carbohydrate, By Difference") == :carbs
      assert Nu.macro_bucket("Fiber, Total Dietary") == :fiber
      assert Nu.macro_bucket("Total Sugars") == :sugars
    end

    test "excludes fat/sugar subtypes and added sugars" do
      assert Nu.macro_bucket("Added Sugars") == nil
      assert Nu.macro_bucket("Cholesterol") == nil
    end

    test "returns nil for blank or non-binary input" do
      assert Nu.macro_bucket("") == nil
      assert Nu.macro_bucket(nil) == nil
    end
  end

  describe "macro_totals/1" do
    test "keeps the largest-amount label per bucket" do
      nutrients = %{
        "Carbohydrates" => %{"name" => "Carbohydrates", "amount" => 40.0},
        "Carbohydrate, By Difference" => %{
          "name" => "Carbohydrate, By Difference",
          "amount" => 0.0
        },
        "Protein" => %{"name" => "Protein", "amount" => 12.0}
      }

      totals = Nu.macro_totals(nutrients)

      assert totals[:carbs]["amount"] == 40.0
      assert totals[:protein]["amount"] == 12.0
    end
  end

  describe "macro_summary/1" do
    test "extracts fiber and sugars even when nested under Total Carbohydrates" do
      # Mirrors the real hierarchy (NutrientHierarchyBuilder): Fiber lives two
      # levels under Total Carbs (via Complex Carbs) and Total Sugars one level
      # under — neither is a top-level key, so the headline macros must walk the
      # tree to find them (regression: they used to report 0 g).
      tree = %{
        "Protein" => %{"name" => "Protein", "amount" => 2.0, "measurement_unit" => "g"},
        "Total Fat" => %{"name" => "Total Fat", "amount" => 15.0, "measurement_unit" => "g"},
        "Total Carbohydrates" => %{
          "name" => "Total Carbohydrates",
          "amount" => 9.0,
          "measurement_unit" => "g",
          "children" => [
            %{
              "name" => "Complex Carbohydrates",
              "amount" => 6.7,
              "measurement_unit" => "g",
              "children" => [
                %{"name" => "Fiber", "amount" => 6.7, "measurement_unit" => "g", "children" => []}
              ]
            },
            %{"name" => "Total Sugars", "amount" => 1.2, "measurement_unit" => "g", "children" => []}
          ]
        }
      }

      summary = Nu.macro_summary(tree)

      assert summary.fiber_g == 6.7
      assert summary.sugars_g == 1.2
      assert summary.carbs_g == 9.0
      assert summary.fat_g == 15.0
      assert summary.protein_g == 2.0
    end
  end

  describe "nutrition_series_summary/1" do
    test "adds the fat subtypes nested under Total Fat to the macro summary" do
      tree = %{
        "Energy" => %{"name" => "Energy", "amount" => 2000.0, "measurement_unit" => "kcal"},
        "Protein" => %{"name" => "Protein", "amount" => 90.0, "measurement_unit" => "g"},
        "Total Fat" => %{
          "name" => "Total Fat",
          "amount" => 70.0,
          "measurement_unit" => "g",
          "children" => [
            %{"name" => "Polyunsaturated Fat", "amount" => 12.0, "measurement_unit" => "g"},
            %{"name" => "Fatty acids, total monounsaturated", "amount" => 25.0, "measurement_unit" => "g"},
            %{"name" => "Fatty acids, total trans", "amount" => 0.4, "measurement_unit" => "g"}
          ]
        }
      }

      summary = Nu.nutrition_series_summary(tree)

      assert summary.energy_kcal == 2000
      assert summary.protein_g == 90.0
      assert summary.total_fat_g == 70.0
      assert summary.polyunsaturated_fat_g == 12.0
      assert summary.monounsaturated_fat_g == 25.0
      assert summary.trans_fat_g == 0.4
    end

    test "every series key is present and 0 when the nutrient is absent" do
      summary = Nu.nutrition_series_summary(%{})

      assert Map.keys(summary) |> Enum.sort() ==
               [
                 :carbs_g,
                 :energy_kcal,
                 :fiber_g,
                 :monounsaturated_fat_g,
                 :polyunsaturated_fat_g,
                 :protein_g,
                 :sugars_g,
                 :total_fat_g,
                 :trans_fat_g
               ]

      assert summary.energy_kcal == 0
      assert summary.polyunsaturated_fat_g == 0.0
      assert summary.trans_fat_g == 0.0
    end
  end

  describe "sort_nutrients_for_display/1" do
    test "orders by display priority, then alphabetically" do
      map = %{
        "Iron" => %{},
        "Energy" => %{},
        "Protein" => %{},
        "Zebra Nutrient" => %{}
      }

      names = Nu.sort_nutrients_for_display(map) |> Enum.map(fn {name, _} -> name end)
      assert names == ["Energy", "Protein", "Iron", "Zebra Nutrient"]
    end
  end

  describe "macro_buckets/0" do
    test "lists the five headline buckets in display order" do
      assert Nu.macro_buckets() == [:protein, :fat, :carbs, :sugars, :fiber]
    end
  end

  describe "per_100g_to_tree/2" do
    test "scales canonical map per-100g nutrients by grams/100" do
      per_100g = %{
        "Energy" => %{"unit" => "kcal", "amount" => 250},
        "Protein" => %{"unit" => "g", "amount" => 12}
      }

      tree = Nu.per_100g_to_tree(per_100g, 250)

      assert %{"name" => "Energy", "measurement_unit" => "kcal", "amount" => 625.0} =
               tree["Energy"]

      assert %{"amount" => 30.0} = tree["Protein"]
    end

    test "accepts the list form the client sends" do
      list = [
        %{"name" => "Energy", "unit" => "kcal", "amount" => 100},
        %{"name" => "Protein", "unit" => "g", "amount" => 10}
      ]

      tree = Nu.per_100g_to_tree(list, 300)

      assert %{"amount" => 300.0} = tree["Energy"]
      assert %{"amount" => 30.0} = tree["Protein"]
    end

    test "drops entries with a non-numeric amount or blank name" do
      per_100g = %{
        "Energy" => %{"unit" => "kcal", "amount" => 100},
        "Bad" => %{"unit" => "g", "amount" => nil},
        "" => %{"unit" => "g", "amount" => 5}
      }

      tree = Nu.per_100g_to_tree(per_100g, 100)

      assert Map.keys(tree) == ["Energy"]
    end

    test "returns an empty map for empty/invalid input" do
      assert Nu.per_100g_to_tree(%{}, 100) == %{}
      assert Nu.per_100g_to_tree(nil, 100) == %{}
      assert Nu.per_100g_to_tree(%{"Energy" => %{"amount" => 1}}, nil) == %{}
    end
  end

  describe "scale_tree/2 (9-E)" do
    test "divides every amount, children included" do
      tree = %{
        "Carbohydrates" => %{
          "amount" => 14.0,
          "children" => [%{"name" => "Sugars", "amount" => 7.0, "children" => []}]
        },
        "Energy" => %{"amount" => 140.0}
      }

      scaled = Mehungry.NutrientUtils.scale_tree(tree, 7)
      assert scaled["Energy"]["amount"] == 20.0
      assert scaled["Carbohydrates"]["amount"] == 2.0
      assert [%{"amount" => 1.0}] = scaled["Carbohydrates"]["children"]
    end
  end

end
