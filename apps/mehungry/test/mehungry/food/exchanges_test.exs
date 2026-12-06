defmodule Mehungry.Food.ExchangesTest do
  @moduledoc "Exchange lists (worklist Phase 4): portions from nutrients, plans and totals."
  use Mehungry.DataCase

  import Mehungry.FoodFixtures, only: [ingredient_fixture: 1]

  alias Mehungry.Food.{Exchanges, IngredientNutrient, Nutrient}
  alias Mehungry.Repo

  defp with_nutrients(name, per_100g) do
    ingredient = ingredient_fixture(%{name: name})

    for {nutrient_name, amount} <- per_100g do
      nutrient =
        Repo.get_by(Nutrient, name: nutrient_name) || Repo.insert!(%Nutrient{name: nutrient_name})

      Repo.insert!(%IngredientNutrient{
        ingredient_id: ingredient.id,
        nutrient_id: nutrient.id,
        amount: amount
      })
    end

    ingredient
  end

  test "a portion is the grams that give the group's anchor nutrient" do
    bread = with_nutrients("Test bread", %{"Carbohydrate, by difference" => 50.0})
    oil = with_nutrients("Test oil", %{"Total lipid (fat)" => 100.0})
    chicken = with_nutrients("Test chicken", %{"Protein" => 31.0})

    # 15 g carbs at 50 g/100 g → 30 g; 5 g fat at 100 g/100 g → 5 g; 7 g protein → 22.6 → 25 g.
    assert Exchanges.portion_g(bread.id, "starch") == 30.0
    assert Exchanges.portion_g(oil.id, "fat") == 5.0
    assert Exchanges.portion_g(chicken.id, "meat_lean") == 25.0
    # No carbs on record: no starch portion.
    assert Exchanges.portion_g(oil.id, "starch") == nil
  end

  test "foods are added with their portion and measures; no nutrients, no food" do
    bread = with_nutrients("Test bread", %{"Carbohydrate, by difference" => 50.0})
    plain = ingredient_fixture(%{name: "Test water"})

    assert {:ok, food} = Exchanges.add_food(bread.id, "starch", %{measure_en: "1 slice"})
    assert food.portion_g == 30.0 and food.measure_en == "1 slice"
    assert {:error, :no_nutrients} = Exchanges.add_food(plain.id, "starch")
    assert {:error, _} = Exchanges.add_food(bread.id, "starch")

    assert [%{group: "starch", foods: [%{name: "Test bread", portion_g: 30.0}]}] =
             Exchanges.lists_for(["starch", "fruit"])
  end

  test "a plan keeps known groups in half steps, and adds up" do
    plan =
      Exchanges.normalize_plan(%{"starch" => "6", "fruit" => "2,5", "milk" => "0", "x" => "3"})

    assert plan == %{"starch" => 6.0, "fruit" => 2.5}

    assert Exchanges.totals(plan) == %{
             kcal: 6 * 80 + 2.5 * 60,
             carbs: 6 * 15 + 2.5 * 15,
             protein: 6 * 3,
             fat: 6 * 1
           }
  end
end
