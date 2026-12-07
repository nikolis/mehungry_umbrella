defmodule Mehungry.History.CopyWeekTest do
  @moduledoc "History.copy_week/4 and week_summary/2 (the Plan panel, worklist P2-05)."
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures

  alias Mehungry.History
  alias Mehungry.Repo

  @last_monday ~D[2027-01-04]
  @monday ~D[2027-01-11]

  setup do
    %{user: user_fixture()}
  end

  defp meal(user, date, type, time \\ ~T[09:00:00]) do
    {:ok, meal} =
      History.create_user_meal(%{
        user_id: user.id,
        meal_type: type,
        title: History.MealType.label(type),
        start_dt: NaiveDateTime.new!(date, time),
        free_food_user_meals: [%{name: "Yogurt #{type}", grams: 150.0, nutrients_per_100g: %{}}]
      })

    meal
  end

  test "copies each meal onto the same weekday, with its foods", %{user: user} do
    meal(user, @last_monday, "breakfast")
    meal(user, Date.add(@last_monday, 2), "lunch", ~T[13:30:00])

    assert {:ok, %{copied: 2, skipped: 0, deleted: 0}} =
             History.copy_week(user.id, @last_monday, @monday)

    [mon | rest] = History.week_summary(user.id, @monday)
    wed = Enum.at(rest, 1)
    assert mon.date == @monday
    assert [%{meal_type: "breakfast", title: "Yogurt breakfast"}] = mon.items
    assert [%{meal_type: "lunch"}] = wed.items

    [copied_lunch] =
      History.list_user_meals_in_range(user.id, Date.add(@monday, 2), Date.add(@monday, 2))

    assert NaiveDateTime.to_time(copied_lunch.start_dt) == ~T[13:30:00]
  end

  test "fill gaps keeps the target week's meals and skips taken slots", %{user: user} do
    meal(user, @last_monday, "breakfast")
    meal(user, @last_monday, "dinner")
    meal(user, @monday, "breakfast")

    assert {:ok, %{copied: 1, skipped: 1, deleted: 0}} =
             History.copy_week(user.id, @last_monday, @monday, :fill_gaps)

    assert length(History.list_user_meals_in_range(user.id, @monday, @monday)) == 2
  end

  test "replace clears the target week first", %{user: user} do
    meal(user, @last_monday, "breakfast")
    meal(user, Date.add(@monday, 4), "dinner")

    assert {:ok, %{copied: 1, deleted: 1}} =
             History.copy_week(user.id, @last_monday, @monday, :replace_week)

    assert [] =
             History.list_user_meals_in_range(user.id, Date.add(@monday, 4), Date.add(@monday, 4))
  end

  test "an empty week summarises as seven empty days", %{user: user} do
    days = History.week_summary(user.id, @monday)
    assert length(days) == 7
    assert Enum.all?(days, &(&1.items == []))
  end

  describe "copy_days guards" do
    test "refuses copying onto itself (replace would delete its own source)", %{user: user} do
      day = Date.add(Date.utc_today(), 3)
      meal(user, day, "lunch")

      assert {:error, :overlap} = History.copy_days(user.id, day, day, 1, :replace_week)
      assert [_] = History.list_user_meals_in_range(user.id, day, day)
    end

    test "replace keeps a meal already marked as eaten today", %{user: user} do
      today = Date.utc_today()
      eaten = meal(user, today, "lunch")
      Repo.insert!(%History.ConsumeRecipeUserMeal{user_meal_id: eaten.id, consume_portions: 1.0})
      meal(user, Date.add(today, -7), "dinner")

      assert {:ok, _} = History.copy_days(user.id, Date.add(today, -7), today, 1, :replace_week)

      ids = Enum.map(History.list_user_meals_in_range(user.id, today, today), & &1.id)
      assert eaten.id in ids
    end

    test "never changes a target day before today", %{user: user} do
      today = Date.utc_today()
      yesterday = Date.add(today, -1)
      kept = meal(user, yesterday, "lunch")
      meal(user, Date.add(today, -8), "dinner")
      meal(user, Date.add(today, -7), "dinner")

      # From the week before onto [yesterday, today], replacing.
      assert {:ok, %{copied: 1}} =
               History.copy_days(user.id, Date.add(today, -8), yesterday, 2, :replace_week)

      assert [%{id: id}] = History.list_user_meals_in_range(user.id, yesterday, yesterday)
      assert id == kept.id
      assert [%{meal_type: "dinner"}] = History.list_user_meals_in_range(user.id, today, today)

      assert {:error, :past_day} =
               History.copy_days(user.id, Date.add(today, -20), Date.add(today, -10), 1)
    end
  end
end
