defmodule MehungryWeb.CalendarMixedMealSaveTest do
  @moduledoc """
  A meal with a recipe picked on the Recipe tab and an ingredient picked on the
  Ingredient tab keeps both. The closed tab used to be removed from the form,
  so only the open tab's rows were submitted and the recipe was silently lost.
  """
  use MehungryWeb.ConnCase

  import Mehungry.FoodFixtures
  import Phoenix.LiveViewTest
  import Ecto.Query

  setup [:register_and_log_in_user]

  test "recipe and ingredient from different tabs are both saved", %{conn: conn, user: user} do
    recipe = recipe_fixture(user)
    ingredient = ingredient_fixture()

    unit_selection =
      Mehungry.Food.ingredient_unit_options(ingredient.id, "en")
      |> hd()
      |> Map.fetch!(:unit_selection)

    date = Date.utc_today() |> Date.to_iso8601()

    {:ok, view, _html} =
      conn
      |> put_connect_params(%{"viewport" => %{"width" => 1200}})
      |> live(~p"/calendar/#{date}/Breakfast")

    # Both tabs' fields are in the form, whichever tab is open.
    view |> element("button[phx-value-mode='ingredient']") |> render_click()
    html = render(view)
    assert html =~ ~s(name="user_meal[recipe_user_meals][0][cooking_portions]")
    assert html =~ ~s(name="user_meal[ingredient_user_meals][0][quantity]")

    view
    |> form("form[phx-submit='submit']")
    |> render_submit(%{
      "user_meal" => %{
        "recipe_user_meals" => %{
          "0" => %{
            "recipe_id" => Integer.to_string(recipe.id),
            "cooking_portions" => "1",
            "consume_portions" => "1",
            "delete" => "false"
          }
        },
        "ingredient_user_meals" => %{
          "0" => %{
            "ingredient_id" => Integer.to_string(ingredient.id),
            "quantity" => "100",
            "unit_selection" => Integer.to_string(unit_selection),
            "delete" => "false"
          }
        }
      }
    })

    meal =
      Mehungry.Repo.one!(from(m in Mehungry.History.UserMeal, where: m.user_id == ^user.id))
      |> Mehungry.Repo.preload([:recipe_user_meals, :ingredient_user_meals])

    assert [%{recipe_id: recipe_id}] = meal.recipe_user_meals
    assert recipe_id == recipe.id
    assert [%{ingredient_id: ingredient_id}] = meal.ingredient_user_meals
    assert ingredient_id == ingredient.id
  end

  test "saving with nothing picked says so and saves nothing", %{conn: conn, user: user} do
    date = Date.utc_today() |> Date.to_iso8601()
    {:ok, view, _html} = live(conn, ~p"/calendar/#{date}/Breakfast")

    html = view |> form("form[phx-submit='submit']") |> render_submit()

    assert html =~ "Pick a recipe or an ingredient first."
    refute html =~ "Choose a recipe"

    assert Mehungry.Repo.aggregate(
             from(m in Mehungry.History.UserMeal, where: m.user_id == ^user.id),
             :count
           ) == 0
  end
end
