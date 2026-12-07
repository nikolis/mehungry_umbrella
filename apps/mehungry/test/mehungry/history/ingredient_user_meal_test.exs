defmodule Mehungry.History.IngredientUserMealTest do
  use ExUnit.Case, async: true

  alias Mehungry.History.IngredientUserMeal

  test "put_unit_selection/2 sets the real unit fields from the signed selection" do
    row = %IngredientUserMeal{measurement_unit_id: nil, ingredient_portion_id: 7}

    cs = IngredientUserMeal.put_unit_selection(Ecto.Changeset.change(row), 3)
    assert Ecto.Changeset.get_field(cs, :measurement_unit_id) == 3
    assert Ecto.Changeset.get_field(cs, :ingredient_portion_id) == nil

    cs = IngredientUserMeal.put_unit_selection(Ecto.Changeset.change(row), -12)
    assert Ecto.Changeset.get_field(cs, :ingredient_portion_id) == 12
    assert Ecto.Changeset.get_field(cs, :measurement_unit_id) == nil
  end
end
