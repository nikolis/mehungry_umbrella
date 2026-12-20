defmodule Mehungry.Professionals.SentPlansTest do
  @moduledoc """
  Plan history (outside review D-5): each week sent to a client is copied when
  it is sent — only the nutritionist's meals — and can be reopened as a draft
  for another week.
  """
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.Food.Recipe
  alias Mehungry.History
  alias Mehungry.Notifications.Notification
  alias Mehungry.Professionals
  alias Mehungry.Professionals.{PlanDraft, PlanDrafts, SentPlan, SentPlans, TutorClientAssignment}
  alias Mehungry.Repo

  setup do
    pro = user_fixture()
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    recipe = recipe_fixture(client, %{title: "Lentil soup"})
    # Next week: every day of it can still be written.
    week = Date.add(Date.beginning_of_week(Date.utc_today()), 7)

    %{pro: pro, client: client, recipe: recipe, week: week}
  end

  defp meal(ctx, day_index, meal_type, attrs, added_by) do
    {:ok, meal} =
      %{
        user_id: ctx.client.id,
        title: Mehungry.History.MealType.label(meal_type),
        meal_type: meal_type,
        start_dt: NaiveDateTime.new!(Date.add(ctx.week, day_index - 1), ~T[12:00:00])
      }
      |> Map.merge(attrs)
      |> History.create_user_meal(added_by: added_by)

    meal
  end

  defp recipe_meal(ctx, day_index, meal_type, recipe, added_by, opts \\ []) do
    meal(
      ctx,
      day_index,
      meal_type,
      %{
        recipe_user_meals: [
          %{
            recipe_id: recipe.id,
            cooking: Keyword.get(opts, :cooking, true),
            cooking_portions: Keyword.get(opts, :cooking_portions, 2),
            consume_portions: Keyword.get(opts, :servings, 1)
          }
        ]
      },
      added_by
    )
  end

  defp draft(ctx, entries, attrs \\ %{}) do
    {:ok, draft} =
      PlanDrafts.save_pending(
        Map.merge(
          %{
            professional_id: ctx.pro.id,
            client_id: ctx.client.id,
            start_date: ctx.week,
            mode: :fill_gaps,
            entries: entries
          },
          attrs
        )
      )

    draft
  end

  defp recipe_entry(recipe, day_index, meal_type),
    do: %{
      day_index: day_index,
      meal_type: meal_type,
      items: [%{recipe_id: recipe.id, part: "main", cooking_portions: 2, servings: 1}]
    }

  # A recipe deleted after the week was sent (with the rows that point at it).
  defp delete_recipes(ids) do
    Repo.delete_all(from r in History.RecipeUserMeal, where: r.recipe_id in ^ids)
    Repo.delete_all(from r in "recipe_ingredients", where: r.recipe_id in ^ids)
    Repo.delete_all(from r in Recipe, where: r.id in ^ids)
  end

  defp sent_plans(ctx),
    do: Repo.all(from s in SentPlan, where: s.client_id == ^ctx.client.id, order_by: s.id)

  defp names(sent),
    do: for(entry <- sent.entries, item <- entry["items"], do: item["name"])

  describe "approving a draft" do
    test "copies the nutritionist's meals of that week, not what the client logged", ctx do
      earlier = recipe_fixture(ctx.client, %{title: "Baked cod"})
      logged = recipe_fixture(ctx.client, %{title: "Client pizza"})
      recipe_meal(ctx, 2, "dinner", earlier, ctx.pro.id)
      recipe_meal(ctx, 3, "dinner", logged, ctx.client.id)

      draft = draft(ctx, [recipe_entry(ctx.recipe, 1, "lunch")])
      assert {:ok, approved} = PlanDrafts.approve(draft)

      assert [sent] = sent_plans(ctx)
      assert sent.source == "draft"
      assert sent.plan_draft_id == approved.id
      assert sent.professional_id == ctx.pro.id
      assert sent.start_date == ctx.week
      assert sent.meals_count == 2
      assert Enum.sort(names(sent)) == ["Baked cod", "Lentil soup"]
      refute "Client pizza" in names(sent)

      # The file's access log (D-8) says a plan was approved, for which week.
      week = Date.to_iso8601(ctx.week)

      assert [%{action: "plan_approved", details: %{"week" => ^week}}] =
               Professionals.client_access_log(ctx.pro.id, ctx.client.id).entries
    end

    test "a failed approval writes nothing", ctx do
      draft = draft(ctx, [recipe_entry(ctx.recipe, 1, "lunch")])
      Repo.delete_all(TutorClientAssignment)

      assert {:error, :not_assigned} = PlanDrafts.approve(draft)
      assert sent_plans(ctx) == []
      assert Repo.aggregate(Mehungry.Professionals.ClientAccessEvent, :count) == 0
    end
  end

  describe "send_week/3" do
    test "copies the week each time it is sent; the notice is unchanged", ctx do
      recipe_meal(ctx, 1, "lunch", ctx.recipe, ctx.pro.id)

      assert {:ok, _delivery} = PlanDrafts.send_week(ctx.pro.id, ctx.client.id, ctx.week)
      assert [sent] = sent_plans(ctx)
      assert sent.source == "calendar"
      assert sent.plan_draft_id == nil
      assert names(sent) == ["Lentil soup"]

      notices =
        Repo.all(
          from n in Notification,
            where: n.recipient_id == ^ctx.client.id and n.type == "plan_published"
        )

      assert [%{data: %{"meals_created" => 1}}] = notices

      assert {:ok, _delivery} = PlanDrafts.send_week(ctx.pro.id, ctx.client.id, ctx.week)
      assert length(sent_plans(ctx)) == 2

      # Each send is a line in the file's access log (D-8).
      week = Date.to_iso8601(ctx.week)

      assert [%{action: "plan_sent", details: %{"week" => ^week}}, %{action: "plan_sent"}] =
               Professionals.client_access_log(ctx.pro.id, ctx.client.id).entries
    end

    test "an empty week, or one holding only the client's own meals, writes nothing", ctx do
      assert {:error, :empty_week} = PlanDrafts.send_week(ctx.pro.id, ctx.client.id, ctx.week)
      assert sent_plans(ctx) == []

      recipe_meal(ctx, 1, "lunch", ctx.recipe, ctx.client.id)
      assert {:ok, _delivery} = PlanDrafts.send_week(ctx.pro.id, ctx.client.id, ctx.week)
      assert sent_plans(ctx) == []
    end

    test "a client with no login is not sent a week and nothing is kept", ctx do
      {:ok, %{user: managed}} = Professionals.create_managed_client(ctx.pro.id, "Liam")
      ctx = %{ctx | client: managed}
      recipe_meal(ctx, 1, "lunch", ctx.recipe, ctx.pro.id)

      assert {:error, :no_login} = PlanDrafts.send_week(ctx.pro.id, managed.id, ctx.week)
      assert sent_plans(ctx) == []
    end
  end

  describe "what a copy holds" do
    test "names, leftovers, the original of an adapted copy, free-text foods", ctx do
      copy =
        ctx.client
        |> recipe_fixture(%{title: "Lentil soup (adapted)"})
        |> Ecto.Changeset.change(meal_only: true, adapted_from_recipe_id: ctx.recipe.id)
        |> Repo.update!()

      recipe_meal(ctx, 1, "lunch", copy, ctx.pro.id, servings: 1.5)
      recipe_meal(ctx, 1, "dinner", ctx.recipe, ctx.pro.id, cooking: false, cooking_portions: 0)

      meal(
        ctx,
        2,
        "breakfast",
        %{free_food_user_meals: [%{name: "Trahanas", grams: 250.0, nutrients_per_100g: %{}}]},
        ctx.pro.id
      )

      assert {:ok, sent} = SentPlans.record(ctx.pro.id, ctx.client.id, ctx.week, "calendar")
      assert sent.meals_count == 3

      assert [lunch, dinner, breakfast] = sent.entries
      assert %{"day_index" => 1, "meal_type" => "lunch", "title" => "Lunch"} = lunch

      assert [%{"name" => "Lentil soup (adapted)", "servings" => 1.5, "leftover" => false} = item] =
               lunch["items"]

      assert item["recipe_id"] == copy.id
      assert item["adapted_from"] == ctx.recipe.id

      assert [%{"leftover" => true, "adapted_from" => adapted}] = dinner["items"]
      refute adapted

      assert %{"day_index" => 2, "items" => [], "free" => [%{"name" => "Trahanas"}]} = breakfast
    end
  end

  describe "list/3 and get/3" do
    setup ctx do
      recipe_meal(ctx, 1, "lunch", ctx.recipe, ctx.pro.id)
      {:ok, first} = SentPlans.record(ctx.pro.id, ctx.client.id, ctx.week, "calendar")
      {:ok, second} = SentPlans.record(ctx.pro.id, ctx.client.id, ctx.week, "calendar")
      %{first: first, second: second}
    end

    test "newest first, without the meals; nothing once the client is gone", ctx do
      assert [newest, older] = SentPlans.list(ctx.pro.id, ctx.client.id)
      assert newest.id == ctx.second.id
      assert older.id == ctx.first.id
      refute Map.has_key?(newest, :entries)
      assert newest.meals_count == 1

      Repo.delete_all(TutorClientAssignment)
      assert SentPlans.list(ctx.pro.id, ctx.client.id) == []
    end

    test "only for the nutritionist and the client it belongs to", ctx do
      other_pro = user_fixture()
      other_client = user_fixture()

      Repo.insert!(%TutorClientAssignment{
        professional_id: ctx.pro.id,
        client_id: other_client.id
      })

      assert %SentPlan{} = SentPlans.get(ctx.pro.id, ctx.client.id, ctx.first.id)
      assert SentPlans.get(other_pro.id, ctx.client.id, ctx.first.id) == nil
      assert SentPlans.get(ctx.pro.id, other_client.id, ctx.first.id) == nil
      assert SentPlans.get(ctx.pro.id, ctx.client.id, "#{ctx.first.id}") == nil
      assert SentPlans.list(other_pro.id, ctx.client.id) == []
    end
  end

  describe "days/2" do
    test "a deleted recipe keeps the name it had; free-text foods are listed", ctx do
      gone = recipe_fixture(ctx.client, %{title: "Moussaka"})
      recipe_meal(ctx, 1, "lunch", ctx.recipe, ctx.pro.id, servings: 2)

      meal(
        ctx,
        1,
        "dinner",
        %{
          recipe_user_meals: [
            %{recipe_id: gone.id, cooking: true, cooking_portions: 2, consume_portions: 1}
          ],
          free_food_user_meals: [%{name: "Trahanas", grams: 250.0, nutrients_per_100g: %{}}]
        },
        ctx.pro.id
      )

      {:ok, sent} = SentPlans.record(ctx.pro.id, ctx.client.id, ctx.week, "calendar")

      delete_recipes([gone.id])

      assert [%{date: date, meals: [lunch, dinner]}] = SentPlans.days(sent)
      assert date == ctx.week
      assert lunch == %{meal_type: "lunch", title: "Lunch", items: ["Lentil soup ×2"]}
      assert dinner.items == ["Moussaka", "Trahanas · 250 g"]
      refute inspect(SentPlans.days(sent)) =~ "Recipe #"
    end
  end

  describe "reopen/5" do
    setup ctx do
      recipe_meal(ctx, 1, "lunch", ctx.recipe, ctx.pro.id)
      recipe_meal(ctx, 7, "dinner", ctx.recipe, ctx.pro.id, servings: 2.5)
      {:ok, sent} = SentPlans.record(ctx.pro.id, ctx.client.id, ctx.week, "calendar")
      %{sent: sent, target: Date.add(ctx.week, 7)}
    end

    test "makes a pending draft for the chosen week and leaves the sent week alone", ctx do
      older = draft(ctx, [recipe_entry(ctx.recipe, 3, "lunch")])

      assert {:ok, draft, %{dropped: 0, past: 0}} =
               SentPlans.reopen(ctx.pro.id, ctx.client.id, ctx.sent.id, ctx.target, "fill_gaps")

      assert draft.status == "pending"
      assert draft.start_date == ctx.target
      assert draft.reopened_from_id == ctx.sent.id
      assert draft.summary == nil
      assert Repo.get!(PlanDraft, older.id).status == "discarded"
      assert PlanDrafts.get_pending(ctx.pro.id, ctx.client.id).id == draft.id

      assert [%{day_index: 1, meal_type: "lunch"}, %{day_index: 7, meal_type: "dinner"}] =
               PlanDrafts.entries(draft)

      assert Repo.get!(SentPlan, ctx.sent.id).entries == ctx.sent.entries
      assert Repo.get!(SentPlan, ctx.sent.id).updated_at == ctx.sent.updated_at
    end

    test "the reopened draft is approved like any other, and recorded as sent", ctx do
      {:ok, draft, _} =
        SentPlans.reopen(ctx.pro.id, ctx.client.id, ctx.sent.id, ctx.target, "replace_week")

      assert {:ok, approved} = PlanDrafts.approve(draft)
      assert approved.meals_created == 2

      meals = History.list_calendar_user_meals(ctx.client.id, ctx.target, Date.add(ctx.target, 6))
      assert Enum.all?(meals, &(&1.added_by_id == ctx.pro.id))

      # 2.5 servings eaten: 3 portions cooked (a whole number).
      assert [%{consume_portions: 2.5, cooking_portions: 3}] =
               meals |> Enum.find(&(&1.meal_type == "dinner")) |> Map.get(:recipe_user_meals)

      assert [_first, again] = sent_plans(ctx)
      assert again.start_date == ctx.target
      assert again.source == "draft"
      assert again.plan_draft_id == approved.id
    end

    test "leaves out what no longer exists and free-text foods, and says how many", ctx do
      gone = recipe_fixture(ctx.client, %{title: "Moussaka"})

      copy =
        ctx.client
        |> recipe_fixture(%{title: "Soup (adapted)"})
        |> Ecto.Changeset.change(meal_only: true, adapted_from_recipe_id: ctx.recipe.id)
        |> Repo.update!()

      recipe_meal(ctx, 2, "lunch", gone, ctx.pro.id)
      recipe_meal(ctx, 3, "lunch", copy, ctx.pro.id)

      meal(
        ctx,
        4,
        "breakfast",
        %{free_food_user_meals: [%{name: "Trahanas", grams: 250.0, nutrients_per_100g: %{}}]},
        ctx.pro.id
      )

      {:ok, sent} = SentPlans.record(ctx.pro.id, ctx.client.id, ctx.week, "calendar")

      delete_recipes([gone.id, copy.id])

      assert {:ok, draft, %{dropped: 2, past: 0}} =
               SentPlans.reopen(ctx.pro.id, ctx.client.id, sent.id, ctx.target, "fill_gaps")

      entries = PlanDrafts.entries(draft)
      assert Enum.map(entries, & &1.day_index) == [1, 3, 7]
      # The deleted adapted copy falls back to the recipe it was made from.
      assert [%{recipe_id: id}] = Enum.find(entries, &(&1.day_index == 3)).items
      assert id == ctx.recipe.id
    end

    test "a food is copied with its amount; one whose portion was removed since is not", ctx do
      food = ingredient_fixture(%{name: "Strained yogurt"})
      unit = measurement_unit_fixture()

      portion =
        Repo.insert!(%Mehungry.Food.IngredientPortion{
          ingredient_id: food.id,
          measurement_unit_id: unit.id,
          amount: 1.0,
          gram_weight: 200.0
        })

      meal(
        ctx,
        2,
        "breakfast",
        %{
          ingredient_user_meals: [
            %{ingredient_id: food.id, measurement_unit_id: unit.id, quantity: 150}
          ]
        },
        ctx.pro.id
      )

      {:ok, sent} = SentPlans.record(ctx.pro.id, ctx.client.id, ctx.week, "calendar")

      assert {:ok, draft, %{dropped: 0}} =
               SentPlans.reopen(ctx.pro.id, ctx.client.id, sent.id, ctx.target, "fill_gaps")

      assert [%{ingredient_id: id, quantity: 150.0, measurement_unit_id: unit_id}] =
               Enum.find(PlanDrafts.entries(draft), &(&1.day_index == 2)).items

      assert id == food.id
      assert unit_id == unit.id

      # The same week, had the food been logged by a portion that is gone now.
      entries =
        Enum.map(sent.entries, fn entry ->
          Map.update!(entry, "items", fn items ->
            Enum.map(items, fn
              %{"ingredient_id" => _} = item ->
                Map.put(item, "ingredient_portion_id", portion.id)

              item ->
                item
            end)
          end)
        end)

      sent |> Ecto.Changeset.change(entries: entries) |> Repo.update!()
      Repo.delete!(portion)

      assert {:ok, draft, %{dropped: 1}} =
               SentPlans.reopen(ctx.pro.id, ctx.client.id, sent.id, ctx.target, "fill_gaps")

      assert Enum.map(PlanDrafts.entries(draft), & &1.day_index) == [1, 7]

      assert [%{items: ["Strained yogurt"]}] =
               Enum.at(SentPlans.days(Repo.reload!(sent)), 1).meals
    end

    test "days of the target week that are over are left out", ctx do
      this_week = Date.beginning_of_week(Date.utc_today())
      past = if Date.day_of_week(Date.utc_today()) == 1, do: 0, else: 1

      assert {:ok, draft, %{dropped: 0, past: ^past}} =
               SentPlans.reopen(ctx.pro.id, ctx.client.id, ctx.sent.id, this_week, "fill_gaps")

      assert length(PlanDrafts.entries(draft)) == 2 - past
    end

    test "refuses what it must", ctx do
      other_pro = user_fixture()
      other_client = user_fixture()

      Repo.insert!(%TutorClientAssignment{
        professional_id: ctx.pro.id,
        client_id: other_client.id
      })

      reopen = &SentPlans.reopen(&1, &2, ctx.sent.id, &3, &4)

      assert {:error, :not_found} = reopen.(other_pro.id, ctx.client.id, ctx.target, "fill_gaps")
      assert {:error, :not_found} = reopen.(ctx.pro.id, other_client.id, ctx.target, "fill_gaps")

      assert {:error, :week_in_past} =
               reopen.(ctx.pro.id, ctx.client.id, Date.add(ctx.week, -14), "fill_gaps")

      assert {:error, :invalid_week} =
               reopen.(ctx.pro.id, ctx.client.id, Date.add(ctx.target, 1), "fill_gaps")

      assert {:error, :invalid_week} =
               reopen.(ctx.pro.id, ctx.client.id, Date.add(ctx.week, 70), "fill_gaps")

      assert {:error, :invalid_mode} = reopen.(ctx.pro.id, ctx.client.id, ctx.target, "anything")
      assert PlanDrafts.get_pending(ctx.pro.id, ctx.client.id) == nil
      assert PlanDrafts.get_pending(ctx.pro.id, other_client.id) == nil

      Repo.delete_all(TutorClientAssignment)

      assert {:error, :not_assigned} =
               reopen.(ctx.pro.id, ctx.client.id, ctx.target, "fill_gaps")
    end

    test "nothing left to copy", ctx do
      delete_recipes([ctx.recipe.id])

      assert {:error, :nothing_to_copy} =
               SentPlans.reopen(ctx.pro.id, ctx.client.id, ctx.sent.id, ctx.target, "fill_gaps")

      assert PlanDrafts.get_pending(ctx.pro.id, ctx.client.id) == nil
    end

    test "waits while an AI draft is being written for the client", ctx do
      {:ok, _job} =
        %{professional_id: ctx.pro.id, client_id: ctx.client.id}
        |> Mehungry.ObanWorkers.NutritionistAgentWorker.new()
        |> Oban.insert()

      assert {:error, :ai_running} =
               SentPlans.reopen(ctx.pro.id, ctx.client.id, ctx.sent.id, ctx.target, "fill_gaps")

      assert PlanDrafts.get_pending(ctx.pro.id, ctx.client.id) == nil
    end
  end
end
