defmodule MehungryWeb.NutritionistLive.GreekPlanNamesTest do
  @moduledoc """
  Worklist 7-C (names): in a Greek workspace the Plan grid, its draft chips, the
  allergy banner, the client file's week glance and the printout name dishes
  and foods in Greek — a food whose translation is still an AI draft under that
  draft — and the "Approve anyway" gate still matches with Greek labels.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.FoodFixtures

  alias Mehungry.{History, Professionals, Repo, Subscriptions}
  alias Mehungry.AI.Bot.RecipeTranslation
  alias Mehungry.Food.IngredientTranslation
  alias Mehungry.Professionals.{PlanDraft, TutorClientAssignment}

  setup %{conn: conn} do
    Mehungry.Languages.get_language_by_name("el") ||
      Mehungry.Languages.create_language(%{name: "el"})

    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    client = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    {:ok, record} = Professionals.ensure_client_record(pro.id, client)
    {:ok, _} = Professionals.set_client_allergies(record, %{"allergens" => ["peanuts"]})

    mu = measurement_unit_fixture()
    peanut = ingredient_fixture(%{name: "Peanuts, roasted #{System.unique_integer()}"})
    yogurt = ingredient_fixture(%{name: "Yogurt, Greek, plain #{System.unique_integer()}"})

    # The food's Greek name is still an AI draft, waiting in the hub.
    Repo.insert!(%IngredientTranslation{
      ingredient_id: yogurt.id,
      language_name: "el",
      name: "Γιαούρτι στραγγιστό",
      status: "ai_draft"
    })

    salad =
      recipe_fixture(client, %{
        title: "Chicken Salad",
        recipe_ingredients: [%{ingredient_id: peanut.id, measurement_unit_id: mu.id, quantity: 30}]
      })

    {:ok, _} =
      %RecipeTranslation{}
      |> RecipeTranslation.changeset(%{
        recipe_id: salad.id,
        language_name: "el",
        title: "Σαλάτα Κοτόπουλου"
      })
      |> Repo.insert()

    week = Date.add(Date.beginning_of_week(Date.utc_today()), 7)

    {:ok, _} =
      History.create_user_meal(%{
        user_id: client.id,
        title: "Lunch",
        meal_type: "lunch",
        start_dt: NaiveDateTime.new!(week, ~T[13:00:00]),
        end_dt: NaiveDateTime.new!(week, ~T[13:30:00]),
        recipe_user_meals: [%{recipe_id: salad.id, consume_portions: 1, cooking_portions: 1}]
      })

    {:ok, _} =
      History.create_user_meal(%{
        user_id: client.id,
        title: "Breakfast",
        meal_type: "breakfast",
        start_dt: NaiveDateTime.new!(week, ~T[08:00:00]),
        end_dt: NaiveDateTime.new!(week, ~T[08:30:00]),
        ingredient_user_meals: [%{ingredient_id: yogurt.id, measurement_unit_id: mu.id, quantity: 1}]
      })

    draft =
      Repo.insert!(%PlanDraft{
        professional_id: pro.id,
        client_id: client.id,
        start_date: Date.add(week, 1),
        status: "pending",
        mode: "fill_gaps",
        entries: [
          %{
            "day_index" => 1,
            "meal_type" => "dinner",
            "items" => [%{"recipe_id" => salad.id, "servings" => 1}]
          },
          %{
            "day_index" => 1,
            "meal_type" => "breakfast",
            "items" => [%{"ingredient_id" => yogurt.id}]
          }
        ]
      })

    conn = conn |> log_in_user(pro) |> Plug.Conn.put_session("locale", "el")
    %{conn: conn, client: client, week: week, draft: draft, yogurt: yogurt}
  end

  test "the Plan grid, its draft chips and the allergy banner are in Greek", ctx do
    {:ok, view, _html} =
      ctx.conn
      |> put_connect_params(%{"viewport" => %{"width" => 1200}})
      |> live("/nutritionist/clients/#{ctx.client.id}/plan/#{ctx.week}")

    banner = view |> element("#calendar-allergen-hits") |> render()
    assert banner =~ "Σαλάτα Κοτόπουλου"
    refute banner =~ "Chicken Salad"

    assert has_element?(view, ~s(button[phx-click="edit_modal"]), "Σαλάτα Κοτόπουλου")
    assert has_element?(view, ~s(button[phx-click="edit_modal"]), "Γιαούρτι στραγγιστό")
    assert has_element?(view, ".draft-chip", "Σαλάτα Κοτόπουλου")
    assert has_element?(view, ".draft-chip", "Γιαούρτι στραγγιστό")

    drafts = view |> element("#plan-draft-allergens") |> render()
    assert drafts =~ "Σαλάτα Κοτόπουλου"
  end

  test "'Approve anyway' still matches with Greek labels", ctx do
    {:ok, view, _html} =
      live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/#{ctx.week}")

    button = view |> element("#plan-draft-approve") |> render()
    [_, key] = Regex.run(~r/phx-value-acknowledged="([^"]+)"/, button)

    render_click(view, "draft_approve", %{
      "id" => ctx.draft.id,
      "anyway" => "true",
      "acknowledged" => key
    })

    assert Repo.get!(PlanDraft, ctx.draft.id).status == "approved"
  end

  test "the client file's week glance is in Greek", ctx do
    {:ok, view, _html} =
      live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}?tab=planning&week=#{ctx.week}")

    glance = view |> element("#plan-week-days") |> render()
    assert glance =~ "Σαλάτα Κοτόπουλου"
    assert glance =~ "Γιαούρτι στραγγιστό"
    refute glance =~ "Chicken Salad"
  end

  test "the printout names a food still waiting for verification in Greek", ctx do
    {:ok, view, _html} =
      live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/print?week=#{ctx.week}&lang=el")

    day = view |> element("#plan-day-#{ctx.week}") |> render()
    assert day =~ "Γιαούρτι στραγγιστό"
    assert day =~ "Σαλάτα Κοτόπουλου"
  end

  test "public surfaces still show verified names only", ctx do
    assert Mehungry.Food.ingredient_display_names([ctx.yogurt.id], "el") == %{}

    assert Mehungry.Food.workspace_ingredient_names([ctx.yogurt.id], "el") == %{
             ctx.yogurt.id => "Γιαούρτι στραγγιστό"
           }
  end
end
