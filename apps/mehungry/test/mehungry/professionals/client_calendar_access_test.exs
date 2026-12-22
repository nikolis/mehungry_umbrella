defmodule Mehungry.Professionals.ClientCalendarAccessTest do
  @moduledoc """
  Outside review D-3/D-7 follow-up: without the client's health-data consent a
  nutritionist sees and touches only the meals they planned and the client
  never changed, and never an "I ate this" tick — on every surface that reads
  the client's week (`History` `:planned_by`, `ClientCalendarAccess`, plan
  history, templates, AI replace, the draft check).
  """
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.AI.MealPlanGenerator
  alias Mehungry.{History, MealBlueprints, Professionals, Repo}
  alias Mehungry.History.UserMeal
  alias Mehungry.Professionals.{PlanDraft, PlanDrafts, SentPlans, TutorClientAssignment}

  setup do
    pro = user_fixture()
    other_pro = user_fixture()
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

    # 2,000 kcal for the whole recipe, serving 4 → 500 kcal a portion.
    recipe =
      pro
      |> recipe_fixture(%{title: "Lentil soup"})
      |> Ecto.Changeset.change(servings: 4, nutrients: %{"Energy" => %{"amount" => 2000.0}})
      |> Repo.update!()

    # Next week: every day of it can still be written.
    week = Date.add(Date.beginning_of_week(Date.utc_today()), 7)

    ctx = %{pro: pro, other_pro: other_pro, client: client, recipe: recipe, week: week}

    meals = %{
      planned: meal(ctx, 0, "lunch", pro.id),
      client_added: meal(ctx, 0, "breakfast", client.id),
      other_pro: meal(ctx, 1, "lunch", other_pro.id),
      no_author: meal(ctx, 1, "breakfast", nil),
      changed: meal(ctx, 2, "lunch", pro.id) |> stamp(client_changed_at: ~N[2026-01-01 10:00:00]),
      swapped: meal(ctx, 2, "dinner", pro.id) |> swapped()
    }

    Map.put(ctx, :meals, meals)
  end

  defp meal(ctx, day, meal_type, added_by) do
    {:ok, meal} =
      History.create_user_meal(
        %{
          user_id: ctx.client.id,
          title: History.MealType.label(meal_type),
          meal_type: meal_type,
          start_dt: NaiveDateTime.new!(Date.add(ctx.week, day), ~T[12:00:00]),
          recipe_user_meals: [
            %{recipe_id: ctx.recipe.id, cooking: true, cooking_portions: 4, consume_portions: 1}
          ]
        },
        added_by: added_by
      )

    meal
  end

  defp stamp(meal, attrs), do: Repo.update!(Ecto.Changeset.change(meal, attrs))

  # A swap (D-11) stamps `client_changed_at`; undoing it keeps the stamp.
  defp swapped(meal), do: stamp(meal, client_changed_at: ~N[2026-01-02 10:00:00])

  defp consent(ctx) do
    {:ok, _} =
      Professionals.grant_clinical_consent(
        ctx.client.id,
        Professionals.clinical_consent_version()
      )

    :ok
  end

  defp tick(meal) do
    meal = Repo.preload(meal, :recipe_user_meals, force: true)
    {:ok, _} = History.toggle_recipe_consumed(meal, hd(meal.recipe_user_meals))
    meal
  end

  defp scope(ctx), do: [planned_by: ctx.pro.id]
  defp week_end(ctx), do: Date.add(ctx.week, 6)
  defp ids(meals), do: meals |> Enum.map(& &1.id) |> Enum.sort()

  describe "History :planned_by" do
    test "the range loaders keep only the professional's untouched meals", ctx do
      expected = [ctx.meals.planned.id]

      assert ids(
               History.list_calendar_user_meals(
                 ctx.client.id,
                 ctx.week,
                 week_end(ctx),
                 scope(ctx)
               )
             ) ==
               expected

      assert ids(
               History.list_user_meals_in_range(
                 ctx.client.id,
                 ctx.week,
                 week_end(ctx),
                 scope(ctx)
               )
             ) ==
               expected

      assert History.count_user_meals_in_date_range(
               ctx.client.id,
               ctx.week,
               week_end(ctx),
               scope(ctx)
             ) ==
               1

      # Without the option: everything, as before.
      assert length(History.list_calendar_user_meals(ctx.client.id, ctx.week, week_end(ctx))) ==
               6

      assert History.count_user_meals_in_date_range(ctx.client.id, ctx.week, week_end(ctx)) == 6
    end

    test "week_summary and week_plan", ctx do
      summary = History.week_summary(ctx.client.id, ctx.week, nil, scope(ctx))

      assert summary |> Enum.flat_map(& &1.items) |> Enum.map(& &1.meal_id) == [
               ctx.meals.planned.id
             ]

      plan = History.week_plan(ctx.client.id, ctx.week, nil, [workspace: true] ++ scope(ctx))
      meal_ids = for d <- plan, s <- d.slots, i <- s.items, uniq: true, do: i.meal_id
      assert meal_ids == [ctx.meals.planned.id]

      all = History.week_summary(ctx.client.id, ctx.week)
      assert all |> Enum.flat_map(& &1.items) |> length() == 6
    end

    test "planned_untouched?/2", ctx do
      assert History.planned_untouched?(ctx.meals.planned, ctx.pro.id)
      refute History.planned_untouched?(ctx.meals.client_added, ctx.pro.id)
      refute History.planned_untouched?(ctx.meals.other_pro, ctx.pro.id)
      refute History.planned_untouched?(ctx.meals.no_author, ctx.pro.id)
      refute History.planned_untouched?(ctx.meals.changed, ctx.pro.id)
      refute History.planned_untouched?(ctx.meals.swapped, ctx.pro.id)
      refute History.planned_untouched?(ctx.meals.planned, nil)
    end

    test "a scoped delete leaves every other meal", ctx do
      assert History.delete_user_meals_in_date_range(
               ctx.client.id,
               ctx.week,
               week_end(ctx),
               scope(ctx)
             ) == 1

      refute Repo.get(UserMeal, ctx.meals.planned.id)
      assert Repo.get(UserMeal, ctx.meals.client_added.id)
      assert Repo.get(UserMeal, ctx.meals.changed.id)
      assert Repo.get(UserMeal, ctx.meals.other_pro.id)
    end

    test "copy_days copies only the scope, replaces only the scope, skips hidden slots", ctx do
      target = Date.add(ctx.week, 7)
      # In the target week: a client meal on the target Monday lunch (hidden,
      # holds the slot) and the pro's own meal on Monday breakfast.
      {:ok, client_lunch} =
        History.create_user_meal(
          %{
            user_id: ctx.client.id,
            title: "Lunch",
            meal_type: "lunch",
            start_dt: NaiveDateTime.new!(target, ~T[13:00:00])
          },
          added_by: ctx.client.id
        )

      {:ok, pro_breakfast} =
        History.create_user_meal(
          %{
            user_id: ctx.client.id,
            title: "Breakfast",
            meal_type: "breakfast",
            start_dt: NaiveDateTime.new!(target, ~T[08:00:00])
          },
          added_by: ctx.pro.id
        )

      assert {:ok, %{copied: 0, skipped: 1, deleted: 1}} =
               History.copy_week(
                 ctx.client.id,
                 ctx.week,
                 target,
                 :replace_week,
                 [added_by: ctx.pro.id] ++ scope(ctx)
               )

      # Only the planned Monday lunch was a source, and its slot is held by the
      # client's own meal, which stays.
      assert Repo.get(UserMeal, client_lunch.id)
      refute Repo.get(UserMeal, pro_breakfast.id)

      # Unscoped the whole week is a source.
      assert {:ok, %{copied: copied}} =
               History.copy_week(ctx.client.id, ctx.week, Date.add(ctx.week, 14))

      assert copied == 6
    end
  end

  describe "client_calendar_meals/5" do
    test "with consent: every meal, ticks included", ctx do
      consent(ctx)
      tick(ctx.meals.planned)
      tick(ctx.meals.client_added)

      assert %{consent?: true, opts: [], meals: meals} =
               Professionals.client_calendar_meals(
                 ctx.pro.id,
                 ctx.client.id,
                 ctx.week,
                 week_end(ctx),
                 :full
               )

      assert length(meals) == 6
      planned = Enum.find(meals, &(&1.id == ctx.meals.planned.id))
      assert [%{consume_recipe_user_meals: [_]}] = planned.recipe_user_meals
    end

    test "without consent: the pro's untouched meals, no ticks; withdrawal applies next call",
         ctx do
      tick(ctx.meals.planned)

      for shape <- [:calendar, :full] do
        assert %{consent?: false, opts: [planned_by: pid], meals: [meal]} =
                 Professionals.client_calendar_meals(
                   ctx.pro.id,
                   ctx.client.id,
                   ctx.week,
                   week_end(ctx),
                   shape
                 )

        assert pid == ctx.pro.id
        assert meal.id == ctx.meals.planned.id
        assert Enum.all?(meal.recipe_user_meals, &(&1.consume_recipe_user_meals == []))
      end

      consent(ctx)

      assert %{meals: meals} =
               Professionals.client_calendar_meals(
                 ctx.pro.id,
                 ctx.client.id,
                 ctx.week,
                 week_end(ctx)
               )

      assert length(meals) == 6

      {:ok, _} = Professionals.withdraw_clinical_consent(ctx.client.id)

      assert %{consent?: false, meals: [_]} =
               Professionals.client_calendar_meals(
                 ctx.pro.id,
                 ctx.client.id,
                 ctx.week,
                 week_end(ctx)
               )
    end

    test "client_meal_visible?/2", ctx do
      scope = Professionals.client_calendar_scope(ctx.pro.id, ctx.client.id)
      assert Professionals.client_meal_visible?(scope, ctx.meals.planned)
      refute Professionals.client_meal_visible?(scope, ctx.meals.client_added)
      refute Professionals.client_meal_visible?(scope, ctx.meals.swapped)

      consent(ctx)
      scope = Professionals.client_calendar_scope(ctx.pro.id, ctx.client.id)
      assert Professionals.client_meal_visible?(scope, ctx.meals.client_added)
    end
  end

  describe "plan history" do
    test "without consent a meal the client changed is not snapshotted", ctx do
      assert {:ok, sent} = SentPlans.record(ctx.pro.id, ctx.client.id, ctx.week, "calendar")
      assert sent.meals_count == 1
    end

    test "with consent the pro's changed meals are kept", ctx do
      consent(ctx)
      assert {:ok, sent} = SentPlans.record(ctx.pro.id, ctx.client.id, ctx.week, "calendar")
      assert sent.meals_count == 3
    end
  end

  describe "templates" do
    test "save_week_as_template saves only the scope; empty without own meals", ctx do
      assert {:ok, %{plan: plan}} =
               MealBlueprints.save_week_as_template(
                 ctx.pro.id,
                 ctx.client.id,
                 ctx.week,
                 "Week",
                 scope(ctx)
               )

      assert plan.meals_count == 1

      assert {:error, :empty_week} =
               MealBlueprints.save_week_as_template(
                 ctx.other_pro.id,
                 ctx.client.id,
                 ctx.week,
                 "Other",
                 planned_by: user_fixture().id
               )
    end

    test "import_plan_to_calendar clears only the scope", ctx do
      {:ok, %{plan: plan}} =
        MealBlueprints.save_week_as_template(ctx.pro.id, ctx.client.id, ctx.week, "Week")

      assert {:ok, 6, 0, 1} =
               MealBlueprints.import_plan_to_calendar(
                 ctx.client.id,
                 plan,
                 ctx.week,
                 [added_by: ctx.pro.id] ++ scope(ctx)
               )

      refute Repo.get(UserMeal, ctx.meals.planned.id)
      assert Repo.get(UserMeal, ctx.meals.client_added.id)
      assert Repo.get(UserMeal, ctx.meals.changed.id)
    end
  end

  describe "AI drafts" do
    test "replace_week with :planned_by keeps the client's own meals", ctx do
      entries = [
        %{
          day_index: 1,
          meal_type: "dinner",
          recipe_id: ctx.recipe.id,
          cooking_portions: 2,
          ingredient_id: nil,
          quantity: nil,
          measurement_unit_id: nil,
          ingredient_portion_id: nil
        }
      ]

      assert {:ok, [_], 0} =
               MealPlanGenerator.persist_entries_to_calendar(
                 entries,
                 ctx.client.id,
                 ctx.week,
                 :replace_week,
                 scope(ctx)
               )

      refute Repo.get(UserMeal, ctx.meals.planned.id)
      assert Repo.get(UserMeal, ctx.meals.client_added.id)
      assert Repo.get(UserMeal, ctx.meals.swapped.id)
    end

    test "the draft check counts only visible meals' kcal without consent", ctx do
      draft =
        Repo.insert!(%PlanDraft{
          professional_id: ctx.pro.id,
          client_id: ctx.client.id,
          start_date: ctx.week,
          status: "pending",
          mode: "fill_gaps",
          entries: []
        })

      [mon, tue | _] = PlanDrafts.check(draft, nil, ctx.week)
      # Monday: the pro's lunch (500) — not the client's breakfast.
      assert mon.existing_kcal == 500
      # Tuesday holds only hidden meals; their slots still count as filled.
      assert tue.existing_kcal == 0
      assert "breakfast" not in tue.missing and "lunch" not in tue.missing

      consent(ctx)
      [mon, tue | _] = PlanDrafts.check(draft, nil, ctx.week)
      assert mon.existing_kcal == 1000
      assert tue.existing_kcal == 1000
    end
  end
end
