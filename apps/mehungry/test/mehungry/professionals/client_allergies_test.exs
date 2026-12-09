defmodule Mehungry.Professionals.ClientAllergiesTest do
  @moduledoc """
  Worklist 5-B: the allergies a nutritionist records on the client file reach
  every AI draft (with or without the client's consent), are checked against
  each recipe's ingredients, flag a draft that holds one, and free text that
  names no known allergen is reported as not checked.
  """
  use Mehungry.DataCase
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.AI.Agents.MealPlanCore
  alias Mehungry.Food.Allergens
  alias Mehungry.ObanWorkers.ClientConnectionMailerWorker
  alias Mehungry.Professionals

  alias Mehungry.Professionals.{
    ClientAllergies,
    ClientMealContext,
    PlanDraft,
    PlanDrafts,
    TutorClientAssignment
  }

  alias Mehungry.Repo

  describe "allergens named in free text" do
    test "the planner's words, labels and common names are found" do
      assert Allergens.codes_in_text("Peanut allergy (anaphylaxis, carries EpiPen)") ==
               {["peanuts"], []}

      assert {allergens, []} = Allergens.codes_in_text("Shellfish")
      assert "crustaceans" in allergens and "molluscs" in allergens

      assert Allergens.codes_in_text("αλλεργία στο σουσάμι") == {["sesame"], []}
      assert Allergens.codes_in_text("Coeliac disease") == {[], ["gluten_coeliac"]}
      assert Allergens.codes_in_text("kiwi") == {[], []}
    end

    test "tree nuts include mixed and Brazil nuts; Greek φιστίκια count as peanuts too" do
      names = ["Nuts, mixed nuts, dry roasted", "Nuts, brazilnuts, dried", "Pine nut pesto"]
      assert [{"nuts", hits}] = Allergens.codes_in_names(names, ["nuts"])
      assert length(hits) == 3

      {allergens, []} = Allergens.codes_in_text("αλλεργία στα φιστίκια")
      assert "peanuts" in allergens and "nuts" in allergens
      {allergens, []} = Allergens.codes_in_text("φυστίκια")
      assert "peanuts" in allergens

      assert [{"peanuts", _}] = Allergens.codes_in_names(["Φιστίκια ψημένα"], ["peanuts"])
    end

    test "names are matched against allergen terms" do
      assert [{"peanuts", ["Oil, peanut"]}] =
               Allergens.codes_in_names(["Rice, white", "Oil, peanut"], ["peanuts", "fish"])
    end
  end

  describe "for_file/2" do
    test "ticked codes, codes found in the notes and intake, and what can't be checked" do
      record = %{
        allergens: ["milk"],
        intolerances: [],
        allergy_notes: "kiwi; sesame seeds; anaphylaxis, carries an EpiPen"
      }

      intake = %{
        details: %{
          "allergies" => "Peanut allergy (anaphylaxis, carries EpiPen), none",
          "food_intolerances" => "-"
        }
      }

      allergies = ClientAllergies.for_file(record, intake)

      assert Enum.sort(allergies.allergens) == ~w(milk peanuts sesame)
      assert allergies.recorded_allergens == ["milk"]
      assert allergies.unchecked == ["kiwi"]
    end

    test "a severity word doesn't hide an unknown food, nor a known one hide the next" do
      allergies =
        ClientAllergies.for_file(
          %{
            allergens: [],
            intolerances: [],
            allergy_notes: "Kiwi (severe reaction); milk and mango"
          },
          nil
        )

      assert allergies.unchecked == ["Kiwi (severe reaction)", "mango"]
      assert allergies.unchecked_terms == ["kiwi", "mango"]
      assert "milk" in allergies.allergens
      assert "kiwi" in ClientAllergies.guard_terms(allergies)

      only_reaction =
        ClientAllergies.for_file(
          %{allergens: [], intolerances: [], allergy_notes: "anaphylaxis, carries an EpiPen"},
          nil
        )

      assert only_reaction.unchecked == []
    end

    test "no file, no allergies" do
      assert ClientAllergies.none?(ClientAllergies.for_file(nil, nil))
    end
  end

  describe "the AI draft" do
    setup do
      pro = user_fixture()
      client = user_fixture()
      Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
      {:ok, record} = Professionals.ensure_client_record(pro.id, client)
      %{pro: pro, client: client, record: record}
    end

    test "the nutritionist's allergies are enforced without the client's consent", ctx do
      refute Professionals.clinical_consent_granted?(ctx.client.id)
      {:ok, _} = Professionals.set_client_allergies(ctx.record, %{"allergens" => ["peanuts"]})

      context = ClientMealContext.resolve(ctx.pro.id, ctx.client.id)

      assert context.allergies == ["Peanuts"]
      assert "peanut" in context.allergen_terms
    end

    test "a recipe whose ingredients hold the allergen is dropped, whatever its title", ctx do
      peanut = ingredient_fixture(%{name: "Peanuts, roasted #{System.unique_integer()}"})
      mu = measurement_unit_fixture()

      salad =
        recipe_fixture(ctx.pro, %{
          title: "Asian salad",
          recipe_ingredients: [
            %{ingredient_id: peanut.id, measurement_unit_id: mu.id, quantity: 30}
          ]
        })

      plain = recipe_fixture(ctx.pro, %{title: "Plain rice"})

      kept =
        MealPlanCore.reject_recipes_with_allergens(
          [%{recipe_id: salad.id}, %{recipe_id: plain.id}],
          Allergens.guard_terms(["peanuts"])
        )

      assert kept == [%{recipe_id: plain.id}]

      guards =
        MealPlanCore.guards(catalog: :public, allergen_terms: Allergens.guard_terms(["peanuts"]))

      assert "peanut" in guards.avoid_terms
    end

    test "a draft holding an allergen is flagged", ctx do
      peanut = ingredient_fixture(%{name: "Peanut butter #{System.unique_integer()}"})
      mu = measurement_unit_fixture()

      recipe =
        recipe_fixture(ctx.pro, %{
          title: "Satay bowl",
          recipe_ingredients: [
            %{ingredient_id: peanut.id, measurement_unit_id: mu.id, quantity: 30}
          ]
        })

      draft =
        Repo.insert!(%PlanDraft{
          professional_id: ctx.pro.id,
          client_id: ctx.client.id,
          start_date: ~D[2099-03-02],
          status: "pending",
          entries: [
            %{
              "day_index" => 2,
              "meal_type" => "lunch",
              "items" => [%{"recipe_id" => recipe.id, "servings" => 1}]
            }
          ]
        })

      {:ok, _} = Professionals.set_client_allergies(ctx.record, %{"allergens" => ["peanuts"]})
      allergies = ClientMealContext.enforced_allergies(ctx.pro.id, ctx.client.id)

      assert [%{date: ~D[2099-03-03], meal_type: "lunch", item: "Satay bowl", codes: codes}] =
               PlanDrafts.allergen_hits(draft, allergies)

      # "Peanut butter" also reads as milk ("butter") — strict on purpose.
      assert "peanuts" in codes

      assert PlanDrafts.allergen_hits(draft, ClientAllergies.for_file(nil, nil)) == []
    end

    test "a dish named with a free-text food is flagged and kept out of searches", ctx do
      recipe = recipe_fixture(ctx.pro, %{title: "Kiwi smoothie"})

      draft =
        Repo.insert!(%PlanDraft{
          professional_id: ctx.pro.id,
          client_id: ctx.client.id,
          start_date: ~D[2099-03-02],
          status: "pending",
          entries: [
            %{
              "day_index" => 1,
              "meal_type" => "breakfast",
              "items" => [%{"recipe_id" => recipe.id, "servings" => 1}]
            }
          ]
        })

      {:ok, _} = Professionals.set_client_allergies(ctx.record, %{"allergy_notes" => "kiwi"})
      allergies = ClientMealContext.enforced_allergies(ctx.pro.id, ctx.client.id)

      assert [%{item: "Kiwi smoothie", codes: ["kiwi"]}] =
               PlanDrafts.allergen_hits(draft, allergies)

      assert "kiwi" in ClientMealContext.resolve(ctx.pro.id, ctx.client.id).allergen_terms
    end

    test "unknown codes are refused", ctx do
      assert {:error, _} = Professionals.set_client_allergies(ctx.record, %{"allergens" => ["x"]})
    end
  end

  describe "request_clinical_consent/2" do
    setup do
      %{pro: user_fixture(), client: user_fixture()}
    end

    test "a client is notified and emailed", ctx do
      Repo.insert!(%TutorClientAssignment{professional_id: ctx.pro.id, client_id: ctx.client.id})

      assert {:ok, _job} = Professionals.request_clinical_consent(ctx.pro.id, ctx.client.id)

      assert_enqueued(
        worker: ClientConnectionMailerWorker,
        args: %{"kind" => "consent", "client_id" => ctx.client.id}
      )

      assert [%{type: "consent_requested"}] = Mehungry.Notifications.list(ctx.client.id)

      # Once a day: asking again right away sends nothing more.
      assert {:error, :recently_requested} =
               Professionals.request_clinical_consent(ctx.pro.id, ctx.client.id)

      assert length(Mehungry.Notifications.list(ctx.client.id)) == 1
    end

    test "not for a stranger, or someone who already consented", ctx do
      assert {:error, :not_client} =
               Professionals.request_clinical_consent(ctx.pro.id, ctx.client.id)

      Repo.insert!(%TutorClientAssignment{professional_id: ctx.pro.id, client_id: ctx.client.id})

      {:ok, _} =
        Professionals.grant_clinical_consent(
          ctx.client.id,
          Professionals.clinical_consent_version()
        )

      assert {:error, :already_granted} =
               Professionals.request_clinical_consent(ctx.pro.id, ctx.client.id)
    end
  end
end
