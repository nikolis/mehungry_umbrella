defmodule Mehungry.History.RecipeUserMealTest do
  use ExUnit.Case, async: true

  alias Mehungry.History.RecipeUserMeal

  @base %{recipe_id: 1, cooking_portions: 1}

  test "portions eaten may be fractional (half a portion)" do
    cs = RecipeUserMeal.changeset(%RecipeUserMeal{}, Map.put(@base, :consume_portions, "0.5"))
    assert cs.valid?
    assert Ecto.Changeset.get_change(cs, :consume_portions) == 0.5
  end

  test "portions can't be negative" do
    cs = RecipeUserMeal.changeset(%RecipeUserMeal{}, Map.put(@base, :consume_portions, -1))
    refute cs.valid?
    assert cs.errors[:consume_portions]
  end

  test "normalize_portions/1 keeps whole numbers whole" do
    assert RecipeUserMeal.normalize_portions(2.0) === 2
    assert RecipeUserMeal.normalize_portions(0.5) === 0.5
    assert RecipeUserMeal.normalize_portions(3) === 3
    assert RecipeUserMeal.normalize_portions(nil) == nil
  end
end
