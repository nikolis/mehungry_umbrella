defmodule Mehungry.Professionals.ClientSwapsTest do
  @moduledoc """
  Outside review D-11: a client swaps a food their nutritionist planned for an
  equivalent from the nutritionist's exchange lists.
  """
  use Mehungry.DataCase, async: false

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures, only: [ingredient_fixture: 1, measurement_unit_fixture: 0]

  alias Mehungry.Accounts
  alias Mehungry.Food.{Exchanges, IngredientNutrient, Nutrient, PreferenceFoods}
  alias Mehungry.History
  alias Mehungry.History.IngredientUserMeal
  alias Mehungry.Professionals
  alias Mehungry.Professionals.TutorClientAssignment
  alias Mehungry.Repo

  defp food(name, protein) do
    ingredient = ingredient_fixture(%{name: "#{name} #{System.unique_integer([:positive])}"})

    nutrient = Repo.get_by(Nutrient, name: "Protein") || Repo.insert!(%Nutrient{name: "Protein"})

    Repo.insert!(%IngredientNutrient{
      ingredient_id: ingredient.id,
      nutrient_id: nutrient.id,
      amount: protein
    })

    ingredient
  end

  defp listed(ingredient, group) do
    {:ok, _} = Exchanges.add_food(ingredient.id, group)
    ingredient
  end

  setup do
    pro = user_fixture()
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    {:ok, record} = Professionals.ensure_client_record(pro.id, client)
    {:ok, record} = Professionals.set_exchange_plan(record, %{"meat_lean" => "4"})
    gram = measurement_unit_fixture()

    # 7 g protein per exchange: chicken 31 g/100 g → 25 g, cod 23 → 30 g.
    chicken = "Chicken breast, roasted" |> food(31.0) |> listed("meat_lean")
    cod = "Cod, cooked" |> food(23.0) |> listed("meat_lean")
    ham = "Ham, sliced" |> food(20.0) |> listed("meat_lean")
    shrimp = "Shrimp, cooked" |> food(24.0) |> listed("meat_lean")
    egg = "Egg whites, cooked" |> food(11.0) |> listed("meat_lean")
    # Lentils count as protein and +1 starch: in two groups.
    lentils = "Lentils, boiled" |> food(9.0) |> listed("meat_lean")

    nutrient =
      Repo.get_by(Nutrient, name: "Carbohydrate, by difference") ||
        Repo.insert!(%Nutrient{name: "Carbohydrate, by difference"})

    Repo.insert!(%IngredientNutrient{
      ingredient_id: lentils.id,
      nutrient_id: nutrient.id,
      amount: 20.0
    })

    listed(lentils, "starch")

    %{
      pro: pro,
      client: client,
      record: record,
      gram: gram,
      chicken: chicken,
      cod: cod,
      ham: ham,
      shrimp: shrimp,
      egg: egg,
      lentils: lentils
    }
  end

  defp planned(ctx, ingredient, grams, opts \\ []) do
    date = Keyword.get(opts, :date, Date.add(Date.utc_today(), 1))
    at = NaiveDateTime.new!(date, ~T[13:00:00])

    {:ok, meal} =
      History.create_user_meal(
        %{
          user_id: Keyword.get(opts, :user_id, ctx.client.id),
          title: "Lunch",
          meal_type: "lunch",
          start_dt: at,
          end_dt: at,
          ingredient_user_meals: [
            %{ingredient_id: ingredient.id, measurement_unit_id: ctx.gram.id, quantity: grams}
          ]
        },
        added_by: Keyword.get(opts, :added_by, ctx.pro.id),
        meal_group_id: Keyword.get(opts, :meal_group_id)
      )

    meal = Repo.preload(meal, :ingredient_user_meals)
    {meal, hd(meal.ingredient_user_meals)}
  end

  defp option_ids({:ok, %{options: options}}), do: Enum.map(options, & &1.ingredient_id)

  test "the other foods of the group, in the amount that counts the same", ctx do
    {_meal, ium} = planned(ctx, ctx.chicken, 50.0)

    assert {:ok, %{item: item, group: "meat_lean", options: options, original: nil}} =
             Professionals.exchange_swap_options(ctx.client.id, ium.id)

    assert item.grams == 50.0
    cod = Enum.find(options, &(&1.ingredient_id == ctx.cod.id))
    # Two exchanges of chicken (2 × 25 g) are two of cod (2 × 30 g).
    assert cod.grams == 60.0
    refute ctx.chicken.id in Enum.map(options, & &1.ingredient_id)
  end

  test "a food in two groups is neither swappable nor offered", ctx do
    %{ingredient_ids: ids} = Professionals.exchange_swappable_ids(ctx.client.id)
    assert MapSet.member?(ids, ctx.chicken.id)
    refute MapSet.member?(ids, ctx.lentils.id)

    {_meal, ium} = planned(ctx, ctx.chicken, 50.0)

    refute ctx.lentils.id in option_ids(
             Professionals.exchange_swap_options(ctx.client.id, ium.id)
           )

    {_meal, lentil_ium} = planned(ctx, ctx.lentils, 100.0)

    assert {:error, :not_swappable} =
             Professionals.exchange_swap_options(ctx.client.id, lentil_ium.id)
  end

  describe "foods the plan keeps out are not offered" do
    test "a recorded allergy", ctx do
      {:ok, _} = Professionals.set_client_allergies(ctx.record, %{"allergens" => ["crustaceans"]})
      {_meal, ium} = planned(ctx, ctx.chicken, 50.0)

      ids = option_ids(Professionals.exchange_swap_options(ctx.client.id, ium.id))
      refute ctx.shrimp.id in ids
      assert ctx.cod.id in ids
    end

    test "a hard avoid food", ctx do
      {:ok, _} =
        Professionals.ClientFoodNotes.add_note(ctx.pro.id, ctx.client.id, %{
          "kind" => "avoid",
          "strength" => "hard",
          "text" => "cod"
        })

      {_meal, ium} = planned(ctx, ctx.chicken, 50.0)
      refute ctx.cod.id in option_ids(Professionals.exchange_swap_options(ctx.client.id, ium.id))
    end

    test "the client's own allergens and never foods", ctx do
      {:ok, _} = Accounts.FoodPreferences.update_safety(ctx.client.id, %{allergens: ["fish"]})
      eggs = Enum.find(PreferenceFoods.list_active(), &(&1.label_en == "Eggs"))
      :ok = Accounts.set_food_preference(ctx.client.id, eggs.id, "never")

      {_meal, ium} = planned(ctx, ctx.chicken, 50.0)
      ids = option_ids(Professionals.exchange_swap_options(ctx.client.id, ium.id))

      refute ctx.cod.id in ids
      refute ctx.egg.id in ids
      assert ctx.ham.id in ids
    end

    test "foods unsafe in pregnancy, in pregnancy mode", ctx do
      {:ok, _} =
        Professionals.create_intake(%{
          professional_client_id: ctx.record.id,
          assessed_on: Date.utc_today(),
          pregnancy_weeks: 20
        })

      {_meal, ium} = planned(ctx, ctx.chicken, 50.0)
      ids = option_ids(Professionals.exchange_swap_options(ctx.client.id, ium.id))
      refute ctx.ham.id in ids
      assert ctx.cod.id in ids
    end

    test "foods the dietary phase excludes", ctx do
      beans = "Beans, kidney, boiled" |> food(8.0) |> listed("meat_lean")
      {_meal, ium} = planned(ctx, ctx.chicken, 50.0)
      assert beans.id in option_ids(Professionals.exchange_swap_options(ctx.client.id, ium.id))

      {:ok, _} = Professionals.set_dietary_phase(ctx.record, "low_fodmap")
      refute beans.id in option_ids(Professionals.exchange_swap_options(ctx.client.id, ium.id))
    end
  end

  describe "who and when" do
    test "another user's food, a self-logged meal and a previous nutritionist's meal", ctx do
      stranger = user_fixture()
      {_meal, foreign} = planned(ctx, ctx.chicken, 50.0, user_id: stranger.id)
      assert {:error, :not_found} = Professionals.exchange_swap_options(ctx.client.id, foreign.id)

      assert {:error, :not_found} =
               Professionals.swap_planned_food(ctx.client.id, foreign.id, ctx.cod.id)

      {_meal, own} = planned(ctx, ctx.chicken, 50.0, added_by: ctx.client.id)
      assert {:error, :not_planned} = Professionals.exchange_swap_options(ctx.client.id, own.id)

      previous = user_fixture()
      {_meal, old} = planned(ctx, ctx.chicken, 50.0, added_by: previous.id)

      assert {:error, :not_planned} =
               Professionals.swap_planned_food(ctx.client.id, old.id, ctx.cod.id)
    end

    test "a past day, a file with no counts, a food not on the list", ctx do
      {_meal, past} = planned(ctx, ctx.chicken, 50.0, date: Date.add(Date.utc_today(), -1))

      assert {:error, :past_day} =
               Professionals.swap_planned_food(ctx.client.id, past.id, ctx.cod.id)

      {_meal, today} = planned(ctx, ctx.chicken, 50.0, date: Date.utc_today())
      stranger_food = food("Tofu", 12.0)

      assert {:error, :not_allowed} =
               Professionals.swap_planned_food(ctx.client.id, today.id, stranger_food.id)

      {:ok, _} = Professionals.set_exchange_plan(ctx.record, %{"meat_lean" => "0"})

      assert {:error, :not_swappable} =
               Professionals.exchange_swap_options(ctx.client.id, today.id)

      assert Professionals.exchange_swappable_ids(ctx.client.id) == %{
               professional_id: nil,
               ingredient_ids: MapSet.new()
             }
    end
  end

  describe "the swap" do
    test "puts the food in grams, keeps what was planned, marks the meal", ctx do
      group_id = Ecto.UUID.generate()
      {meal, ium} = planned(ctx, ctx.chicken, 50.0, meal_group_id: group_id)
      before = Repo.reload!(ium).nutrients

      Phoenix.PubSub.subscribe(Mehungry.PubSub, History.meals_topic(ctx.client.id))
      assert {:ok, _} = Professionals.swap_planned_food(ctx.client.id, ium.id, ctx.cod.id)
      assert_receive {:meals_changed, _}

      row = Repo.reload!(ium)
      assert row.ingredient_id == ctx.cod.id
      assert row.quantity == 60.0
      assert row.measurement_unit_id == ctx.gram.id
      assert %NaiveDateTime{} = row.swapped_at

      assert %{"ingredient_id" => chicken_id, "grams" => 50.0, "quantity" => 50.0} =
               row.swapped_from

      assert chicken_id == ctx.chicken.id
      assert row.swapped_from["name_en"] =~ "Chicken"
      # Nutrients follow the new food (protein 23 g/100 g × 60 g, not 31 × 50).
      refute row.nutrients == before

      meal = Repo.reload!(meal)
      assert %NaiveDateTime{} = meal.client_changed_at
      assert is_nil(meal.meal_group_id)
    end

    test "a second swap counts from the original; the original puts it back", ctx do
      {_meal, ium} = planned(ctx, ctx.chicken, 50.0)
      {:ok, _} = Professionals.swap_planned_food(ctx.client.id, ium.id, ctx.cod.id)
      {:ok, _} = Professionals.swap_planned_food(ctx.client.id, ium.id, ctx.ham.id)

      row = Repo.reload!(ium)
      assert row.ingredient_id == ctx.ham.id
      # Two exchanges: 2 × 35 g of ham.
      assert row.quantity == 70.0
      assert row.swapped_from["ingredient_id"] == ctx.chicken.id

      assert {:ok, %{original: %{ingredient_id: chicken_id, grams: 50.0}}} =
               Professionals.exchange_swap_options(ctx.client.id, ium.id)

      assert chicken_id == ctx.chicken.id

      {:ok, _} = Professionals.swap_planned_food(ctx.client.id, ium.id, ctx.chicken.id)
      row = Repo.reload!(ium)
      assert row.ingredient_id == ctx.chicken.id and row.quantity == 50.0
      assert is_nil(row.swapped_from) and is_nil(row.swapped_at)
    end

    test "undoing a food that was not swapped is not found", ctx do
      {_meal, ium} = planned(ctx, ctx.chicken, 50.0)
      assert {:error, :not_found} = History.unswap_ingredient_item(ctx.client.id, ium.id)
      # Picking the planned food itself is not a swap.
      assert {:error, :not_allowed} =
               Professionals.swap_planned_food(ctx.client.id, ium.id, ctx.chicken.id)
    end

    test "a new food by hand ends the swap; a new amount keeps it", ctx do
      {meal, ium} = planned(ctx, ctx.chicken, 50.0)
      {:ok, _} = Professionals.swap_planned_food(ctx.client.id, ium.id, ctx.cod.id)

      raw = History.get_user_meal_raw!(ctx.client.id, meal.id)

      {:ok, _} =
        History.update_user_meal(
          raw,
          %{"ingredient_user_meals" => %{"0" => %{"id" => ium.id, "quantity" => "90"}}},
          changed_by: ctx.client.id
        )

      assert %{"ingredient_id" => _} = Repo.reload!(ium).swapped_from

      raw = History.get_user_meal_raw!(ctx.client.id, meal.id)

      {:ok, _} =
        History.update_user_meal(
          raw,
          %{
            "ingredient_user_meals" => %{
              "0" => %{"id" => ium.id, "ingredient_id" => ctx.ham.id}
            }
          },
          changed_by: ctx.client.id
        )

      row = Repo.get!(IngredientUserMeal, ium.id)
      assert row.ingredient_id == ctx.ham.id
      assert is_nil(row.swapped_from) and is_nil(row.swapped_at)
    end
  end
end
