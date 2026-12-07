defmodule Mehungry.History.MealGroupsTest do
  @moduledoc "History.MealGroups — one meal on several days, edited as a whole."
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures

  alias Mehungry.History
  alias Mehungry.History.MealGroups
  alias Mehungry.Repo

  setup do
    today = Date.utc_today()
    %{user: user_fixture(), pro: user_fixture(), today: today}
  end

  defp food(user, name) do
    %{
      "user_id" => user.id,
      "meal_type" => "lunch",
      "title" => "Lunch",
      "free_food_user_meals" => %{
        "0" => %{"name" => name, "grams" => "150", "nutrients_per_100g" => %{}}
      }
    }
  end

  defp names(meal),
    do: Repo.preload(meal, :free_food_user_meals).free_food_user_meals |> Enum.map(& &1.name)

  defp group_meals(user, group_id) do
    Repo.all(
      from m in History.UserMeal, where: m.user_id == ^user.id and m.meal_group_id == ^group_id
    )
  end

  test "create puts one group on the chosen days", ctx do
    days = [ctx.today, Date.add(ctx.today, 2)]
    {:ok, meals} = MealGroups.create(food(ctx.user, "Salad"), days, added_by: ctx.pro.id)

    [gid] = meals |> Enum.map(& &1.meal_group_id) |> Enum.uniq()
    assert is_binary(gid)

    group = MealGroups.get(ctx.user.id, gid)
    assert group.meal_type == "lunch"
    assert group.dates == days
    assert MapSet.size(group.locked) == 0
    assert group.template.id in Enum.map(meals, & &1.id)
  end

  test "update changes every day, drops unticked days, adds new ones", ctx do
    d0 = ctx.today
    {:ok, [m | _]} = MealGroups.create(food(ctx.user, "Salad"), [d0, Date.add(d0, 1)])
    gid = m.meal_group_id

    {:ok, _} =
      MealGroups.update(
        ctx.user.id,
        gid,
        food(ctx.user, "Soup"),
        [Date.add(d0, 1), Date.add(d0, 2)],
        added_by: ctx.pro.id
      )

    meals = group_meals(ctx.user, gid)

    assert meals |> Enum.map(&NaiveDateTime.to_date(&1.start_dt)) |> Enum.sort(Date) ==
             [Date.add(d0, 1), Date.add(d0, 2)]

    assert Enum.all?(meals, &(names(&1) == ["Soup"] and &1.added_by_id == ctx.pro.id))
    assert History.list_user_meals_in_range(ctx.user.id, d0, d0) == []
  end

  test "an update tells the client's apps once, after it is saved", ctx do
    {:ok, [m | _]} = MealGroups.create(food(ctx.user, "Salad"), [ctx.today])
    Phoenix.PubSub.subscribe(Mehungry.PubSub, History.meals_topic(ctx.user.id))

    {:ok, _} =
      MealGroups.update(ctx.user.id, m.meal_group_id, food(ctx.user, "Soup"), [ctx.today])

    user_id = ctx.user.id
    assert_received {:meals_changed, ^user_id}
    refute_received {:meals_changed, _}
  end

  test "a day the client marked as eaten is locked: kept as it was", ctx do
    d0 = ctx.today
    {:ok, meals} = MealGroups.create(food(ctx.user, "Salad"), [d0, Date.add(d0, 1)])
    [eaten, _] = Enum.sort_by(meals, & &1.start_dt, NaiveDateTime)
    gid = eaten.meal_group_id

    Repo.insert!(%History.ConsumeRecipeUserMeal{user_meal_id: eaten.id, consume_portions: 1.0})

    assert MealGroups.get(ctx.user.id, gid).locked == MapSet.new([d0])

    {:ok, _} = MealGroups.update(ctx.user.id, gid, food(ctx.user, "Soup"), [Date.add(d0, 1)])

    assert names(Repo.get!(History.UserMeal, eaten.id)) == ["Salad"]
    assert length(group_meals(ctx.user, gid)) == 2
  end

  test "update refuses past days and an empty selection", ctx do
    {:ok, [m | _]} = MealGroups.create(food(ctx.user, "Salad"), [ctx.today])

    assert {:error, :past_day} =
             MealGroups.update(ctx.user.id, m.meal_group_id, food(ctx.user, "Soup"), [
               Date.add(ctx.today, -1)
             ])

    assert {:error, :no_days} =
             MealGroups.update(ctx.user.id, m.meal_group_id, food(ctx.user, "Soup"), [])

    assert {:error, :not_found} =
             MealGroups.update(ctx.pro.id, m.meal_group_id, food(ctx.user, "Soup"), [ctx.today])
  end

  test "ungroup releases the days; delete removes changeable days", ctx do
    {:ok, [m | _]} =
      MealGroups.create(food(ctx.user, "Salad"), [ctx.today, Date.add(ctx.today, 1)])

    gid = m.meal_group_id

    {:ok, 2} = MealGroups.ungroup(ctx.user.id, gid)
    assert MealGroups.get(ctx.user.id, gid) == nil

    {:ok, [m2 | _]} = MealGroups.create(food(ctx.user, "Soup"), [Date.add(ctx.today, 3)])
    {:ok, 1} = MealGroups.delete(ctx.user.id, m2.meal_group_id)

    assert History.list_user_meals_in_range(
             ctx.user.id,
             Date.add(ctx.today, 3),
             Date.add(ctx.today, 3)
           ) == []
  end

  test "saving a day with nothing changed keeps it in the group", ctx do
    {:ok, [m | _]} = MealGroups.create(food(ctx.user, "Salad"), [ctx.today])
    m = Repo.preload(m, [:recipe_user_meals, :ingredient_user_meals, :free_food_user_meals])

    {:ok, same} = History.update_user_meal(m, %{"title" => m.title})
    assert same.meal_group_id == m.meal_group_id

    # As the meal dialog saves it: its items sent back unchanged, with their ids.
    [f] = m.free_food_user_meals

    {:ok, same} =
      History.update_user_meal(m, %{
        "title" => m.title,
        "meal_type" => m.meal_type,
        "free_food_user_meals" => %{
          "0" => %{"id" => to_string(f.id), "name" => f.name, "grams" => to_string(f.grams)}
        }
      })

    assert same.meal_group_id == m.meal_group_id
  end

  test "changing one day on its own takes it out of the group", ctx do
    {:ok, [m | _]} =
      MealGroups.create(food(ctx.user, "Salad"), [ctx.today, Date.add(ctx.today, 1)])

    {:ok, updated} = History.update_user_meal(m, %{"title" => "My lunch"})
    assert updated.meal_group_id == nil
    assert length(group_meals(ctx.user, m.meal_group_id)) == 1
  end

  test "copying a week gives the copy its own group; copying a day does not group", ctx do
    monday = Date.beginning_of_week(Date.add(ctx.today, 7))
    {:ok, [m | _]} = MealGroups.create(food(ctx.user, "Salad"), [monday, Date.add(monday, 2)])

    next = Date.add(monday, 7)
    {:ok, %{copied: 2}} = History.copy_week(ctx.user.id, monday, next)

    copies = History.list_user_meals_in_range(ctx.user.id, next, Date.add(next, 6))
    [new_gid] = copies |> Enum.map(& &1.meal_group_id) |> Enum.uniq()
    assert is_binary(new_gid) and new_gid != m.meal_group_id

    day = Date.add(next, 8)
    {:ok, %{copied: 1}} = History.copy_days(ctx.user.id, monday, day, 1)
    assert [%{meal_group_id: nil}] = History.list_user_meals_in_range(ctx.user.id, day, day)
  end

  describe "replace_meal_recipe/4" do
    test "refuses a past day and a meal already marked as eaten", ctx do
      r1 = Mehungry.FoodFixtures.recipe_fixture(ctx.user)
      r2 = Mehungry.FoodFixtures.recipe_fixture(ctx.user)

      meal_on = fn date ->
        {:ok, m} =
          History.create_user_meal(%{
            user_id: ctx.user.id,
            title: "Lunch",
            start_dt: NaiveDateTime.new!(date, ~T[00:00:00]),
            recipe_user_meals: [
              %{recipe_id: r1.id, cooking: true, cooking_portions: 1, consume_portions: 1}
            ]
          })

        m
      end

      past = meal_on.(Date.add(ctx.today, -1))
      assert {:error, :past_day} = History.replace_meal_recipe(ctx.user.id, past.id, r1.id, r2.id)

      eaten = meal_on.(ctx.today)
      Repo.insert!(%History.ConsumeRecipeUserMeal{user_meal_id: eaten.id, consume_portions: 1.0})
      assert {:error, :eaten} = History.replace_meal_recipe(ctx.user.id, eaten.id, r1.id, r2.id)

      open = meal_on.(Date.add(ctx.today, 1))
      assert {:ok, 1} = History.replace_meal_recipe(ctx.user.id, open.id, r1.id, r2.id)
    end
  end
end
