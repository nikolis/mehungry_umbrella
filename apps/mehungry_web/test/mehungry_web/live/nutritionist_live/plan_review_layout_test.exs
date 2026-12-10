defmodule MehungryWeb.NutritionistLive.PlanReviewLayoutTest do
  @moduledoc """
  Worklist 7-E: the Plan's draft review — a standard page header with the week
  navigation, one toolbar (AI draft primary, the week's tools under "Week"),
  one checklist panel instead of nested warning cards, the AI's own notes
  folded under the computed figures, an "Approve anyway" that names the flagged
  meals, grid text of at least 12 px, today marked in its header, no "Draft"
  on every chip, and past days of a draft not shown.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.FoodFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{PlanDraft, TutorClientAssignment}

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    client = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    {:ok, record} = Professionals.ensure_client_record(pro.id, client)
    {:ok, _} = Professionals.update_client_record(record, %{full_name: "Aoife Byrne"})
    {:ok, _} = Professionals.set_client_allergies(record, %{"allergens" => ["peanuts"]})

    mu = measurement_unit_fixture()
    peanut = ingredient_fixture(%{name: "Peanuts, roasted #{System.unique_integer()}"})

    salad =
      recipe_fixture(client, %{
        title: "Satay salad",
        recipe_ingredients: [
          %{ingredient_id: peanut.id, measurement_unit_id: mu.id, quantity: 30}
        ]
      })

    week = Date.add(Date.beginning_of_week(Date.utc_today()), 7)

    draft =
      Repo.insert!(%PlanDraft{
        professional_id: pro.id,
        client_id: client.id,
        start_date: week,
        status: "pending",
        mode: "fill_gaps",
        summary: "A balanced week at around 1,800 kcal a day.",
        entries: [
          %{
            "day_index" => 1,
            "meal_type" => "lunch",
            "items" => [%{"recipe_id" => salad.id, "servings" => 1}]
          }
        ]
      })

    %{conn: log_in_user(conn, pro), client: client, week: week, draft: draft}
  end

  defp open(ctx) do
    {:ok, view, html} =
      ctx.conn
      |> put_connect_params(%{"viewport" => %{"width" => 1200}})
      |> live("/nutritionist/clients/#{ctx.client.id}/plan/#{Date.to_iso8601(ctx.week)}")

    {view, html}
  end

  test "a page header with the client's name and the week navigation", ctx do
    {view, html} = open(ctx)

    assert has_element?(view, "h1", "Plan — Aoife Byrne")
    assert has_element?(view, "#plan-week-nav #plan-prev-week")
    assert has_element?(view, "#plan-week-nav #plan-this-week")
    refute html =~ "bg-basil/10 border-b border-basil/30"

    view |> element("#plan-prev-week") |> render_click()

    assert_patch(
      view,
      "/nutritionist/clients/#{ctx.client.id}/plan/#{Date.to_iso8601(Date.add(ctx.week, -7))}"
    )
  end

  test "the AI draft is the primary action; the week's tools sit under Week", ctx do
    {view, _html} = open(ctx)

    assert view |> element("#nutri-ai-toggle") |> render() =~ "bg-paprika"
    assert has_element?(view, "#week-menu #apply-template-toggle")
    assert has_element?(view, "#week-menu #copy-last-week")
    assert has_element?(view, "#week-menu #save-template-toggle")
  end

  test "one checklist; the AI's notes folded under the computed figures", ctx do
    {view, _html} = open(ctx)

    checks = view |> element("#plan-draft-checks") |> render()
    assert checks =~ "1 dish contains one of the client"
    assert checks =~ "Computed from the recipes"
    refute checks =~ "around 1,800 kcal"

    assert view |> element("details#plan-draft-ai-notes") |> render() =~ "around 1,800 kcal"
  end

  test "Approve anyway is the danger action and names the flagged meal; Discard is bordered",
       ctx do
    {view, _html} = open(ctx)

    approve = view |> element("#plan-draft-approve") |> render()
    assert approve =~ "text-status-crit"
    assert approve =~ "Satay salad"
    assert approve =~ "Peanuts"

    discard = view |> element(~s(button[phx-click="draft_discard"])) |> render()
    assert discard =~ "border-parchment-dim/70"
  end

  test "the grid: text at least 12 px, today in its header, no Draft label on chips", ctx do
    {view, html} =
      ctx.conn
      |> put_connect_params(%{"viewport" => %{"width" => 1200}})
      |> live("/nutritionist/clients/#{ctx.client.id}/plan/#{Date.to_iso8601(Date.utc_today())}")
      |> then(fn {:ok, v, h} -> {v, h} end)

    refute html =~ ~r/text-\[0\.[0-6]\d*rem\]/
    refute html =~ "bg-paprika/20"
    assert has_element?(view, ~s([aria-current="date"]), "today")

    {view, _} = open(ctx)
    assert has_element?(view, ".draft-chip", "Satay salad")
    refute has_element?(view, ".draft-chip .uppercase")
    assert has_element?(view, "#draft-legend")
  end

  test "an allergen on a day that has passed neither shows nor blocks approval", ctx do
    monday = Date.beginning_of_week(Date.utc_today())

    # Only meaningful once Monday has passed.
    if Date.compare(monday, Date.utc_today()) == :lt do
      Repo.delete!(ctx.draft)

      Repo.insert!(%PlanDraft{
        professional_id: ctx.draft.professional_id,
        client_id: ctx.client.id,
        start_date: monday,
        status: "pending",
        mode: "fill_gaps",
        entries: [
          %{
            "day_index" => 1,
            "meal_type" => "lunch",
            "items" => [
              %{
                "recipe_id" => hd(ctx.draft.entries)["items"] |> hd() |> Map.get("recipe_id"),
                "servings" => 1
              }
            ]
          }
        ]
      })

      {:ok, view, _html} =
        live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/#{Date.to_iso8601(monday)}")

      refute has_element?(view, "#plan-draft-allergens")
      assert has_element?(view, "#plan-draft-allergens-ok")
    end
  end
end
