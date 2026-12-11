defmodule MehungryWeb.CalendarLive.ClientChangedMealTest do
  @moduledoc """
  Worklist 8-D: a client may edit a meal their nutritionist planned; the meal is
  stamped so the nutritionist's calendar can say so. Opening the meal and saving
  it as it was is not a change.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.FoodFixtures

  alias Mehungry.{History, Repo}

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    client = Mehungry.AccountsFixtures.user_fixture()
    recipe = recipe_fixture(client)
    at = NaiveDateTime.new!(Date.add(Date.utc_today(), 1), ~T[12:00:00])

    {:ok, meal} =
      History.create_user_meal(
        %{
          user_id: client.id,
          title: "Lunch",
          meal_type: "lunch",
          start_dt: at,
          end_dt: at,
          recipe_user_meals: [%{recipe_id: recipe.id, consume_portions: 1, cooking_portions: 2}]
        },
        added_by: pro.id
      )

    %{conn: log_in_user(conn, client), meal: meal}
  end

  defp open_meal(conn, meal) do
    {:ok, view, _html} =
      conn
      |> put_connect_params(%{"viewport" => %{"width" => 1200}})
      |> live(~p"/calendar/#{meal.id}")

    view
  end

  test "saving a planned meal unchanged does not mark it", %{conn: conn, meal: meal} do
    conn |> open_meal(meal) |> form("form[phx-submit='submit']") |> render_submit()

    assert is_nil(Repo.reload!(meal).client_changed_at)
  end

  test "changing a planned meal marks it", %{conn: conn, meal: meal} do
    conn
    |> open_meal(meal)
    |> form("form[phx-submit='submit']")
    |> render_submit(%{
      "user_meal" => %{"recipe_user_meals" => %{"0" => %{"cooking_portions" => "4"}}}
    })

    assert %NaiveDateTime{} = Repo.reload!(meal).client_changed_at
  end
end
