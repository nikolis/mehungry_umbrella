defmodule Mehungry.Food.ReferenceDishWarningsTest do
  @moduledoc "The ingredient warnings shown when reviewing and editing a reference dish."
  use ExUnit.Case, async: true

  alias Mehungry.Food.{
    Ingredient,
    IngredientPortion,
    MeasurementUnit,
    Recipe,
    RecipeIngredient,
    ReferenceDishWarnings
  }

  @gram %MeasurementUnit{id: 1, name: "gram"}

  defp line(id, name, quantity, opts \\ []) do
    portion = opts[:portion]
    unit = Keyword.get(opts, :unit, if(portion, do: nil, else: @gram))

    %RecipeIngredient{
      id: id,
      quantity: quantity,
      ingredient: %Ingredient{name: name},
      measurement_unit: unit,
      measurement_unit_id: unit && unit.id,
      ingredient_portion: portion,
      ingredient_portion_id: portion && portion.id
    }
  end

  defp recipe(lines, kcal \\ 2000, servings \\ 4) do
    %Recipe{
      servings: servings,
      nutrients: %{
        "Energy" => %{"name" => "Energy", "amount" => kcal, "measurement_unit" => "kilocalorie"}
      },
      recipe_ingredients: lines
    }
  end

  test "a clean recipe has no warnings" do
    w =
      ReferenceDishWarnings.for_recipe(
        recipe([line(1, "Olive oil", 50)]),
        "unknown-dish",
        ["50 ml ελαιόλαδο"]
      )

    assert w == %{recipe: [], lines: %{}}
    assert ReferenceDishWarnings.count(w) == 0
  end

  test "a line with neither unit nor portion is counted as grams" do
    w =
      ReferenceDishWarnings.for_recipe(
        recipe([line(1, "Onions, raw", 2.0, unit: nil)]),
        "x",
        []
      )

    assert [msg] = w.lines[1]
    assert msg =~ "counted as 2.0 g"
  end

  test "a prepared dish and a cooked food for a raw reference are flagged" do
    w =
      ReferenceDishWarnings.for_recipe(
        recipe([
          line(1, "Fast foods, chicken fillet sandwich, plain with pickles", 800),
          line(2, "Beans, from dried, NS as to type, no added fat", 500)
        ]),
        "x",
        ["500 gr φασόλια (μέτρια ξερά)"]
      )

    assert [prepared] = w.lines[1]
    assert prepared =~ "prepared dish"
    assert [cooked] = w.lines[2]
    assert cooked =~ "cooked food"
  end

  test "a cooked food is fine when the reference is cooked too" do
    w =
      ReferenceDishWarnings.for_recipe(
        recipe([line(1, "Lentils, mature seeds, cooked, boiled, with salt", 250)]),
        "x",
        ["250 gr φακές βρασμένες"]
      )

    assert w.lines == %{}
  end

  test "kcal per serving outside the range is flagged" do
    w = ReferenceDishWarnings.for_recipe(recipe([], 10_425, 8), "x", [])
    assert [msg] = w.recipe
    assert msg =~ "1303 kcal per serving"
  end

  test "an audit note shows while its line is unchanged" do
    key = "sardeles-sti-schara-me-gkremolata"
    assert key in ReferenceDishWarnings.audited_dish_keys()

    w = ReferenceDishWarnings.for_recipe(recipe([line(1, "Sardine sandwich", 500)]), key, [])
    assert [msg] = w.lines[1]
    assert msg =~ "fresh sardines"

    fixed =
      ReferenceDishWarnings.for_recipe(recipe([line(1, "Fish, sardine, raw", 500)]), key, [])

    assert fixed.lines == %{}
  end

  test "an audit note on an amount disappears once the amount changes" do
    key = "soutzoukakia-smyrneika"
    eggs = "Eggs, Grade A, Large, egg whole"

    wrong = ReferenceDishWarnings.for_recipe(recipe([line(1, eggs, 2)]), key, [])
    assert [msg] = wrong.lines[1]
    assert msg =~ "2 eggs"

    fixed = ReferenceDishWarnings.for_recipe(recipe([line(1, eggs, 100)]), key, [])
    assert fixed.lines == %{}
  end

  test "line_grams reads grams, portions and unit-less lines" do
    portion = %IngredientPortion{id: 9, gram_weight: 110.0, amount: 1.0}

    assert ReferenceDishWarnings.line_grams(line(1, "x", 150)) == 150
    assert ReferenceDishWarnings.line_grams(line(1, "x", 2, portion: portion)) == 220.0
    assert ReferenceDishWarnings.line_grams(line(1, "x", 2, unit: nil)) == 2
  end
end
