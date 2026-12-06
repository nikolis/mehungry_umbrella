defmodule MehungryWeb.ExchangeListsTest do
  @moduledoc """
  Exchange lists (worklist Phase 4): a client's daily exchanges set on the
  client file and printed with the meal plan; the lists page read-only for
  nutritionists and editable for admins.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures, only: [ingredient_fixture: 1]

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Food.{Exchanges, IngredientNutrient, Nutrient}
  alias Mehungry.Professionals.TutorClientAssignment

  @admin_email Application.compile_env(:mehungry, :admin_email)

  setup do
    bread = ingredient_fixture(%{name: "Test bread"})

    nutrient =
      Repo.get_by(Nutrient, name: "Carbohydrate, by difference") ||
        Repo.insert!(%Nutrient{name: "Carbohydrate, by difference"})

    Repo.insert!(%IngredientNutrient{
      ingredient_id: bread.id,
      nutrient_id: nutrient.id,
      amount: 50.0
    })

    {:ok, _} =
      Exchanges.add_food(bread.id, "starch", %{measure_en: "1 slice", measure_el: "1 φέτα"})

    %{bread: bread}
  end

  defp nutritionist_with_client(conn) do
    nutritionist = user_fixture()

    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: nutritionist.id, client_id: client.id})
    {log_in_user(conn, nutritionist), nutritionist, client}
  end

  test "daily exchanges are set on the client file and print with the plan", %{conn: conn} do
    {conn, nutritionist, client} = nutritionist_with_client(conn)
    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}?tab=planning")

    html =
      view
      |> form("#exchange-plan-form", %{"exchange" => %{"starch" => "6", "fruit" => "3"}})
      |> render_change()

    # 6 × 80 + 3 × 60 kcal, as typed.
    assert html =~ "660 kcal"

    view
    |> form("#exchange-plan-form", %{"exchange" => %{"starch" => "6", "fruit" => "3"}})
    |> render_submit()

    record = Professionals.get_client_record_by_user(nutritionist.id, client.id)
    assert record.exchange_plan == %{"starch" => 6.0, "fruit" => 3.0}

    {:ok, print, _html} =
      live(conn, ~p"/nutritionist/clients/#{client.id}/plan/print?lang=el")

    assert has_element?(print, "#plan-exchanges", "Test bread — 1 φέτα (30 g)")
    assert has_element?(print, "#plan-exchanges", "6")
  end

  test "nutritionists read the lists; they can't change them", %{conn: conn} do
    {conn, _nutritionist, _client} = nutritionist_with_client(conn)
    {:ok, view, html} = live(conn, ~p"/nutritionist/exchange-lists")

    assert html =~ "Test bread"
    assert html =~ "1 slice (30 g)"
    refute has_element?(view, "button", "Load starter list")
  end

  test "admins add, measure and remove foods", %{conn: conn, bread: bread} do
    admin = user_fixture(%{email: @admin_email})
    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/professional/exchange-foods")

    assert has_element?(view, "button", "Load starter list")

    [food] = Exchanges.foods_by_group()["starch"]
    view |> element("#exchange-food-#{food.id} button[phx-click=remove]") |> render_click()
    assert Exchanges.foods_by_group() == %{}

    render_change(view, "search", %{"term" => "Test br", "group" => "starch"})
    view |> element("#exchange-results button", "Add") |> render_click()
    assert [%{ingredient_id: id}] = Exchanges.foods_by_group()["starch"]
    assert id == bread.id
  end
end
