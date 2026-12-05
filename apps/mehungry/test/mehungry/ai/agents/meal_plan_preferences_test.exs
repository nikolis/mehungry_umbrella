defmodule Mehungry.AI.Agents.MealPlanPreferencesTest do
  @moduledoc """
  How a person's food preferences, allergens, fasting and kitchen reach the AI
  meal planners (`MealPlanCore.Preferences`). No LLM.
  """
  use Mehungry.DataCase, async: false

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures, only: [recipe_fixture: 2, ingredient_fixture: 1]

  alias Mehungry.{Accounts, Professionals, Repo}
  alias Mehungry.Food.{Categories, Category, PreferenceFoods}
  alias Mehungry.AI.Agents.{MealPlanCore, NutritionistMealPlanAgent, UserMealPlanAgent}
  alias Mehungry.AI.Agents.MealPlanCore.Preferences

  defp food(label), do: Enum.find(PreferenceFoods.list_active(), &(&1.label_en == label))

  describe "UserMealPlanAgent.guards/2 with food preferences" do
    test "allergens become strict terms, never-foods word terms, plus fasting and cooking cap" do
      user = user_fixture()

      {:ok, _} =
        Accounts.update_food_safety(user.id, %{
          "allergens" => ["peanuts"],
          "fasting" => "wed_fri",
          "cooking_time" => "quick"
        })

      :ok = Accounts.set_food_preference(user.id, food("Fish").id, "never")
      :ok = Accounts.set_food_preference(user.id, food("Eggs").id, "love")

      guards = UserMealPlanAgent.guards(user.id, nil)

      assert "peanut" in guards.avoid_terms
      assert "salmon" in guards.avoid_word_terms
      refute "egg" in guards.avoid_terms
      assert guards.fasting == "wed_fri"
      assert guards.max_cook_minutes == 20
    end

    test "a peanut-allergic person's searches drop peanut dishes" do
      user = user_fixture()
      {:ok, _} = Accounts.update_food_safety(user.id, %{"allergens" => ["peanuts"]})
      guards = UserMealPlanAgent.guards(user.id, nil)

      results = [%{title: "Peanut butter toast"}, %{title: "Greek salad"}]

      assert [%{title: "Greek salad"}] =
               MealPlanCore.reject_avoided(results, guards.avoid_terms, & &1.title)
    end

    test "without any answers the guards are unchanged" do
      user = user_fixture()
      guards = UserMealPlanAgent.guards(user.id, nil)
      assert guards.avoid_terms == []
      assert guards.fasting == "none"
      assert guards.max_cook_minutes == nil
    end
  end

  describe "prompt_block/4" do
    test "names loves, tries, kitchen and fasting dates; a nutritionist limit removes a love" do
      summary = %{
        love: [food("Eggs"), food("Feta")],
        try: [food("Lentils")],
        never: [food("Fish")],
        intolerances: ["histamine"],
        intolerance_note: "aged cheese",
        cooking_time: "quick",
        budget: "tight",
        who_cooks: "rarely"
      }

      dates = MapSet.new(["2026-10-07"])

      block =
        Preferences.prompt_block(summary, dates, [%{food: "Feta", text: "max 2×/week"}], [
          "eggs boiled"
        ])

      assert block =~ "Loves: Eggs."
      refute block =~ "Loves: Eggs, Feta"
      assert block =~ "Willing to try: Lentils"
      assert block =~ "Never eats: Fish"
      assert block =~ "Histamine (aged cheese)"
      assert block =~ "tight food budget"
      assert block =~ "LIMIT (nutritionist): Feta — max 2×/week"
      assert block =~ "Nutritionist note: eggs boiled"
      assert block =~ "FASTING"
      assert block =~ "2026-10-07"
    end

    test "nothing to say → empty string" do
      assert Preferences.prompt_block(nil, MapSet.new()) == ""
    end
  end

  describe "fasting_errors/2" do
    setup do
      user = user_fixture()
      excluded = Categories.diet_category_ids(:vegan)
      veg_cat = Repo.all(Category) |> Enum.find(&(&1.id not in excluded))

      beef = categorized_ingredient("Ground Beef", hd(excluded))
      bean = categorized_ingredient("White beans", veg_cat.id)

      beef_recipe = recipe_fixture(user, %{title: "Beef stew", recipe_ingredients: [ri(beef)]})
      bean_recipe = recipe_fixture(user, %{title: "Fasolada", recipe_ingredients: [ri(bean)]})

      %{beef: beef, bean: bean, beef_recipe: beef_recipe, bean_recipe: bean_recipe}
    end

    test "rejects animal foods only on fasting dates", ctx do
      entries = [
        %{
          "date" => "2026-10-07",
          "slot" => "Lunch",
          "items" => [%{"recipe_id" => ctx.beef_recipe.id}]
        },
        %{
          "date" => "2026-10-07",
          "slot" => "Dinner",
          "items" => [%{"recipe_id" => ctx.bean_recipe.id}]
        },
        %{
          "date" => "2026-10-07",
          "slot" => "Morning Snack",
          "items" => [%{"ingredient_id" => ctx.beef.id}]
        },
        %{
          "date" => "2026-10-08",
          "slot" => "Lunch",
          "items" => [%{"recipe_id" => ctx.beef_recipe.id}]
        }
      ]

      errors = Preferences.fasting_errors(entries, MapSet.new(["2026-10-07"]))

      assert length(errors) == 2
      assert Enum.any?(errors, &(&1 =~ "2026-10-07 Lunch" and &1 =~ "fasting day"))
      assert Enum.any?(errors, &(&1 =~ "Morning Snack"))
      assert Preferences.fasting_errors(entries, MapSet.new()) == []
    end
  end

  describe "nutritionist drafts" do
    setup do
      pro = user_fixture()
      client = user_fixture()

      Repo.insert!(%Professionals.TutorClientAssignment{
        professional_id: pro.id,
        client_id: client.id
      })

      {:ok, _} = Accounts.update_food_safety(client.id, %{"allergens" => ["sesame"]})
      :ok = Accounts.set_food_preference(client.id, food("Feta").id, "love")
      %{pro: pro, client: client}
    end

    test "the client's answers stay out of the draft without health-data consent", ctx do
      acc = NutritionistMealPlanAgent.new_acc(ctx.pro.id, ctx.client.id)
      refute "tahini" in acc.guards.avoid_terms
      assert acc.context.food_preferences == nil
    end

    test "with consent the allergens are enforced and limits reach the brief", ctx do
      {:ok, _} =
        Professionals.grant_clinical_consent(
          ctx.client.id,
          Professionals.clinical_consent_version()
        )

      {:ok, _note} =
        Professionals.add_client_food_note(ctx.pro.id, ctx.client.id, %{
          "kind" => "limit",
          "preference_food_id" => food("Feta").id,
          "text" => "lipids"
        })

      acc = NutritionistMealPlanAgent.new_acc(ctx.pro.id, ctx.client.id)
      assert "tahini" in acc.guards.avoid_terms
      assert acc.context.food_preferences.loves == ["Feta"]
      assert acc.context.nutritionist_food_limits == [%{food: "Feta", text: "lipids"}]

      {record, _acc} = NutritionistMealPlanAgent.handle_tool("get_client_record", %{}, acc)
      refute Map.has_key?(record, :food_prefs_summary)
    end

    test "only the client's own nutritionist can add notes", ctx do
      stranger = user_fixture()

      assert {:error, :not_client} =
               Professionals.add_client_food_note(stranger.id, ctx.client.id, %{
                 "kind" => "note",
                 "text" => "x"
               })
    end
  end

  defp categorized_ingredient(name, category_id) do
    ing = ingredient_fixture(%{name: name})
    {:ok, ing} = ing |> Ecto.Changeset.change(category_id: category_id) |> Repo.update()
    ing
  end

  defp ri(ing),
    do: %{ingredient_id: ing.id, measurement_unit_id: ing.measurement_unit_id, quantity: 100}
end
