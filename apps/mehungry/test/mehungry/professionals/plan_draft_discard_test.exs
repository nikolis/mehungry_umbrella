defmodule Mehungry.Professionals.PlanDraftDiscardTest do
  @moduledoc "Discarding a draft removes the adapted copies made only for it."
  use Mehungry.DataCase

  import Ecto.Query

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.Food.Recipe
  alias Mehungry.Professionals.PlanDrafts
  alias Mehungry.Repo

  test "an adapted copy no meal uses is deleted; one on the calendar stays" do
    pro = user_fixture()
    client = user_fixture()

    copy = fn ->
      client
      |> recipe_fixture()
      |> Ecto.Changeset.change(meal_only: true)
      |> Repo.update!()
    end

    unused = copy.()
    used = copy.()

    {:ok, _} =
      Mehungry.History.create_user_meal(%{
        user_id: client.id,
        title: "Lunch",
        start_dt: NaiveDateTime.new!(Date.utc_today(), ~T[00:00:00]),
        recipe_user_meals: [
          %{recipe_id: used.id, cooking: true, cooking_portions: 1, consume_portions: 1}
        ]
      })

    {:ok, draft} =
      PlanDrafts.save_pending(%{
        professional_id: pro.id,
        client_id: client.id,
        start_date: Date.beginning_of_week(Date.utc_today()),
        mode: :fill_gaps,
        entries: [
          %{
            day_index: 7,
            meal_type: "lunch",
            items: [
              %{recipe_id: unused.id, part: "main", cooking_portions: 1, servings: 1},
              %{recipe_id: used.id, part: "salad", cooking_portions: 1, servings: 1}
            ]
          }
        ]
      })

    {:ok, _} = PlanDrafts.discard(draft)

    refute Repo.get(Recipe, unused.id)
    assert Repo.get(Recipe, used.id)
  end

  test "removing a draft meal keeps its copy for Undo" do
    pro = user_fixture()
    client = user_fixture()

    copy = fn ->
      client |> recipe_fixture() |> Ecto.Changeset.change(meal_only: true) |> Repo.update!()
    end

    only_here = copy.()
    shared = copy.()

    item = fn r -> %{recipe_id: r.id, part: "main", cooking_portions: 1, servings: 1} end

    {:ok, draft} =
      PlanDrafts.save_pending(%{
        professional_id: pro.id,
        client_id: client.id,
        start_date: Date.beginning_of_week(Date.utc_today()),
        mode: :fill_gaps,
        entries: [
          %{day_index: 7, meal_type: "lunch", items: [item.(only_here), item.(shared)]},
          %{day_index: 7, meal_type: "dinner", items: [item.(shared)]}
        ]
      })

    # Removing keeps the copy (the review offers Undo); discarding cleans up.
    {:ok, draft} = PlanDrafts.remove_entry(draft, 0)
    assert Repo.get(Recipe, only_here.id)

    # Discarding deletes what the draft still lists; the removed meal's copy is
    # no longer listed, so it stays (hidden clutter, never deleted by guesswork).
    {:ok, _} = PlanDrafts.discard(draft)
    refute Repo.get(Recipe, shared.id)
    assert Repo.get(Recipe, only_here.id)
  end

  test "replace_recipe reports not_found when the recipe is no longer on that day" do
    pro = user_fixture()
    client = user_fixture()
    recipe = recipe_fixture(client)
    other = recipe_fixture(client)

    {:ok, draft} =
      PlanDrafts.save_pending(%{
        professional_id: pro.id,
        client_id: client.id,
        start_date: Date.beginning_of_week(Date.utc_today()),
        mode: :fill_gaps,
        entries: [
          %{
            day_index: 7,
            meal_type: "lunch",
            items: [%{recipe_id: recipe.id, part: "main", cooking_portions: 1, servings: 1}]
          }
        ]
      })

    assert {:error, :not_found} = PlanDrafts.replace_recipe(draft, 0, other.id, recipe.id)
  end

  test "a copy a saved blueprint or a published plan uses is never deleted" do
    client = user_fixture()

    copy = fn ->
      client |> recipe_fixture() |> Ecto.Changeset.change(meal_only: true) |> Repo.update!()
    end

    in_blueprint = copy.()
    in_published = copy.()

    {:ok, bp} =
      Mehungry.MealBlueprints.create_blueprint(
        Mehungry.MealBlueprints.default_blueprint_attrs(client.id, "Plan")
      )

    {:ok, plan} =
      Mehungry.MealBlueprints.create_plan(%{
        name: "Plan A",
        start_date: Date.utc_today(),
        status: "generating",
        blueprint_id: bp.id,
        user_id: client.id
      })

    Repo.insert_all("meal_blueprint_plan_meals", [
      %{
        blueprint_plan_id: plan.id,
        recipe_id: in_blueprint.id,
        day_index: 1,
        meal_type: "lunch",
        inserted_at: NaiveDateTime.utc_now(:second),
        updated_at: NaiveDateTime.utc_now(:second)
      }
    ])

    Repo.insert_all("published_meal_plans", [
      %{
        user_id: client.id,
        slug: "plan-#{System.unique_integer([:positive])}",
        title: "Week",
        days: [
          %{"meals" => [%{"items" => [%{"kind" => "recipe", "recipe_id" => in_published.id}]}]}
        ],
        inserted_at: NaiveDateTime.utc_now(:second),
        updated_at: NaiveDateTime.utc_now(:second)
      }
    ])

    Mehungry.Food.delete_unused_meal_copies([in_blueprint.id, in_published.id], client.id)

    assert Repo.get(Recipe, in_blueprint.id)
    assert Repo.get(Recipe, in_published.id)
  end
end
