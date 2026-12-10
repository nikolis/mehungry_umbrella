defmodule Mehungry.Professionals.AllergenMarksTest do
  @moduledoc """
  Worklist 7-B, core: each meal item is marked with the allergies it holds or as
  a low-lactose dairy food a lactose-intolerant client eats on purpose — on the
  calendar (by meal and item ref) and in a pending draft (by date, slot, label).
  """
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.Food.Allergens
  alias Mehungry.{History, Professionals, Repo}
  alias Mehungry.Professionals.{CalendarAllergens, ClientAllergies, PlanDraft, PlanDrafts}

  describe "low lactose" do
    test "strained yogurt, kefir and hard cheeses are low lactose; milk and cream are not" do
      assert Allergens.low_lactose_dairy?(["Yogurt, Greek, plain, lowfat"])
      assert Allergens.low_lactose_dairy?(["Γιαούρτι στραγγιστό 2%"])
      assert Allergens.low_lactose_dairy?(["Κεφίρ"])
      assert Allergens.low_lactose_dairy?(["Cheese, feta"])

      refute Allergens.low_lactose_dairy?(["Milk, reduced fat"])
      refute Allergens.low_lactose_dairy?(["Yogurt", "Milk, whole"])
      refute Allergens.low_lactose_dairy?(["Chicken breast"])
    end

    test "a lactose-free food passes a lactose intolerance but not a milk allergy" do
      lactose = %{allergens: [], intolerances: ["lactose"]}
      milk = %{allergens: ["milk"], intolerances: []}

      for name <- ["Milk, lactose free, low fat (1%)", "Γάλα χωρίς λακτόζη"] do
        assert ClientAllergies.codes_in_names([name], lactose) == [], name
        assert ClientAllergies.codes_in_names([name], milk) == ["milk"], name
      end

      assert ClientAllergies.codes_in_names(["Milk, whole"], lactose) == ["lactose"]
    end

    test "is marked only for a lactose intolerance without a milk allergy" do
      lactose = %{allergens: [], intolerances: ["lactose"]}

      assert ClientAllergies.item_mark(["Yogurt, Greek"], lactose) ==
               %{codes: [], low_lactose: true}

      assert ClientAllergies.item_mark(["Milk, whole"], lactose) ==
               %{codes: ["lactose"], low_lactose: false}

      assert %{codes: ["milk"], low_lactose: false} =
               ClientAllergies.item_mark(["Yogurt, Greek"], %{
                 allergens: ["milk"],
                 intolerances: ["lactose"]
               })

      assert ClientAllergies.item_mark(["Yogurt, Greek"], %{
               allergens: ["peanuts"],
               intolerances: []
             }) ==
               %{codes: [], low_lactose: false}
    end
  end

  describe "marks" do
    setup do
      pro = user_fixture()
      client = user_fixture()

      Repo.insert!(%Professionals.TutorClientAssignment{
        professional_id: pro.id,
        client_id: client.id
      })

      {:ok, record} = Professionals.ensure_client_record(pro.id, client)

      {:ok, _} =
        Professionals.set_client_allergies(record, %{
          "allergens" => ["peanuts"],
          "intolerances" => ["lactose"]
        })

      mu = measurement_unit_fixture()
      peanut = ingredient_fixture(%{name: "Peanuts, roasted #{System.unique_integer()}"})
      yogurt = ingredient_fixture(%{name: "Yogurt, Greek #{System.unique_integer()}"})

      salad =
        recipe_fixture(client, %{
          title: "Asian salad",
          recipe_ingredients: [
            %{ingredient_id: peanut.id, measurement_unit_id: mu.id, quantity: 30}
          ]
        })

      day = Date.add(Date.utc_today(), 2)

      {:ok, meal} =
        History.create_user_meal(%{
          user_id: client.id,
          title: "Lunch",
          meal_type: "lunch",
          start_dt: NaiveDateTime.new!(day, ~T[13:00:00]),
          end_dt: NaiveDateTime.new!(day, ~T[13:30:00]),
          recipe_user_meals: [%{recipe_id: salad.id, consume_portions: 1, cooking_portions: 1}],
          ingredient_user_meals: [
            %{ingredient_id: yogurt.id, measurement_unit_id: mu.id, quantity: 1}
          ]
        })

      %{pro: pro, client: client, day: day, meal: meal, salad: salad, yogurt: yogurt}
    end

    test "calendar items are marked by meal and ref; hits keep the allergies", ctx do
      allergies = Professionals.client_allergies(ctx.pro.id, ctx.client.id)
      marks = CalendarAllergens.marks_for(allergies, ctx.client.id, ctx.day, ctx.day)

      by_ref = Map.new(marks, &{&1.ref, &1})
      assert %{codes: ["peanuts"], meal_id: meal_id} = by_ref[{:recipe, ctx.salad.id}]
      assert meal_id == ctx.meal.id
      assert %{codes: [], low_lactose: true} = by_ref[{:ingredient, ctx.yogurt.id}]

      assert [%{item: "Asian salad"}] =
               CalendarAllergens.hits_for(allergies, ctx.client.id, ctx.day, ctx.day)

      assert CalendarAllergens.marks_by_meal(marks) == %{
               ctx.meal.id => %{codes: ["peanuts"], low_lactose: false}
             }
    end

    test "a draft's items are marked by date, slot and label", ctx do
      allergies = Professionals.client_allergies(ctx.pro.id, ctx.client.id)

      draft = %PlanDraft{
        start_date: ctx.day,
        entries: [
          %{
            "day_index" => 1,
            "meal_type" => "dinner",
            "items" => [%{"recipe_id" => ctx.salad.id, "servings" => 1}]
          },
          %{
            "day_index" => 1,
            "meal_type" => "breakfast",
            "items" => [%{"ingredient_id" => ctx.yogurt.id, "grams" => 150}]
          }
        ]
      }

      marks = draft |> PlanDrafts.item_marks(allergies) |> PlanDrafts.marks_by_item()

      assert %{codes: ["peanuts"]} = marks[{ctx.day, "dinner", "Asian salad"}]

      assert [%{codes: [], low_lactose: true}] =
               for({{_, "breakfast", _}, mark} <- marks, do: mark)

      # The hits gate approval: allergies only, same shape as before.
      assert [%{item: "Asian salad", codes: ["peanuts"]} = hit] =
               PlanDrafts.allergen_hits(draft, allergies)

      refute Map.has_key?(hit, :low_lactose)
    end
  end
end
