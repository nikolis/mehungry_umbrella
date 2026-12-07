defmodule Mehungry.History.AddedByTest do
  @moduledoc "Who put a meal on the calendar: the person's own writes record them."
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  test "the person's own AI plan is recorded as theirs" do
    user = user_fixture()
    recipe = recipe_fixture(user)

    {:ok, [meal], 0} =
      Mehungry.AI.MealPlanGenerator.persist_entries_to_calendar(
        [
          %{
            day_index: 1,
            meal_type: "lunch",
            items: [%{recipe_id: recipe.id, part: "main", cooking_portions: 1, servings: 1}]
          }
        ],
        user.id,
        ~D[2026-08-10]
      )

    assert meal.added_by_id == user.id
  end
end
