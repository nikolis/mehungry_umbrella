defmodule Mehungry.Food.UnitPickerTest do
  use Mehungry.DataCase, async: true

  alias Mehungry.Food
  alias Mehungry.Food.IngredientPortion
  alias Mehungry.FoodFixtures

  defp portion(ingredient, description, grams) do
    Repo.insert!(%IngredientPortion{
      ingredient_id: ingredient.id,
      description: description,
      gram_weight: grams / 1
    })
  end

  setup do
    FoodFixtures.measurement_unit_fixture(%{name: "gram"})
    %{ingredient: FoodFixtures.ingredient_fixture()}
  end

  test "starts on the medium portion and hides 'Quantity not specified'", %{
    ingredient: ingredient
  } do
    portion(ingredient, "small", 150)
    medium = portion(ingredient, "medium", 200)
    unspecified = portion(ingredient, "Quantity not specified", 200)

    picker = Food.unit_picker(ingredient.id, "en")

    assert picker.default == -medium.id
    refute picker.default_grams?
    refute Enum.any?(picker.options, &(&1.unit_selection == -unspecified.id))
    assert Enum.any?(picker.options, &(&1.label == "gram"))
  end

  test "keeps 'Quantity not specified' when it is the current choice", %{
    ingredient: ingredient
  } do
    unspecified = portion(ingredient, "Quantity not specified", 200)

    picker = Food.unit_picker(ingredient.id, "en", -unspecified.id)

    assert Enum.any?(picker.options, &(&1.unit_selection == -unspecified.id))
  end

  test "another size or count portion when there is no medium", %{ingredient: ingredient} do
    portion(ingredient, "cup", 125)
    slice = portion(ingredient, "slice", 25)

    assert Food.unit_picker(ingredient.id, "en").default == -slice.id
  end

  test "a size word followed by a note still counts", %{ingredient: ingredient} do
    portion(ingredient, "cup, sliced", 150)
    medium = portion(ingredient, ~s|medium (7" to 7-7/8" long)|, 118)

    assert Food.unit_picker(ingredient.id, "en").default == -medium.id
  end

  test "a portion named after the food comes first" do
    banana = FoodFixtures.ingredient_fixture(%{name: "Bananas, raw"})
    portion(banana, "medium", 118)
    one = portion(banana, "1 banana", 126)

    assert Food.unit_picker(banana.id, "en").default == -one.id
  end

  test "grams when there is no natural portion", %{ingredient: ingredient} do
    portion(ingredient, "cup", 125)

    picker = Food.unit_picker(ingredient.id, "en")

    assert picker.default_grams?
    gram = Enum.find(picker.options, &(&1.label == "gram"))
    assert picker.default == gram.unit_selection
  end

  test "plural food names find their one-item portion (tomatoes, cherries, peaches)" do
    for {name, portion_name} <- [
          {"Tomatoes, red, raw", "1 tomato"},
          {"Cherries, sweet, raw", "1 cherry"},
          {"Peaches, yellow, raw", "1 peach"}
        ] do
      food =
        FoodFixtures.ingredient_fixture(%{name: "#{name} #{System.unique_integer([:positive])}"})

      portion(food, "large", 200)
      one = portion(food, portion_name, 120)

      assert Food.unit_picker(food.id, "en").default == -one.id, name
    end
  end

  test "unit_pickers/2 gives each ingredient the same picker as unit_picker/3", %{
    ingredient: ingredient
  } do
    portion(ingredient, "medium", 200)
    portion(ingredient, "Quantity not specified", 200)
    banana = FoodFixtures.ingredient_fixture(%{name: "Bananas, raw"})
    portion(banana, "1 banana", 126)

    batch = Food.unit_pickers([ingredient.id, banana.id], "en")

    for id <- [ingredient.id, banana.id] do
      assert batch[id] == Food.unit_picker(id, "en")
    end
  end
end
