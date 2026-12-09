defmodule Mehungry.AI.Agents.ClientPlanRulesTest do
  @moduledoc """
  The clinical rules a nutritionist's AI draft follows (worklist P2-05): never the
  same dish twice in a day (no leftover dinners), both snacks every day, and the
  client's dietary phase.
  """
  use Mehungry.DataCase, async: false

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures, only: [recipe_fixture: 2, ingredient_fixture: 1]

  alias Mehungry.{Professionals, Repo}
  alias Mehungry.AI.Agents.{MealPlanCore, NutritionistMealPlanAgent}
  alias Mehungry.AI.Agents.MealPlanCore.Rules
  alias Mehungry.Professionals.{DietaryPhase, TutorClientAssignment}

  # Off in config/test.exs for the scripted worker tests; on here.
  setup do
    previous = Application.get_env(:mehungry, :client_plan_rules)
    Application.delete_env(:mehungry, :client_plan_rules)
    on_exit(fn -> Application.put_env(:mehungry, :client_plan_rules, previous) end)
  end

  defp cell(date, slot, items), do: %{"date" => date, "slot" => slot, "items" => items}
  defp recipe(id), do: %{"recipe_id" => id, "part" => "main"}

  describe "no repeated dish in a day" do
    @on %{rules: MapSet.new([:no_repeat_in_day]), recipe_meta: %{7 => %{title: "Fasolada"}}}

    test "the same recipe at Lunch and Dinner of one day is an error" do
      entries = [
        cell("2027-01-04", "Lunch", [recipe(7)]),
        cell("2027-01-04", "Dinner", [recipe(7)])
      ]

      assert [error] = Rules.errors(entries, @on)
      assert error =~ "2027-01-04: Fasolada is planned at Lunch and Dinner"
    end

    test "the same recipe on different days is fine; the rule is off for other plans" do
      entries = [
        cell("2027-01-04", "Lunch", [recipe(7)]),
        cell("2027-01-05", "Dinner", [recipe(7)])
      ]

      assert Rules.errors(entries, @on) == []

      same_day = [
        cell("2027-01-04", "Lunch", [recipe(7)]),
        cell("2027-01-04", "Dinner", [recipe(7)])
      ]

      assert Rules.errors(same_day, %{rules: MapSet.new()}) == []
    end

    test "the composition prompt drops leftovers when the rule is on" do
      assert MealPlanCore.composition_block(MapSet.new([:composition])) =~ "leftover_of"

      refute MealPlanCore.composition_block(MapSet.new([:composition, :no_repeat_in_day])) =~
               "leftover_of"
    end
  end

  describe "a nutritionist's draft" do
    setup do
      professional = user_fixture()
      client = user_fixture()
      Repo.insert!(%TutorClientAssignment{professional_id: professional.id, client_id: client.id})
      %{professional: professional, client: client}
    end

    test "runs with the client-plan rules on", %{professional: p, client: c} do
      acc = NutritionistMealPlanAgent.new_acc(p.id, c.id)
      assert MapSet.member?(acc.rules, :no_repeat_in_day)
      assert MapSet.member?(acc.rules, :snacks_required)
    end

    test "a leftover dinner is rejected", %{professional: p, client: c} do
      recipe = recipe_fixture(p, %{title: "bean stew"})
      today = Date.to_string(Date.utc_today())

      acc =
        p.id
        |> NutritionistMealPlanAgent.new_acc(c.id, start_date: Date.utc_today())
        |> Map.put(:offered, MapSet.new([recipe.id]))

      entries = [
        %{
          "date" => today,
          "slot" => "Lunch",
          "items" => [%{"recipe_id" => recipe.id, "part" => "main"}]
        },
        %{"date" => today, "slot" => "Dinner", "items" => [%{"leftover_of" => "Lunch"}]}
      ]

      {result, _acc} =
        NutritionistMealPlanAgent.handle_tool("submit_plan", %{"entries" => entries}, acc)

      refute result.success
      assert Enum.any?(result.errors, &(&1 =~ "never serves the same dish twice"))
    end

    test "a day without snacks is sent back, unless the snacks are already on the calendar",
         %{professional: p, client: c} do
      recipe = recipe_fixture(p, %{title: "porridge"})
      start = Date.utc_today()

      acc =
        p.id
        |> NutritionistMealPlanAgent.new_acc(c.id, start_date: Date.beginning_of_week(start))
        |> Map.put(:offered, MapSet.new([recipe.id]))
        # Only the snack rule under test.
        |> Map.put(:rules, MapSet.new([:snacks_required]))

      entries = [
        %{"date" => Date.to_string(start), "slot" => "Breakfast", "recipe_id" => recipe.id}
      ]

      {result, _} =
        NutritionistMealPlanAgent.handle_tool("submit_plan", %{"entries" => entries}, acc)

      refute result.success
      assert [error] = result.errors
      assert error =~ "#{start} Morning Snack, #{start} Afternoon Snack."

      # Only the planned day needs snacks; here they are already on the calendar.
      occupied =
        MapSet.new(["Morning Snack", "Afternoon Snack"], &{Date.to_string(start), &1})

      {result, _} =
        NutritionistMealPlanAgent.handle_tool(
          "submit_plan",
          %{"entries" => entries},
          Map.put(acc, :occupied_cells, occupied)
        )

      assert result.success
    end
  end

  describe "dietary phase" do
    test "low-residue names the foods to leave out, at word boundaries" do
      almonds = ingredient_fixture(%{name: "Nuts, almonds"})
      lentils = ingredient_fixture(%{name: "Lentils, raw"})
      cumin = ingredient_fixture(%{name: "Spices, cumin seed"})
      corn_oil = ingredient_fixture(%{name: "Corn oil for frying"})
      banana = ingredient_fixture(%{name: "Bananas, raw"})
      coconut = ingredient_fixture(%{name: "Coconut milk"})

      ids = MapSet.new(DietaryPhase.ingredient_ids("low_residue"))

      assert MapSet.member?(ids, almonds.id)
      assert MapSet.member?(ids, lentils.id)

      for kept <- [cumin, corn_oil, banana, coconut],
          do: refute(MapSet.member?(ids, kept.id), "#{kept.name} should stay")

      assert DietaryPhase.ingredient_ids(nil) == []
    end

    test "a food name is checked against the phase (for the client file's warnings)" do
      assert DietaryPhase.excludes?("low_residue", "lentils")
      assert DietaryPhase.excludes?("low_residue", "Nuts, almonds")
      refute DietaryPhase.excludes?("low_residue", "banana")
      assert DietaryPhase.excludes?("low_fodmap", "garlic")
      refute DietaryPhase.excludes?(nil, "garlic")
    end

    test "low-FODMAP covers peas, dried fruit, polyols and soft dairy, but keeps lactose-free" do
      for name <- [
            "Peas, green, frozen",
            "Soybeans, mature seeds",
            "Hummus, commercial",
            "Figs, dried",
            "Raisins, seedless",
            "Applesauce, canned",
            "Blackberries, raw",
            "Buttermilk, low fat",
            "Cheese, cottage",
            "Sorbitol",
            "Syrup, high-fructose corn",
            "Cabbage, savoy, raw"
          ],
          do: assert(DietaryPhase.excludes?("low_fodmap", name), "#{name} should be left out")

      for name <- [
            "Milk, lactose free",
            "Yogurt, lactose-free, plain",
            "Bananas, raw",
            "Oranges, raw",
            "Nuts, walnuts"
          ],
          do: refute(DietaryPhase.excludes?("low_fodmap", name), "#{name} should stay")

      milk = ingredient_fixture(%{name: "Milk, whole #{System.unique_integer()}"})
      lf = ingredient_fixture(%{name: "Milk, lactose free #{System.unique_integer()}"})
      ids = MapSet.new(DietaryPhase.ingredient_ids("low_fodmap"))
      assert MapSet.member?(ids, milk.id)
      refute MapSet.member?(ids, lf.id)
    end

    test "low-FODMAP title words drop legume, mushroom and apple dishes in English and Greek" do
      titles = [
        %{t: "Lentil Soup (Greek)"},
        %{t: "Black Bean Burrito"},
        %{t: "Ριζότο με Μανιτάρια"},
        %{t: "Μηλόπιτα"},
        %{t: "Φάβα Σαντορίνης"},
        %{t: "Pan-Seared Rib-Eye Steak"},
        %{t: "Μελιτζάνες ψητές"},
        %{t: "Pineapple salsa"}
      ]

      kept =
        MealPlanCore.reject_avoided_words(titles, DietaryPhase.title_terms("low_fodmap"), & &1.t)

      assert Enum.map(kept, & &1.t) ==
               ["Pan-Seared Rib-Eye Steak", "Μελιτζάνες ψητές", "Pineapple salsa"]
    end

    test "low-FODMAP drops big wheat dishes by title, unless gluten-free" do
      for title <- [
            "BBQ Chicken Pizza",
            "5 min eggs with pita bread",
            "Spaghetti bolognese",
            "Παστίτσιο",
            "Πίτσα μαργαρίτα",
            "Κουσκούς με λαχανικά"
          ],
          do:
            assert(DietaryPhase.title_dropped?("low_fodmap", title), "#{title} should be dropped")

      for title <- [
            "Gluten-free pizza",
            "Gluten free pasta with pesto",
            "Μακαρόνια χωρίς γλουτένη",
            "Pan-Seared Rib-Eye Steak",
            "Rice noodles with shrimp"
          ],
          do: refute(DietaryPhase.title_dropped?("low_fodmap", title), "#{title} should stay")

      # Wheat is not a low-residue rule, and no phase drops nothing.
      refute DietaryPhase.title_dropped?("low_residue", "BBQ Chicken Pizza")
      refute DietaryPhase.title_dropped?(nil, "BBQ Chicken Pizza")

      results = [
        %{title: "BBQ Chicken Pizza"},
        %{title: "Gluten-free pizza"},
        %{title: "Omelette"}
      ]

      assert results
             |> MealPlanCore.reject_by_title_rules(DietaryPhase.title_rules("low_fodmap"))
             |> Enum.map(& &1.title) == ["Gluten-free pizza", "Omelette"]

      # "Gluten-free" doesn't save a dish another phase word drops.
      assert [] ==
               MealPlanCore.reject_avoided_words(
                 [%{t: "Gluten-free garlic pizza"}],
                 DietaryPhase.title_terms("low_fodmap"),
                 & &1.t
               )
    end

    test "low-residue title words drop salads but not strawberries or broth" do
      titles = [
        %{t: "Greek salad"},
        %{t: "Σαλάτα χωριάτικη"},
        %{t: "Strawberry jam"},
        %{t: "Κοτόσουπα με ζωμό"}
      ]

      kept =
        MealPlanCore.reject_avoided_words(titles, DietaryPhase.title_terms("low_residue"), & &1.t)

      assert Enum.map(kept, & &1.t) == ["Strawberry jam", "Κοτόσουπα με ζωμό"]
    end

    test "the client's phase reaches the brief and the guards", %{} do
      professional = user_fixture()
      client = user_fixture()
      Repo.insert!(%TutorClientAssignment{professional_id: professional.id, client_id: client.id})
      almonds = ingredient_fixture(%{name: "Nuts, almonds"})

      {:ok, record} =
        Professionals.create_client_record(%{
          professional_id: professional.id,
          user_id: client.id,
          full_name: "Phase Client"
        })

      {:ok, _} = Professionals.set_dietary_phase(record, "low_residue")
      assert {:error, :unknown_phase} = Professionals.set_dietary_phase(record, "keto")

      acc = NutritionistMealPlanAgent.new_acc(professional.id, client.id)
      assert MapSet.member?(acc.guards.avoid_ingredient_ids, almonds.id)
      assert "salad" in acc.guards.avoid_word_terms

      {brief, _} = NutritionistMealPlanAgent.handle_tool("get_client_record", %{}, acc)
      assert brief.dietary_phase == "low_residue"
      assert brief.dietary_phase_excludes =~ "nuts"
      refute Map.has_key?(brief, :phase_title_terms)
    end
  end
end
