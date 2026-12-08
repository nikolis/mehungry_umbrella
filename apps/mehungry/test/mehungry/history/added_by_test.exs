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

  test "a copy is recorded as added by whoever copied it" do
    user = user_fixture()
    pro = user_fixture()
    from = Date.add(Date.utc_today(), 1)

    {:ok, _} =
      Mehungry.History.create_user_meal(
        %{
          user_id: user.id,
          title: "Snack",
          meal_type: "morning_snack",
          start_dt: NaiveDateTime.new!(from, ~T[00:00:00]),
          free_food_user_meals: [%{name: "Apple", grams: 150.0, nutrients_per_100g: %{}}]
        },
        added_by: user.id
      )

    to = Date.add(from, 7)

    {:ok, %{copied: 1}} =
      Mehungry.History.copy_days(user.id, from, to, 1, :fill_gaps, added_by: pro.id)

    # The nutritionist put the copy there; it is not something the client logged.
    assert [%{added_by_id: by}] = Mehungry.History.list_user_meals_in_range(user.id, to, to)
    assert by == pro.id
  end
end
