defmodule Mehungry.Professionals.PlanDraftReviewDataTest do
  @moduledoc """
  Worklist P1-09: what the nutritionist needs to judge an AI draft before
  approving it — each day's calories and macros (computed exactly as the
  client's calendar will once approved), links to the recipes, and undo of a
  removed meal.
  """
  use Mehungry.DataCase, async: true

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures, only: [recipe_fixture: 2]

  alias Mehungry.Professionals.{PlanDraft, PlanDrafts}
  alias Mehungry.Repo

  setup do
    pro = user_fixture()
    client = user_fixture()

    # 1,200 kcal for the whole recipe, which serves 4.
    recipe =
      pro
      |> recipe_fixture(%{})
      |> Ecto.Changeset.change(
        servings: 4,
        nutrients: %{
          "Energy" => %{"amount" => 1200.0},
          "Protein" => %{"amount" => 80.0},
          "Carbohydrates" => %{"amount" => 120.0},
          "Total Fat" => %{"amount" => 40.0}
        }
      )
      |> Repo.update!()

    draft =
      Repo.insert!(%PlanDraft{
        professional_id: pro.id,
        client_id: client.id,
        start_date: ~D[2099-03-02],
        status: "pending",
        entries: [
          %{
            "day_index" => 1,
            "meal_type" => "lunch",
            "items" => [%{"recipe_id" => recipe.id, "servings" => 2}]
          },
          %{
            "day_index" => 1,
            "meal_type" => "dinner",
            "items" => [%{"recipe_id" => recipe.id, "servings" => 1}]
          },
          %{
            "day_index" => 2,
            "meal_type" => "lunch",
            "items" => [%{"recipe_id" => recipe.id, "servings" => 1}]
          }
        ]
      })

    %{draft: draft, recipe: recipe}
  end

  test "each day's calories and macros scale the recipe by portions eaten", %{draft: draft} do
    nutrition = PlanDrafts.day_nutrition(draft)

    # Day 1: 2 + 1 portions of a 4-serving, 1,200 kcal recipe = 900 kcal.
    day1 = nutrition[~D[2099-03-02]]
    assert day1.energy_kcal == 900
    assert day1.protein_g == 60.0

    # Day 2: 1 portion = 300 kcal.
    assert nutrition[~D[2099-03-03]].energy_kcal == 300
  end

  test "the preview links each recipe", %{draft: draft, recipe: recipe} do
    [%{meals: [lunch | _]} | _] = PlanDrafts.preview(draft)
    assert lunch.recipe_ids == [recipe.id]
  end

  test "a removed meal can be put back where it was", %{draft: draft} do
    removed = PlanDrafts.raw_entry(draft, 1)
    {:ok, draft} = PlanDrafts.remove_entry(draft, 1)
    assert length(draft.entries) == 2

    {:ok, draft} = PlanDrafts.restore_entry(draft, 1, removed)
    assert Enum.at(draft.entries, 1) == removed
    assert PlanDrafts.day_nutrition(draft)[~D[2099-03-02]].energy_kcal == 900
  end
end
