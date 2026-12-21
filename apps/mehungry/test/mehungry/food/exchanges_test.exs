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

  test "equivalent grams count the same exchanges, rounded as portions are (D-11)" do
    # Two 25 g exchanges of one food are two 30 g exchanges of another.
    assert Exchanges.equivalent_grams(50.0, 25.0, 30.0) == 60.0
    assert Exchanges.equivalent_grams(25.0, 25.0, 12.0) == 12.0
    # Under 20 g to the gram, else to 5 g.
    assert Exchanges.equivalent_grams(12.5, 25.0, 35.0) == 18.0
    assert Exchanges.equivalent_grams(40.0, 30.0, 35.0) == 45.0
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

  describe "lists a dietitian trusts (5-G)" do
    test "cheese is a 30 g meat exchange; raw leafy vegetables are 1 cup" do
      feta = with_nutrients("Cheese, feta #{System.unique_integer()}", %{"Protein" => 14.2})

      spinach =
        with_nutrients("Spinach, raw #{System.unique_integer()}", %{
          "Carbohydrate, by difference" => 3.6
        })

      cottage =
        with_nutrients("Cheese, cottage, low fat #{System.unique_integer()}", %{"Protein" => 12.4})

      assert {:ok, %{portion_g: 30.0}} = Exchanges.add_food(feta.id, "meat_high")

      assert {:ok, %{portion_g: 30.0, measure_en: "1 cup"}} =
               Exchanges.add_food(spinach.id, "vegetables")

      # Cottage cheese stays computed from its protein (7 g at 12.4 g/100 g).
      assert {:ok, %{portion_g: 55.0}} = Exchanges.add_food(cottage.id, "meat_lean")
    end

    test "a name repeated in a group is listed once to nutritionists" do
      a = with_nutrients("Cheese, feta A", %{"Protein" => 14.0})
      b = with_nutrients("Cheese, feta B", %{"Protein" => 14.0})
      {:ok, first} = Exchanges.add_food(a.id, "meat_high", %{name_en: "Feta", name_el: "Φέτα"})
      {:ok, second} = Exchanges.add_food(b.id, "meat_high", %{name_en: "Feta", name_el: "Φέτα"})
      pro = Mehungry.AccountsFixtures.user_fixture()

      assert MapSet.member?(
               Exchanges.duplicate_ids(Exchanges.foods_by_group()["meat_high"]),
               second.id
             )

      assert [%{id: id}] = Exchanges.foods_by_group(pro.id)["meat_high"]
      assert id == first.id
    end

    test "a practice's own portion, then back to the standard" do
      bread = with_nutrients("Test bread", %{"Carbohydrate, by difference" => 50.0})
      {:ok, food} = Exchanges.add_food(bread.id, "starch", %{measure_en: "1 slice"})
      pro = Mehungry.AccountsFixtures.user_fixture()
      other = Mehungry.AccountsFixtures.user_fixture()

      {:ok, _} =
        Exchanges.set_practice_portion(pro.id, food.id, %{"portion_g" => "40", "measure_en" => ""})

      [mine] = Exchanges.foods_by_group(pro.id)["starch"]
      assert mine.portion_g == 40.0 and mine.measure_en == "1 slice"
      assert mine.standard.portion_g == 30.0
      assert [%{portion_g: 30.0, standard: nil}] = Exchanges.foods_by_group(other.id)["starch"]

      :ok = Exchanges.reset_practice_portion(pro.id, food.id)
      assert [%{portion_g: 30.0}] = Exchanges.foods_by_group(pro.id)["starch"]
    end

    test "a day split over the meals adds up; an unsplit group keeps its day" do
      {plan, meals} =
        Exchanges.normalize_split(%{
          "meals" => %{
            "breakfast" => %{"starch" => "2", "milk" => "1"},
            "lunch" => %{"starch" => "2,5"},
            "dinner" => %{"starch" => "0"}
          },
          "day" => %{"fruit" => "3", "starch" => "9"}
        })

      assert plan == %{"starch" => 4.5, "milk" => 1.0, "fruit" => 3.0}

      assert meals == %{
               "breakfast" => %{"starch" => 2.0, "milk" => 1.0},
               "lunch" => %{"starch" => 2.5}
             }

      # The old flat form still works.
      assert Exchanges.normalize_split(%{"starch" => "6"}) == {%{"starch" => 6.0}, %{}}
    end
  end

  test "the starter list adds the Greek staples, legumes in two groups, black olives standing in for Kalamata (6-B)" do
    with_nutrients("Kefir", %{"Carbohydrate, by difference" => 4.5})
    with_nutrients("Cheese, gruyere", %{"Protein" => 30.0})

    with_nutrients("Lentils, mature seeds, cooked, boiled, without salt", %{
      "Carbohydrate, by difference" => 20.0,
      "Protein" => 9.0
    })

    with_nutrients("Olives, black", %{"Total lipid (fat)" => 11.0})

    # The test database may hold other starter foods too; only ours are checked.
    {added, _missing} = Exchanges.seed_starter()
    assert added >= 5

    foods = Repo.all(Mehungry.Food.ExchangeFood)
    names = Map.new(foods, &{{&1.name_el, &1.group}, &1})

    assert names[{"Κεφίρ", "milk"}]
    assert names[{"Γραβιέρα", "meat_high"}].portion_g == 30.0
    assert names[{"Φακές, βρασμένες", "starch"}]
    assert names[{"Φακές, βρασμένες (+1 άμυλο)", "meat_lean"}]
    assert names[{"Ελιές Καλαμών", "fat"}]
  end

  describe "Greek dairy and measures (7-C)" do
    test "the milk group is a household portion: a pot of yogurt, a glass of milk or kefir" do
      yogurt =
        with_nutrients("Yogurt, Greek, plain, lowfat", %{
          "Carbohydrate, by difference" => 4.0,
          "Protein" => 10.0,
          "Total lipid (fat)" => 2.0
        })

      lactose_free =
        with_nutrients("Milk, lactose free, low fat (1%)", %{"Carbohydrate, by difference" => 5.0})

      kefir = with_nutrients("Kefir", %{"Carbohydrate, by difference" => 4.5})

      {added, _missing} = Exchanges.seed_starter()
      assert added >= 3

      by_ingredient = Map.new(Repo.all(Mehungry.Food.ExchangeFood), &{&1.ingredient_id, &1})

      # Not ~300 g, as 12 g of carbohydrate would make it.
      assert %{portion_g: 200.0, measure_el: "1 κεσεδάκι", name_el: "Γιαούρτι στραγγιστό 2%"} =
               by_ingredient[yogurt.id]

      assert %{portion_g: 250.0, measure_el: "1 ποτήρι"} = by_ingredient[lactose_free.id]
      assert %{portion_g: 250.0} = by_ingredient[kefir.id]

      assert Exchanges.household_portion?("Yogurt, Greek, plain, lowfat", "milk")
      refute Exchanges.household_portion?("Bread, white", "starch")
      assert Exchanges.portion_macros(yogurt.id, 200) == %{carbs: 8, protein: 20, fat: 4}
    end

    test "cooked foods are in grams in Greek, not cups; raw leafy greens keep the cup" do
      with_nutrients("Rice, white, cooked, no added fat", %{"Carbohydrate, by difference" => 28.0})

      with_nutrients("Spinach, raw", %{"Carbohydrate, by difference" => 3.6})

      Exchanges.seed_starter()
      foods = Map.new(Repo.all(Mehungry.Food.ExchangeFood), &{&1.name_el, &1})

      assert %{measure_el: nil, measure_en: "1/3 cup"} = foods["Ρύζι, μαγειρεμένο"]
      assert %{measure_el: "1 φλιτζάνι"} = foods["Σπανάκι, ωμό"]
    end
  end

  describe "a practice's own foods (8-G)" do
    setup do
      pro = Mehungry.AccountsFixtures.user_fixture()
      other = Mehungry.AccountsFixtures.user_fixture()
      apple = with_nutrients("Test apple", %{"Carbohydrate, by difference" => 14.0})
      banana = with_nutrients("Test banana", %{"Carbohydrate, by difference" => 23.0})
      {:ok, std_banana} = Exchanges.add_food(banana.id, "fruit")
      %{pro: pro, other: other, apple: apple, banana: banana, std_banana: std_banana}
    end

    defp names(by_group, group),
      do: by_group |> Map.get(group, []) |> Enum.map(& &1.ingredient_id)

    test "a practice adds a food only to its own lists", ctx do
      assert {:ok, own} = Exchanges.add_practice_food(ctx.pro.id, ctx.apple.id, "fruit")
      assert own.professional_id == ctx.pro.id

      assert ctx.apple.id in names(Exchanges.foods_by_group(ctx.pro.id), "fruit")
      refute ctx.apple.id in names(Exchanges.foods_by_group(ctx.other.id), "fruit")
      refute ctx.apple.id in names(Exchanges.foods_by_group(), "fruit")

      # The same food in the standard list doesn't block a practice copy, and
      # deleting is only for the practice's own.
      assert {:error, :not_found} = Exchanges.delete_practice_food(ctx.other.id, own.id)
      assert {:ok, _} = Exchanges.delete_practice_food(ctx.pro.id, own.id)
    end

    test "a practice removes a standard food (a low-potassium fruit list), and restores it",
         ctx do
      {:ok, _} = Exchanges.set_practice_hidden(ctx.pro.id, ctx.std_banana.id, true)

      refute ctx.banana.id in names(Exchanges.foods_by_group(ctx.pro.id), "fruit")
      assert ctx.banana.id in names(Exchanges.foods_by_group(ctx.other.id), "fruit")

      assert [%{hidden: true}] =
               Exchanges.foods_by_group(ctx.pro.id, include_hidden: true)["fruit"]

      assert Exchanges.lists_for(["fruit"], "en", ctx.pro.id) == []

      {:ok, _} = Exchanges.set_practice_hidden(ctx.pro.id, ctx.std_banana.id, false)
      assert ctx.banana.id in names(Exchanges.foods_by_group(ctx.pro.id), "fruit")
    end
  end
end
