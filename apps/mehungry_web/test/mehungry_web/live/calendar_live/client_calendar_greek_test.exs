defmodule MehungryWeb.CalendarLive.ClientCalendarGreekTest do
  @moduledoc """
  Worklist 8-D: a client's own calendar names foods as their nutritionist's
  workspace does (an AI-draft Greek name while it waits for verification), shows
  a food's amount with its unit, marks what the nutritionist planned and the
  allergies their calendar marks, and has no English left on it.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.FoodFixtures

  alias Mehungry.{History, Professionals, Repo}
  alias Mehungry.AI.Bot.RecipeTranslation
  alias Mehungry.Food.IngredientTranslation
  alias Mehungry.Professionals.TutorClientAssignment

  setup %{conn: conn} do
    Mehungry.Languages.get_language_by_name("el") ||
      Mehungry.Languages.create_language(%{name: "el"})

    pro = Mehungry.AccountsFixtures.user_fixture()
    client = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    {:ok, record} = Professionals.ensure_client_record(pro.id, client)
    {:ok, _} = Professionals.set_client_allergies(record, %{"allergens" => ["peanuts"]})

    mu = measurement_unit_fixture(%{name: "g"})
    yogurt = ingredient_fixture(%{name: "Yogurt, Greek, plain #{System.unique_integer()}"})
    peanut = ingredient_fixture(%{name: "Peanuts, roasted #{System.unique_integer()}"})

    Repo.insert!(%IngredientTranslation{
      ingredient_id: yogurt.id,
      language_name: "el",
      name: "Γιαούρτι στραγγιστό",
      status: "ai_draft"
    })

    salad =
      recipe_fixture(client, %{
        title: "Peanut Salad",
        recipe_ingredients: [
          %{ingredient_id: peanut.id, measurement_unit_id: mu.id, quantity: 30}
        ]
      })

    {:ok, _} =
      %RecipeTranslation{}
      |> RecipeTranslation.changeset(%{
        recipe_id: salad.id,
        language_name: "el",
        title: "Σαλάτα με φιστίκια"
      })
      |> Repo.insert()

    now = NaiveDateTime.utc_now()

    {:ok, breakfast} =
      History.create_user_meal(%{
        user_id: client.id,
        title: "Breakfast",
        meal_type: "breakfast",
        start_dt: now,
        end_dt: now,
        ingredient_user_meals: [
          %{ingredient_id: yogurt.id, measurement_unit_id: mu.id, quantity: 200.0}
        ]
      })

    History.mark_added_by([breakfast.id], pro.id)

    {:ok, _} =
      History.create_user_meal(%{
        user_id: client.id,
        title: "Lunch",
        meal_type: "lunch",
        start_dt: now,
        end_dt: now,
        recipe_user_meals: [%{recipe_id: salad.id, consume_portions: 1, cooking_portions: 2}]
      })

    %{conn: log_in_user(conn, client)}
  end

  defp open_calendar(conn) do
    {:ok, view, _html} =
      conn
      |> put_connect_params(%{"viewport" => %{"width" => 1200}})
      |> live(~p"/el/calendar")

    view
  end

  test "foods are named in Greek, with the amount and its unit", %{conn: conn} do
    view = open_calendar(conn)
    html = render(view)

    assert html =~ "Γιαούρτι στραγγιστό"
    refute html =~ "Yogurt, Greek, plain"
    assert html =~ "200 g"
    refute html =~ "200.0"
    assert html =~ "ποσότητα"
    refute html =~ ">prepare<"
  end

  test "the nutritionist's meals and the allergies they mark are shown", %{conn: conn} do
    view = open_calendar(conn)
    html = render(view)

    assert html =~ "Από τον διατροφολόγο σας"
    assert html =~ ~r/allergen-mark[^>]*>.*Αράπικα φιστίκια/s
  end

  test "the nutritionist links and the rating are in Greek", %{conn: conn} do
    view = open_calendar(conn)
    html = render(view)

    assert html =~ "Μήνυμα στον διατροφολόγο σας"
    assert html =~ "Αξιολογήστε το πλάνο της εβδομάδας"
    refute html =~ "Message your nutritionist"
    assert page_title(view) =~ "Ημερολόγιο γευμάτων"
  end
end
