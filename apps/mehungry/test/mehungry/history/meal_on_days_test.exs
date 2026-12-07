defmodule Mehungry.History.MealOnDaysTest do
  @moduledoc "History.create_user_meal_on_days/3 — add one meal to several days."
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures

  alias Mehungry.History

  setup do
    %{user: user_fixture(), nutritionist: user_fixture()}
  end

  defp attrs(user, extra \\ %{}) do
    Map.merge(
      %{
        "user_id" => user.id,
        "meal_type" => "lunch",
        "title" => "Lunch",
        "free_food_user_meals" => %{
          "0" => %{"name" => "Salad", "grams" => "150", "nutrients_per_100g" => %{}}
        }
      },
      extra
    )
  end

  test "adds an independent meal on each day, recorded as the nutritionist's", ctx do
    today = Date.utc_today()
    days = [today, Date.add(today, 2), Date.add(today, 4)]

    assert {:ok, meals} =
             History.create_user_meal_on_days(attrs(ctx.user), days,
               added_by: ctx.nutritionist.id
             )

    assert length(meals) == 3
    assert Enum.map(meals, &NaiveDateTime.to_date(&1.start_dt)) == days
    assert Enum.all?(meals, &(&1.meal_type == "lunch" and &1.added_by_id == ctx.nutritionist.id))
    assert length(Enum.uniq_by(meals, & &1.id)) == 3
  end

  test "keeps what is already on a day", ctx do
    today = Date.utc_today()
    {:ok, [existing]} = History.create_user_meal_on_days(attrs(ctx.user), [today])

    assert {:ok, [_]} = History.create_user_meal_on_days(attrs(ctx.user), [today])

    meals = History.list_user_meals_in_range(ctx.user.id, today, today)
    assert length(meals) == 2
    assert Enum.any?(meals, &(&1.id == existing.id))
  end

  test "a bad meal adds nothing anywhere", ctx do
    today = Date.utc_today()
    bad = attrs(ctx.user, %{"meal_type" => "brunch"})

    assert {:error, %Ecto.Changeset{}} =
             History.create_user_meal_on_days(bad, [today, Date.add(today, 1)])

    assert History.list_user_meals_in_range(ctx.user.id, today, Date.add(today, 1)) == []
  end

  test "refuses past days and an empty selection", ctx do
    today = Date.utc_today()

    assert {:error, :past_day} =
             History.create_user_meal_on_days(attrs(ctx.user), [Date.add(today, -1), today])

    assert History.list_user_meals_in_range(ctx.user.id, today, today) == []
    assert {:error, :no_days} = History.create_user_meal_on_days(attrs(ctx.user), [])
  end
end
