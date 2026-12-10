defmodule MehungryWeb.NutritionistLive.AllergiesEverywhereTest do
  @moduledoc """
  Worklist 7-B: every view of a meal names the client's allergy — the Plan grid
  (calendar meals and draft chips), the draft's day list, the client file's
  week glance and the printed plan — and a low-lactose food a lactose-intolerant
  client eats on purpose says "low lactose". The intake and the record printout
  read the allergy card, the intake's free text a note beneath; the card's
  system notices are one line.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.FoodFixtures

  alias Mehungry.{History, Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{PlanDraft, TutorClientAssignment}

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    client = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    {:ok, record} = Professionals.ensure_client_record(pro.id, client)

    {:ok, record} =
      Professionals.set_client_allergies(record, %{
        "allergens" => ["peanuts"],
        "intolerances" => ["lactose"],
        "allergy_notes" => "Peanut allergy (anaphylaxis, carries an EpiPen)"
      })

    mu = measurement_unit_fixture()
    peanut = ingredient_fixture(%{name: "Peanuts, roasted #{System.unique_integer()}"})
    yogurt = ingredient_fixture(%{name: "Yogurt, Greek, plain #{System.unique_integer()}"})

    salad =
      recipe_fixture(client, %{
        title: "Asian salad",
        recipe_ingredients: [
          %{ingredient_id: peanut.id, measurement_unit_id: mu.id, quantity: 30}
        ]
      })

    bowl =
      recipe_fixture(client, %{
        title: "Breakfast bowl",
        recipe_ingredients: [
          %{ingredient_id: yogurt.id, measurement_unit_id: mu.id, quantity: 150}
        ]
      })

    week = Date.add(Date.beginning_of_week(Date.utc_today()), 7)

    {:ok, meal} =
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
        recipe_user_meals: [%{recipe_id: bowl.id, consume_portions: 1, cooking_portions: 1}]
      })

    %{
      conn: log_in_user(conn, pro),
      pro: pro,
      client: client,
      record: record,
      week: week,
      meal: meal,
      salad: salad,
      bowl: bowl
    }
  end

  defp insert_draft(ctx) do
    Repo.insert!(%PlanDraft{
      professional_id: ctx.pro.id,
      client_id: ctx.client.id,
      start_date: Date.add(ctx.week, 1),
      status: "pending",
      mode: "fill_gaps",
      entries: [
        %{
          "day_index" => 1,
          "meal_type" => "dinner",
          "items" => [%{"recipe_id" => ctx.salad.id, "servings" => 1}]
        },
        %{
          "day_index" => 1,
          "meal_type" => "breakfast",
          "items" => [%{"recipe_id" => ctx.bowl.id, "servings" => 1}]
        }
      ]
    })
  end

  test "the Plan grid names the allergy on calendar meals and draft chips", ctx do
    insert_draft(ctx)

    {:ok, view, _html} =
      ctx.conn
      |> put_connect_params(%{"viewport" => %{"width" => 1200}})
      |> live("/nutritionist/clients/#{ctx.client.id}/plan/#{ctx.week}")

    chip = ~s(button[phx-click="edit_modal"][phx-value-id="#{ctx.meal.id}"] .allergen-mark)
    assert has_element?(view, chip <> ".text-status-crit", "Peanuts")
    assert has_element?(view, chip, "⚠")

    drafts = view |> element("#plan-draft-review") |> render()
    assert drafts =~ "Asian salad"

    assert has_element?(view, ".draft-chip .allergen-mark", "Peanuts")
    assert has_element?(view, ".draft-chip .low-lactose-mark", "low lactose")
  end

  test "the draft's day list marks each dish", ctx do
    insert_draft(ctx)

    {:ok, view, _html} =
      live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/#{ctx.week}")

    days = view |> element("#plan-draft-days") |> render()
    assert days =~ ~r/Asian salad.*allergen-mark.*Peanuts/s
    assert days =~ ~r/Breakfast bowl.*low lactose/s
  end

  test "the client file's week glance marks meals and drafted meals", ctx do
    insert_draft(ctx)

    {:ok, view, _html} =
      live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}?tab=planning&week=#{ctx.week}")

    glance = view |> element("#plan-week-days") |> render()
    # The calendar lunch and the drafted dinner both hold peanuts.
    assert length(Regex.scan(~r/class="allergen-mark/, glance)) == 2
    assert glance =~ "Peanuts"
    assert glance =~ "low lactose"
  end

  test "the printed plan names the allergy and the low-lactose food", ctx do
    {:ok, view, _html} =
      live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/print?week=#{ctx.week}&lang=en")

    day = view |> element("#plan-day-#{ctx.week}") |> render()
    assert day =~ ~r/Asian salad.*⚠.*Peanuts/s
    assert day =~ ~r/Breakfast bowl.*low lactose/s
  end

  test "the intake and the record printout read the allergy card, free text as a note", ctx do
    {:ok, _} =
      Professionals.create_intake(%{
        "professional_client_id" => ctx.record.id,
        "assessed_on" => "2026-01-01",
        "details" => %{"allergies" => "Peanut allergy (anaphylaxis, carries an EpiPen)"}
      })

    {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}?tab=record")
    intake = view |> element("#intake-allergies") |> render()
    assert intake =~ "Peanuts — anaphylaxis, carries an EpiPen"
    assert intake =~ "Lactose intolerance"
    assert intake =~ "Intake note:"

    {:ok, record_view, _html} = live(ctx.conn, "/nutritionist/records/#{ctx.record.id}")
    printed = record_view |> element("#record-allergies") |> render()
    assert printed =~ "Peanuts — anaphylaxis, carries an EpiPen"
    assert printed =~ "Lactose intolerance"
    assert render(record_view) =~ "Allergies — intake note"
  end

  test "allergy chips are critical, and the card's notices are one line", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}")

    chips = view |> element("#recorded-allergies") |> render()

    assert chips =~
             ~r/allergy-chip[^"]*text-status-crit[^>]*>\s*<span aria-hidden="true">⚠<\/span> Peanuts/

    refute chips =~ "bg-paprika"
    refute chips =~ "AI drafts always keep these out"

    info = view |> element("#food-safety-info") |> render()
    assert info =~ "AI drafts always keep these allergies out"
    assert info =~ "low lactose"
  end
end
