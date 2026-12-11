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

  describe "a client changing a meal their nutritionist planned (8-D)" do
    setup do
      client = user_fixture()
      pro = user_fixture()

      {:ok, meal} =
        Mehungry.History.create_user_meal(
          %{
            user_id: client.id,
            title: "Dinner",
            meal_type: "dinner",
            start_dt: NaiveDateTime.new!(Date.add(Date.utc_today(), 1), ~T[00:00:00]),
            free_food_user_meals: [%{name: "Soup", grams: 300.0, nutrients_per_100g: %{}}]
          },
          added_by: pro.id
        )

      %{client: client, pro: pro, meal: meal}
    end

    test "is stamped", %{client: client, meal: meal} do
      {:ok, meal} =
        Mehungry.History.update_user_meal(meal, %{meal_type: "lunch"}, changed_by: client.id)

      assert %NaiveDateTime{} = meal.client_changed_at
    end

    test "the nutritionist's own edit is not", %{pro: pro, meal: meal} do
      {:ok, meal} =
        Mehungry.History.update_user_meal(meal, %{meal_type: "lunch"}, changed_by: pro.id)

      assert is_nil(meal.client_changed_at)
    end

    test "saving it unchanged is not", %{client: client, meal: meal} do
      {:ok, meal} =
        Mehungry.History.update_user_meal(meal, %{meal_type: "dinner"}, changed_by: client.id)

      assert is_nil(meal.client_changed_at)
    end

    test "the client's own meal is not", %{client: client} do
      {:ok, meal} =
        Mehungry.History.create_user_meal(
          %{
            user_id: client.id,
            title: "Lunch",
            meal_type: "lunch",
            start_dt: NaiveDateTime.new!(Date.add(Date.utc_today(), 1), ~T[00:00:00]),
            free_food_user_meals: [%{name: "Pie", grams: 200.0, nutrients_per_100g: %{}}]
          },
          added_by: client.id
        )

      {:ok, meal} =
        Mehungry.History.update_user_meal(meal, %{meal_type: "dinner"}, changed_by: client.id)

      assert is_nil(meal.client_changed_at)
    end
  end
end
