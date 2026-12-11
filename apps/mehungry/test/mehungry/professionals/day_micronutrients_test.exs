defmodule Mehungry.Professionals.DayMicronutrientsTest do
  @moduledoc """
  The Plan's "Vitamins & minerals": each day's vitamins and minerals against
  the client's EFSA reference (NRV without a sex, none for a child), missing
  data never read as 0.
  """
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures

  alias Mehungry.Food.MicronutrientReference, as: Reference
  alias Mehungry.{History, Repo}
  alias Mehungry.Professionals.{DayMicronutrients, NutrientLimits}
  alias Mehungry.Food.{IngredientNutrient, Nutrient, Recipe, RecipeIngredient}

  describe "the reference" do
    test "EFSA by sex and age" do
      man = Reference.for_person(%{sex: "male", age: 40})
      assert man.source == :efsa
      assert man.values.vitamin_c.amount == 110
      assert man.values.iron.amount == 11
      assert man.values.calcium.amount == 950
      assert man.values.zinc.amount == 11.7
      assert man.values.vitamin_d.upper == 100

      young = Reference.for_person(%{sex: "female", age: 22})
      assert young.values.calcium.amount == 1000
      assert young.values.iron.amount == 16
      assert young.profile.age_band == "18-24"

      # From 50 a woman's iron is the post-menopausal 11 mg.
      assert Reference.for_person(%{sex: "female", age: 55}).values.iron.amount == 11
    end

    test "pregnancy and breastfeeding" do
      pregnant = Reference.for_person(%{sex: "female", age: 30, pregnant?: true})
      assert pregnant.profile.state == :pregnant
      assert pregnant.values.folate.amount == 600
      assert pregnant.values.vitamin_c.amount == 105
      assert_in_delta pregnant.values.zinc.amount, 10.9, 0.001

      nursing = Reference.for_person(%{sex: "female", age: 30, breastfeeding?: true})
      assert nursing.values.vitamin_a.amount == 1300
      assert nursing.values.potassium.amount == 4000
      assert_in_delta nursing.values.zinc.amount, 12.2, 0.001

      # Pregnancy without a sex on the file is still a woman's reference.
      assert Reference.for_person(%{pregnant?: true}).source == :efsa
    end

    test "thiamin and niacin follow the energy target" do
      # 2000 kcal = 8.368 MJ.
      ref = Reference.for_person(%{sex: "male", age: 40, kcal: 2000})
      assert ref.values.thiamin.amount == 0.8
      assert ref.values.niacin.amount == 13.4
      assert Reference.for_person(%{sex: "male", age: 40}).values.thiamin.amount == 1.1
    end

    test "no sex: the EU NRV; a child: none" do
      nrv = Reference.for_person(%{age: 40})
      assert nrv.source == :nrv
      assert nrv.values.vitamin_d.amount == 5
      assert nrv.values.calcium.amount == 800
      assert nrv.values.sodium.amount == 2000

      assert Reference.for_person(%{sex: "female", age: 12}).source == :none
    end
  end

  defp food(user, name, grams, per_100g) do
    {:ok, _} =
      History.create_user_meal(%{
        user_id: user.id,
        title: "Lunch",
        meal_type: "lunch",
        start_dt: NaiveDateTime.new!(Date.utc_today(), ~T[12:00:00]),
        free_food_user_meals: [%{name: name, grams: grams, nutrients_per_100g: per_100g}]
      })
  end

  defp today_rows(user, reference) do
    today = Date.utc_today()

    user.id
    |> History.list_calendar_user_meals(today, today)
    |> History.format_user_meals(nil)
    |> DayMicronutrients.by_date()
    |> DayMicronutrients.days(reference)
    |> Map.fetch!(today)
  end

  defp row(day, key), do: Enum.find(day.rows, &(&1.key == key))

  test "a day's totals, statuses and the foods without data" do
    user = user_fixture()
    ref = Reference.for_person(%{sex: "female", age: 30})

    food(user, "Yogurt", 200.0, %{
      "Calcium" => %{"unit" => "mg", "amount" => 150.0},
      "Vitamin C" => %{"unit" => "mg", "amount" => 60.0},
      "Vitamin D" => %{"unit" => "µg", "amount" => 60.0},
      "Sodium" => %{"unit" => "mg", "amount" => 1200.0}
    })

    food(user, "Home bread", 100.0, %{"Vitamin C" => %{"unit" => "mg", "amount" => 0.0}})

    day = today_rows(user, ref)
    assert day.foods == 2

    # 300 mg of 950: low, but the bread has no calcium value — half the foods,
    # so the shortfall may be the data's.
    calcium = row(day, :calcium)
    assert_in_delta calcium.amount, 300.0, 0.01
    assert calcium.missing_foods == ["Home bread"]
    assert calcium.pct == 32
    assert calcium.status == :not_enough_data

    # 120 mg of 95: met, every food has a value.
    assert %{status: :met, missing: 0} = row(day, :vitamin_c)

    # 120 µg vitamin D is over the 100 µg upper limit, gaps or not.
    assert row(day, :vitamin_d).status == :over_upper

    # Sodium is a limit: 2,400 mg over 2,000.
    assert row(day, :sodium).status == :over_limit

    # Nothing has iron: no data, never 0 and never "low".
    assert %{status: :no_data, amount: nil} = row(day, :iron)
    assert day.low_count == 0
  end

  test "under 70% with full data is low; only the focus nutrients are reported" do
    user = user_fixture()

    food(user, "Orange", 100.0, %{
      "Vitamin C" => %{"unit" => "mg", "amount" => 40.0},
      "Calcium" => %{"unit" => "mg", "amount" => 40.0}
    })

    # A woman's default focus: iron, calcium, folate, vitamin D, magnesium.
    ref = Reference.for_person(%{sex: "female", age: 30})
    day = today_rows(user, ref)
    assert %{status: :low, pct: 42, focus?: false} = row(day, :vitamin_c)
    assert %{status: :low, focus?: true} = row(day, :calcium)
    assert day.low == [:calcium]

    # The nutritionist's own focus replaces it.
    day = today_rows(user, Reference.with_focus(ref, ["vitamin_c", "zinc"]))
    assert day.low == [:vitamin_c]
  end

  describe "the focus" do
    test "defaults by profile" do
      assert Reference.for_person(%{sex: "female", age: 30, pregnant?: true}).focus ==
               [:folate, :iron, :calcium, :vitamin_d, :vitamin_b12]

      assert Reference.for_person(%{sex: "female", age: 30, breastfeeding?: true}).focus ==
               [:calcium, :vitamin_d, :vitamin_a, :vitamin_b12, :folate]

      assert Reference.for_person(%{sex: "female", age: 30}).focus ==
               [:iron, :calcium, :folate, :vitamin_d, :magnesium]

      ref = Reference.for_person(%{sex: "male", age: 30})
      assert ref.focus == [:calcium, :vitamin_d, :magnesium, :potassium, :folate]
      refute ref.focus_chosen?
    end

    test "known nutrients, any number; nil is the default" do
      assert Reference.normalize_focus(
               ~w(iron iron bogus zinc calcium folate vitamin_d magnesium)
             ) ==
               ~w(iron zinc calcium folate vitamin_d magnesium)

      assert Reference.normalize_focus(nil) == nil

      ref = Reference.for_person(%{sex: "male", age: 30})
      assert %{focus: [], focus_chosen?: true} = Reference.with_focus(ref, [])
      assert %{focus_chosen?: false} = Reference.with_focus(ref, nil)
    end
  end

  test "a child's day has amounts and no reference" do
    user = user_fixture()
    food(user, "Orange", 100.0, %{"Vitamin C" => %{"unit" => "mg", "amount" => 40.0}})

    day = today_rows(user, Reference.for_person(%{sex: "female", age: 9}))
    assert %{status: :no_reference, pct: nil, amount: amount} = row(day, :vitamin_c)
    assert_in_delta amount, 40.0, 0.01
  end

  test "a recipe misses a nutrient when one ingredient has no value, by raw USDA name" do
    user = user_fixture()
    thiamin = Repo.insert!(%Nutrient{name: "Thiamin"})
    sodium = Repo.insert!(%Nutrient{name: "Sodium, Na"})
    flour = Mehungry.FoodFixtures.ingredient_fixture(%{name: "Flour"})
    salt = Mehungry.FoodFixtures.ingredient_fixture(%{name: "Salt"})

    Repo.insert!(%IngredientNutrient{
      ingredient_id: flour.id,
      nutrient_id: thiamin.id,
      amount: 0.8
    })

    Repo.insert!(%IngredientNutrient{
      ingredient_id: flour.id,
      nutrient_id: sodium.id,
      amount: 2.0
    })

    Repo.insert!(%IngredientNutrient{
      ingredient_id: salt.id,
      nutrient_id: sodium.id,
      amount: 38_000.0
    })

    recipe = Repo.insert!(%Recipe{title: "Bread", user_id: user.id, servings: 1})

    for i <- [flour, salt],
        do:
          Repo.insert!(%RecipeIngredient{
            recipe_id: recipe.id,
            ingredient_id: i.id,
            quantity: 1.0
          })

    missing = NutrientLimits.recipes_missing([recipe.id], Reference.tracked())[recipe.id]

    # Salt has no thiamin; both have sodium.
    assert :thiamin in missing
    refute :sodium in missing
  end

  test "stored trees' long unit names convert; a non-mass unit is no value" do
    tree = %{
      "Minerals" => %{
        "name" => "Minerals",
        "children" => [
          %{"name" => "Calcium", "amount" => 230.0, "measurement_unit" => "milligram"},
          %{"name" => "Selenium", "amount" => 0.02, "measurement_unit" => "milligram"}
        ]
      },
      "Vitamins" => %{
        "name" => "Vitamins",
        "children" => [
          %{"name" => "Vitamin D", "amount" => 3.0, "measurement_unit" => "microgram"},
          %{"name" => "Vitamin A", "amount" => 300.0, "measurement_unit" => "IU"}
        ]
      },
      "Protein" => %{"name" => "Protein", "amount" => 12.0, "measurement_unit" => "grammar"}
    }

    amounts = NutrientLimits.amounts(tree, Reference.tracked())
    assert_in_delta amounts.calcium, 230.0, 0.001
    assert_in_delta amounts.selenium, 20.0, 0.001
    assert_in_delta amounts.vitamin_d, 3.0, 0.001
    assert amounts.vitamin_a == nil

    assert_in_delta NutrientLimits.amounts(tree).protein, 12.0, 0.001
  end

  describe "the nutritionist's own limits" do
    test "replace the EFSA values and become limits" do
      ref =
        %{sex: "male", age: 60}
        |> Reference.for_person()
        |> Reference.with_client_limits(
          %{sodium: 2300, potassium: 2500, phosphorus: nil},
          "renal_ckd"
        )

      assert ref.client_limits == [:sodium, :potassium]
      assert ref.phase == "renal_ckd"
      assert %{amount: 2500, kind: :limit, set_by: :nutritionist} = ref.values.potassium
      assert %{amount: 2300, kind: :limit, set_by: :nutritionist} = ref.values.sodium
      # No limit set: EFSA stays.
      assert %{amount: 550, kind: :target, set_by: :efsa} = ref.values.phosphorus
    end

    test "a child's limit applies though adult references don't" do
      ref =
        %{sex: "female", age: 10}
        |> Reference.for_person()
        |> Reference.with_client_limits(%{potassium: 2000})

      assert ref.source == :none
      assert Map.keys(ref.values) == [:potassium]
    end

    test "over a client limit is flagged; under it is fine" do
      user = user_fixture()

      food(user, "Banana", 600.0, %{
        "Potassium" => %{"unit" => "mg", "amount" => 360.0},
        "Phosphorus" => %{"unit" => "mg", "amount" => 22.0}
      })

      ref =
        %{sex: "male", age: 60}
        |> Reference.for_person()
        |> Reference.with_client_limits(%{potassium: 2000, phosphorus: 800})

      day = today_rows(user, ref)
      # 2,160 mg potassium over the 2,000 mg limit.
      assert %{status: :over_limit, limit?: true} = row(day, :potassium)
      assert %{status: :limit_ok} = row(day, :phosphorus)
      # A limit is not a target: never counted as "low".
      assert day.low_count == 0
    end

    test "come from the client file", %{} do
      pro = user_fixture()
      client = user_fixture()

      {:ok, record} =
        Mehungry.Professionals.create_client_record(%{
          professional_id: pro.id,
          user_id: client.id,
          full_name: "Renal"
        })

      {:ok, _} = Mehungry.Professionals.set_dietary_phase(record, "renal_ckd")

      {:ok, _} =
        Mehungry.Professionals.set_nutrient_limits(Repo.reload!(record), %{
          "sodium_mg" => "2000",
          "potassium_mg" => "2400"
        })

      ref = DayMicronutrients.reference_for_client(pro.id, client.id)
      assert ref.values.potassium.amount == 2400.0
      assert ref.values.sodium.set_by == :nutritionist
      assert ref.phase == "renal_ckd"
    end
  end
end
