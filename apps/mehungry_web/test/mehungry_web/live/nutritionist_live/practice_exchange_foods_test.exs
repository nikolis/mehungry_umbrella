defmodule MehungryWeb.NutritionistLive.PracticeExchangeFoodsTest do
  @moduledoc """
  Worklist 8-G: a nutritionist adds and removes exchange foods on their own
  lists (adding was admin-only), e.g. to build a low-potassium fruit list.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.Food.{Exchanges, IngredientNutrient, Nutrient}
  alias Mehungry.{Repo, Subscriptions}

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(pro.id)

    nutrient =
      Repo.get_by(Nutrient, name: "Carbohydrate, by difference") ||
        Repo.insert!(%Nutrient{name: "Carbohydrate, by difference"})

    banana = Mehungry.FoodFixtures.ingredient_fixture(%{name: "Bananas, raw"})
    apple = Mehungry.FoodFixtures.ingredient_fixture(%{name: "Apples, raw"})

    for {i, carbs} <- [{banana, 23.0}, {apple, 14.0}],
        do:
          Repo.insert!(%IngredientNutrient{
            ingredient_id: i.id,
            nutrient_id: nutrient.id,
            amount: carbs
          })

    {:ok, std} = Exchanges.add_food(banana.id, "fruit")
    %{conn: log_in_user(conn, pro), pro: pro, std: std, apple: apple}
  end

  test "remove a standard food, restore it, and add one of your own", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/exchange-lists")

    view |> element("#hide-food-#{ctx.std.id}") |> render_click()
    assert render(view) =~ "removed from your lists"
    refute Enum.any?(Exchanges.foods_by_group(ctx.pro.id)["fruit"] || [])

    view |> element("#exchange-food-#{ctx.std.id} button", "Restore") |> render_click()
    assert [_] = Exchanges.foods_by_group(ctx.pro.id)["fruit"]

    view |> form("#exchange-add", group: "fruit", term: "Apples") |> render_change()

    view
    |> element("#exchange-results button[phx-value-id=\"#{ctx.apple.id}\"]")
    |> render_click()

    assert render(view) =~ "yours"

    assert ctx.apple.id in Enum.map(
             Exchanges.foods_by_group(ctx.pro.id)["fruit"],
             & &1.ingredient_id
           )

    refute ctx.apple.id in Enum.map(Exchanges.foods_by_group()["fruit"], & &1.ingredient_id)
  end
end
