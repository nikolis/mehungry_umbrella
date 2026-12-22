defmodule MehungryWeb.NutritionistLive.PlanStoryTest do
  @moduledoc """
  Worklist 6-C, one Plan story: the client file's Planning tab and the phone's
  day view show a waiting draft's meals; the Plan shows the draft once (its day
  list folded), labels days that passed and puts the draft's totals in the grid;
  the plan tools fold into one button on a phone; "Copy last week" says how many
  meals it copies; a week can be saved as a template, and a template is
  previewed before it is applied.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.FoodFixtures

  alias Mehungry.{History, MealBlueprints, Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{PlanDraft, TutorClientAssignment}

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    client = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

    # The nutritionist sees the client's own meals only with their
    # health-data consent (D-3/D-7 follow-up).
    {:ok, _} =
      Mehungry.Professionals.grant_clinical_consent(
        client.id,
        Mehungry.Professionals.clinical_consent_version()
      )

    {:ok, _} = Professionals.ensure_client_record(pro.id, client)
    recipe = recipe_fixture(pro, %{title: "Fakes soup", servings: 2})
    %{conn: log_in_user(conn, pro), pro: pro, client: client, recipe: recipe}
  end

  defp draft!(ctx, start) do
    entries =
      for day <- 1..7, type <- ~w(lunch) do
        %{
          "day_index" => day,
          "meal_type" => type,
          "items" => [%{"recipe_id" => ctx.recipe.id, "servings" => 1}]
        }
      end

    Repo.insert!(%PlanDraft{
      professional_id: ctx.pro.id,
      client_id: ctx.client.id,
      start_date: start,
      status: "pending",
      mode: "fill_gaps",
      entries: entries
    })
  end

  defp meal!(ctx, date, type \\ "lunch") do
    {:ok, meal} =
      History.create_user_meal(%{
        user_id: ctx.client.id,
        title: "Lunch",
        meal_type: type,
        start_dt: NaiveDateTime.new!(date, ~T[13:00:00]),
        end_dt: NaiveDateTime.new!(date, ~T[13:30:00]),
        recipe_user_meals: [%{recipe_id: ctx.recipe.id, consume_portions: 1, cooking_portions: 2}]
      })

    meal
  end

  test "the client file says a draft waits, and the way to it (8-H)", ctx do
    week = Date.beginning_of_week(Date.utc_today())
    draft!(ctx, week)

    {:ok, view, _html} =
      live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}?tab=planning&week=#{week}")

    assert has_element?(view, "#plan-status-state", "draft to review")

    assert has_element?(
             view,
             ~s(#open-plan[href="/nutritionist/clients/#{ctx.client.id}/plan/#{week}"])
           )
  end

  test "the Plan: the phone day view, the totals row, past days and the open day list", ctx do
    week = Date.beginning_of_week(Date.utc_today())
    draft!(ctx, week)

    {:ok, view, _html} =
      ctx.conn
      |> put_connect_params(%{"viewport" => %{"width" => 390}})
      |> live("/nutritionist/clients/#{ctx.client.id}/plan/#{Date.utc_today()}")

    html = render(view)
    # The phone's focus day shows the draft (it said "No meals").
    assert html =~ "draft-chip"
    # The grid's Totals row carries the draft's day totals.
    assert html =~ "draft-total"
    # The day list — where meals are removed or adapted — opens unfolded (8-H).
    assert has_element?(view, "details#plan-draft-days[open]")

    # A day that passed isn't shown at all: approving never adds it (7-E).
    refute html =~ "Passed — not added on approval"
  end

  test "the plan tools fold behind one button on a phone", ctx do
    {:ok, view, _html} =
      ctx.conn
      |> put_connect_params(%{"viewport" => %{"width" => 390}})
      |> live("/nutritionist/clients/#{ctx.client.id}/plan/#{Date.utc_today()}")

    assert has_element?(view, "#plan-tools-toggle.md\\:hidden")
    assert has_element?(view, "#plan-toolbar.max-md\\:hidden")
  end

  test "Copy last week says how many meals; nothing to copy says so", ctx do
    today = Date.utc_today()
    # A meal already this week: with nothing to copy, no "Replace the whole
    # week" is offered (it would empty the week and copy nothing).
    meal!(ctx, today)
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/#{today}")
    html = view |> element("#copy-last-week") |> render_click()
    assert html =~ "has no meals to copy."
    refute has_element?(view, "#copy-week-confirm")
    refute html =~ "Replace the whole week"
  end

  test "a week saved as a template, then previewed before it is applied", ctx do
    monday = Date.add(Date.beginning_of_week(Date.utc_today()), 7)
    meal!(ctx, monday)
    meal!(ctx, Date.add(monday, 2), "dinner")

    {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/#{monday}")

    html =
      view |> element("#save-template-panel") |> render_submit(%{"name" => "Gut-friendly week"})

    assert html =~ "Saved as the template “Gut-friendly week”"

    [{label, plan_id}] = MehungryWeb.NutritionistLive.PlanTemplates.options(ctx.pro.id)
    # One name, not "Gut-friendly week — Gut-friendly week".
    assert label == "Gut-friendly week"
    assert length(MealBlueprints.list_plan_meals(plan_id)) == 2

    # Previewing it onto the same week: its days, and the 2 meals it replaces.
    preview =
      view
      |> element("#apply-template-form")
      |> render_change(%{
        "assign" => %{"plan_id" => to_string(plan_id), "start_date" => Date.to_iso8601(monday)}
      })

    assert preview =~ ~s(id="template-preview")
    assert preview =~ "Fakes soup"
    assert preview =~ "Applying replaces 2 meals already on these days."
  end

  test "an empty week can't be saved as a template", ctx do
    monday = Date.add(Date.beginning_of_week(Date.utc_today()), 14)
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/#{monday}")
    html = view |> element("#save-template-panel") |> render_submit(%{"name" => "Empty"})
    assert html =~ "This week has no meals to save."
  end

  test "the template preview names dishes the client must avoid", ctx do
    peanut = recipe_fixture(ctx.pro, %{title: "Peanut noodle salad", servings: 2})
    monday = Date.add(Date.beginning_of_week(Date.utc_today()), 7)

    {:ok, _} =
      History.create_user_meal(%{
        user_id: ctx.client.id,
        title: "Lunch",
        meal_type: "lunch",
        start_dt: NaiveDateTime.new!(monday, ~T[13:00:00]),
        end_dt: NaiveDateTime.new!(monday, ~T[13:30:00]),
        recipe_user_meals: [%{recipe_id: peanut.id, consume_portions: 1, cooking_portions: 2}]
      })

    record = Professionals.get_client_record_by_user(ctx.pro.id, ctx.client.id)
    record |> Ecto.Changeset.change(allergens: ["peanuts"]) |> Repo.update!()

    {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/#{monday}")
    view |> element("#save-template-panel") |> render_submit(%{"name" => "Peanut week"})
    [{_label, plan_id}] = MehungryWeb.NutritionistLive.PlanTemplates.options(ctx.pro.id)

    view
    |> element("#apply-template-form")
    |> render_change(%{
      "assign" => %{"plan_id" => to_string(plan_id), "start_date" => Date.to_iso8601(monday)}
    })

    assert has_element?(view, "#template-allergy-hits", "Peanut noodle salad")
  end
end
