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

  test "daily exchanges are set on the Plan and print with the plan", %{conn: conn} do
    {conn, nutritionist, client} = nutritionist_with_client(conn)
    # Their one home is the Plan (8-H): the toolbar opens the editor.
    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}/plan")
    refute has_element?(view, "#exchange-plan-form")
    view |> element("#plan-exchanges-link") |> render_click()

    html =
      view
      |> form("#exchange-plan-form", %{
        "exchange" => %{"day" => %{"starch" => "6", "fruit" => "3"}}
      })
      |> render_change()

    # 6 × 80 + 3 × 60 kcal, as typed.
    assert html =~ "660 kcal"

    view
    |> form("#exchange-plan-form", %{"exchange" => %{"day" => %{"starch" => "6", "fruit" => "3"}}})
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

  test "the day is split over the meals, and prints per meal (5-G)", %{conn: conn} do
    {conn, nutritionist, client} = nutritionist_with_client(conn)
    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}/plan?exchanges=1")

    view
    |> form("#exchange-plan-form", %{
      "exchange" => %{
        "meals" => %{"breakfast" => %{"starch" => "2"}, "lunch" => %{"starch" => "3"}},
        "day" => %{"fruit" => "2"}
      }
    })
    |> render_submit()

    record = Professionals.get_client_record_by_user(nutritionist.id, client.id)
    # A split group adds up to its day; one that isn't keeps the day's number.
    assert record.exchange_plan == %{"starch" => 5.0, "fruit" => 2.0}

    assert record.exchange_meals == %{
             "breakfast" => %{"starch" => 2.0},
             "lunch" => %{"starch" => 3.0}
           }

    # Fruit isn't given to a meal: the sheet shows the daily counts only, and
    # the nutritionist is told on screen (10-B).
    {:ok, print, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}/plan/print")
    table = print |> element("#plan-exchanges table") |> render()
    refute table =~ "Breakfast"
    assert has_element?(print, "#print-exchange-gaps", "Fruit")

    # Fully split: a column per meal, "–" where a meal has none.
    {:ok, _} =
      Professionals.set_exchange_plan(record, %{
        "meals" => %{
          "breakfast" => %{"starch" => "2", "fruit" => "1"},
          "lunch" => %{"starch" => "3", "fruit" => "1"}
        }
      })

    {:ok, print, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}/plan/print")
    table = print |> element("#plan-exchanges table") |> render()
    assert table =~ "Breakfast"
    assert table =~ "Lunch"
    assert table =~ "Dinner"
    refute has_element?(print, "#print-exchange-gaps")
  end

  test "a practice changes a portion for itself, and resets it (5-G)", %{conn: conn} do
    {conn, nutritionist, client} = nutritionist_with_client(conn)
    [food] = Exchanges.foods_by_group()["starch"]
    {:ok, view, _html} = live(conn, ~p"/nutritionist/exchange-lists")

    view
    |> form("#practice-portion-#{food.id}", %{
      "portion_g" => "40",
      "measure_en" => "1 thick slice"
    })
    |> render_submit()

    row = view |> element("#exchange-food-#{food.id}") |> render()
    assert row =~ "1 thick slice (40 g)"
    assert row =~ "standard 1 slice (30 g)"

    # Their printout uses it; the standard list is unchanged for everyone else.
    {:ok, _} =
      Professionals.ensure_client_record(nutritionist.id, client)
      |> then(fn {:ok, r} -> Professionals.set_exchange_plan(r, %{"starch" => "1"}) end)

    {:ok, print, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}/plan/print")
    assert has_element?(print, "#plan-exchanges", "1 thick slice (40 g)")
    assert [%{portion_g: 30.0}] = Exchanges.foods_by_group()["starch"]

    view |> element("#exchange-food-#{food.id} button", "Reset to standard") |> render_click()
    assert view |> element("#exchange-food-#{food.id}") |> render() =~ "1 slice (30 g)"
  end
end
