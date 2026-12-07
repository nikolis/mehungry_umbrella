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

  test "removing a draft meal keeps its copy for Undo; the sweep cleans it up later" do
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
    # no longer listed and is left to the daily sweep.
    {:ok, _} = PlanDrafts.discard(draft)
    refute Repo.get(Recipe, shared.id)

    Repo.update_all(
      from(r in Recipe, where: r.id == ^only_here.id),
      set: [inserted_at: ~N[2020-01-01 00:00:00]]
    )

    Mehungry.Food.sweep_unused_meal_copies()
    refute Repo.get(Recipe, only_here.id)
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

  test "the daily sweep deletes old unused meal copies, keeping used and pending ones" do
    client = user_fixture()

    old =
      NaiveDateTime.add(NaiveDateTime.utc_now(), -3 * 86_400) |> NaiveDateTime.truncate(:second)

    copy = fn ->
      client
      |> recipe_fixture()
      |> Ecto.Changeset.change(meal_only: true, inserted_at: old)
      |> Repo.update!()
    end

    unused = copy.()
    on_meal = copy.()
    in_draft = copy.()
    fresh = client |> recipe_fixture() |> Ecto.Changeset.change(meal_only: true) |> Repo.update!()

    {:ok, _} =
      Mehungry.History.create_user_meal(%{
        user_id: client.id,
        title: "Lunch",
        start_dt: NaiveDateTime.new!(Date.utc_today(), ~T[00:00:00]),
        recipe_user_meals: [
          %{recipe_id: on_meal.id, cooking: true, cooking_portions: 1, consume_portions: 1}
        ]
      })

    {:ok, _} =
      PlanDrafts.save_pending(%{
        professional_id: user_fixture().id,
        client_id: client.id,
        start_date: Date.beginning_of_week(Date.utc_today()),
        mode: :fill_gaps,
        entries: [
          %{
            day_index: 7,
            meal_type: "lunch",
            items: [%{recipe_id: in_draft.id, part: "main", cooking_portions: 1, servings: 1}]
          }
        ]
      })

    assert Mehungry.Food.sweep_unused_meal_copies() >= 1

    refute Repo.get(Recipe, unused.id)
    assert Repo.get(Recipe, on_meal.id)
    assert Repo.get(Recipe, in_draft.id)
    assert Repo.get(Recipe, fresh.id)
  end
end
