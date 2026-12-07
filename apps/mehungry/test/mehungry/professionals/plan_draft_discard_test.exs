defmodule Mehungry.Professionals.PlanDraftDiscardTest do
  @moduledoc "Discarding a draft removes the adapted copies made only for it."
  use Mehungry.DataCase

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

  test "removing a draft meal deletes its copy, unless another meal of the draft uses it" do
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

    {:ok, _} = PlanDrafts.remove_entry(draft, 0)

    refute Repo.get(Recipe, only_here.id)
    assert Repo.get(Recipe, shared.id)
  end
end
