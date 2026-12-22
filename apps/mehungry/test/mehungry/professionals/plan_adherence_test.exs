defmodule Mehungry.Professionals.PlanAdherenceTest do
  @moduledoc """
  Outside review D-3: per week, how many of the meals the nutritionist planned
  (with a recipe, past days only) the client ticked "I ate this" in the app.
  """
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.History
  alias Mehungry.Professionals
  alias Mehungry.Professionals.TutorClientAssignment
  alias Mehungry.Repo

  # A Wednesday, so the current week has past days and a future.
  @today ~D[2026-12-16]
  @monday ~D[2026-12-14]

  setup do
    pro = user_fixture()
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    # The weeks are shown only with the client's health-data consent.
    {:ok, _} =
      Professionals.grant_clinical_consent(client.id, Professionals.clinical_consent_version())

    recipe = recipe_fixture(client, %{title: "Lentil soup"})
    salad = recipe_fixture(client, %{title: "Greek salad"})

    %{pro: pro, client: client, recipe: recipe, salad: salad}
  end

  defp meal(ctx, %NaiveDateTime{} = at, added_by, recipes, opts \\ []) do
    rums =
      Enum.map(recipes, fn r ->
        %{
          recipe_id: r.id,
          cooking: Keyword.get(opts, :cooking, true),
          cooking_portions: if(Keyword.get(opts, :cooking, true), do: 2, else: 0),
          consume_portions: 1
        }
      end)

    attrs = %{user_id: ctx.client.id, title: "Lunch", meal_type: "lunch", start_dt: at}

    attrs =
      if Keyword.get(opts, :ingredient_only, false),
        do: attrs,
        else: Map.put(attrs, :recipe_user_meals, rums)

    {:ok, meal} = History.create_user_meal(attrs, added_by: added_by)
    Repo.preload(meal, :recipe_user_meals)
  end

  defp at(date, time \\ ~T[12:00:00]), do: NaiveDateTime.new!(date, time)

  defp tick(meal, index \\ 0) do
    {:ok, _} = History.toggle_recipe_consumed(meal, Enum.at(meal.recipe_user_meals, index))
    meal
  end

  defp week(ctx, monday) do
    {:ok, %{weeks: weeks}} = Professionals.plan_adherence(ctx.pro.id, ctx.client.id, @today)
    Enum.find(weeks, &(&1.monday == monday))
  end

  test "only the nutritionist's own meals are counted", ctx do
    other = user_fixture()
    day = ~D[2026-12-14]

    meal(ctx, at(day), ctx.pro.id, [ctx.recipe]) |> tick()
    meal(ctx, at(day), ctx.client.id, [ctx.recipe]) |> tick()
    meal(ctx, at(day), other.id, [ctx.recipe]) |> tick()
    meal(ctx, at(day), nil, [ctx.recipe]) |> tick()

    assert %{planned: 1, eaten: 1} = week(ctx, @monday)
  end

  test "one ticked dish of two counts the meal once; an unticked meal is planned only", ctx do
    meal(ctx, at(~D[2026-12-14]), ctx.pro.id, [ctx.recipe, ctx.salad]) |> tick(1)
    meal(ctx, at(~D[2026-12-15]), ctx.pro.id, [ctx.recipe, ctx.salad])

    assert %{planned: 2, eaten: 1} = week(ctx, @monday)
  end

  test "a meal with both dishes ticked is counted once", ctx do
    m = meal(ctx, at(~D[2026-12-14]), ctx.pro.id, [ctx.recipe, ctx.salad])
    tick(m, 0)
    tick(m, 1)

    assert %{planned: 1, eaten: 1} = week(ctx, @monday)
  end

  test "a meal without a recipe is not counted", ctx do
    meal(ctx, at(~D[2026-12-14]), ctx.pro.id, [], ingredient_only: true)

    assert {:ok, %{any_planned?: false, any_eaten?: false}} =
             Professionals.plan_adherence(ctx.pro.id, ctx.client.id, @today)
  end

  test "a ticked leftover dinner counts", ctx do
    meal(ctx, at(~D[2026-12-14], ~T[19:00:00]), ctx.pro.id, [ctx.recipe], cooking: false)
    |> tick()

    assert %{planned: 1, eaten: 1} = week(ctx, @monday)
  end

  test "today and later days are left out, ticked or not; yesterday 23:59:59 is in", ctx do
    meal(ctx, at(~D[2026-12-15], ~T[23:59:59]), ctx.pro.id, [ctx.recipe]) |> tick()
    meal(ctx, at(@today, ~T[00:00:00]), ctx.pro.id, [ctx.recipe]) |> tick()
    meal(ctx, at(~D[2026-12-18]), ctx.pro.id, [ctx.recipe]) |> tick()

    assert %{planned: 1, eaten: 1, current?: true} = week(ctx, @monday)
  end

  test "eight weeks, newest first, zero-filled; Sunday and Monday fall in different weeks",
       ctx do
    # Sunday 13 Dec belongs to the week of 7 Dec; Monday 14 Dec to this week.
    meal(ctx, at(~D[2026-12-13], ~T[20:00:00]), ctx.pro.id, [ctx.recipe]) |> tick()
    meal(ctx, at(~D[2026-12-14], ~T[08:00:00]), ctx.pro.id, [ctx.recipe])
    # Older than the window (week of 19 Oct is the 9th back).
    meal(ctx, at(~D[2026-10-20]), ctx.pro.id, [ctx.recipe]) |> tick()

    {:ok, %{weeks: weeks, any_planned?: true, any_eaten?: true}} =
      Professionals.plan_adherence(ctx.pro.id, ctx.client.id, @today)

    assert length(weeks) == 8
    assert Enum.map(weeks, & &1.monday) == for(i <- 0..7, do: Date.add(@monday, -7 * i))
    assert [%{current?: true} | rest] = weeks
    assert Enum.all?(rest, &(&1.current? == false))

    assert %{planned: 1, eaten: 0} = Enum.at(weeks, 0)
    assert %{planned: 1, eaten: 1} = Enum.at(weeks, 1)
    assert Enum.all?(Enum.drop(weeks, 2), &(&1.planned == 0 and &1.eaten == 0))
  end

  test "a tick taken back is not counted", ctx do
    m = meal(ctx, at(~D[2026-12-14]), ctx.pro.id, [ctx.recipe])
    tick(m)
    tick(m)

    assert %{planned: 1, eaten: 0} = week(ctx, @monday)
  end

  test "only the nutritionist the client is assigned to can read it", ctx do
    other = user_fixture()
    meal(ctx, at(~D[2026-12-14]), ctx.pro.id, [ctx.recipe]) |> tick()

    assert :not_assigned = Professionals.plan_adherence(other.id, ctx.client.id, @today)

    {:ok, _} = Professionals.remove_client(ctx.pro.id, ctx.client.id)
    assert :not_assigned = Professionals.plan_adherence(ctx.pro.id, ctx.client.id, @today)
  end

  describe "without the client's health-data consent" do
    setup ctx do
      {:ok, _} = Professionals.withdraw_clinical_consent(ctx.client.id)
      :ok
    end

    test "no weeks; only whether this nutritionist planned something", ctx do
      meal(ctx, at(~D[2026-12-14]), ctx.pro.id, [ctx.recipe]) |> tick()

      assert {:consent_required, %{any_planned?: true} = info} =
               Professionals.plan_adherence(ctx.pro.id, ctx.client.id, @today)

      refute Map.has_key?(info, :weeks)
      refute Map.has_key?(info, :any_eaten?)
    end

    test "the client's own meals never make it planned", ctx do
      meal(ctx, at(~D[2026-12-14]), ctx.client.id, [ctx.recipe]) |> tick()

      assert {:consent_required, %{any_planned?: false}} =
               Professionals.plan_adherence(ctx.pro.id, ctx.client.id, @today)
    end

    test "consent given again shows the weeks", ctx do
      meal(ctx, at(~D[2026-12-14]), ctx.pro.id, [ctx.recipe]) |> tick()

      {:ok, _} =
        Professionals.grant_clinical_consent(
          ctx.client.id,
          Professionals.clinical_consent_version()
        )

      assert %{planned: 1, eaten: 1} = week(ctx, @monday)
    end

    test "still not for a nutritionist the client is not assigned to", ctx do
      assert :not_assigned =
               Professionals.plan_adherence(user_fixture().id, ctx.client.id, @today)
    end
  end
end
