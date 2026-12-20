defmodule MehungryWeb.NutritionistLive.PlanHistoryTest do
  @moduledoc """
  Outside review D-5: the client's file lists the weeks sent to them; a week can
  be read as it was sent and reopened as a draft for another week — and only by
  the nutritionist it belongs to, for that client.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.FoodFixtures

  alias Mehungry.{History, Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{PlanDrafts, SentPlans, TutorClientAssignment}

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    client = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    {:ok, record} = Professionals.ensure_client_record(pro.id, client)
    {:ok, _} = Professionals.update_client_record(record, %{full_name: "Aoife Byrne"})

    recipe = recipe_fixture(client, %{title: "Lentil soup"})
    week = Date.add(Date.beginning_of_week(Date.utc_today()), 7)

    %{conn: log_in_user(conn, pro), pro: pro, client: client, recipe: recipe, week: week}
  end

  defp send_week(ctx, pro \\ nil, client \\ nil) do
    pro = pro || ctx.pro
    client = client || ctx.client

    {:ok, _} =
      History.create_user_meal(
        %{
          user_id: client.id,
          title: "Lunch",
          meal_type: "lunch",
          start_dt: NaiveDateTime.new!(ctx.week, ~T[12:00:00]),
          recipe_user_meals: [
            %{recipe_id: ctx.recipe.id, cooking: true, cooking_portions: 2, consume_portions: 1}
          ]
        },
        added_by: pro.id
      )

    {:ok, sent} = SentPlans.record(pro.id, client.id, ctx.week, "calendar")
    sent
  end

  defp open_planning(ctx, conn \\ nil) do
    {:ok, view, html} =
      live(conn || ctx.conn, "/nutritionist/clients/#{ctx.client.id}?tab=planning")

    {view, html}
  end

  test "the Plan tab says where the history starts and that nothing was sent yet", ctx do
    {view, html} = open_planning(ctx)

    assert has_element?(view, "#plan-history h2", "Weeks sent to the client")
    assert html =~ "This list starts in December 2026"
    assert has_element?(view, "#plan-history-empty", "No week has been sent yet.")
  end

  test "a sent week is listed and can be read, with no buttons on its meals", ctx do
    sent = send_week(ctx)
    {view, _html} = open_planning(ctx)

    row = view |> element("#plan-history-#{sent.id}") |> render()
    assert row =~ MehungryWeb.DateFmt.strftime(ctx.week, "%-d %b")
    assert row =~ "sent "
    assert row =~ "1 meal"
    assert row =~ "sent from the plan"
    refute has_element?(view, "#plan-history-week")

    html = view |> element("#plan-history-view-#{sent.id}") |> render_click()

    assert has_element?(view, "#plan-history-week", "Lentil soup")
    assert has_element?(view, "#plan-history-week", "Lunch")
    assert html =~ "As it stood when sent."
    refute has_element?(view, "#plan-history-week a")
    refute has_element?(view, "#plan-history-week [phx-click]")
    refute html =~ "draft_remove_entry"

    view |> element("#plan-history-close-#{sent.id}") |> render_click()
    refute has_element?(view, "#plan-history-week")
  end

  test "an approved draft is listed as an approved draft", ctx do
    {:ok, draft} =
      PlanDrafts.save_pending(%{
        professional_id: ctx.pro.id,
        client_id: ctx.client.id,
        start_date: ctx.week,
        mode: :fill_gaps,
        entries: [
          %{
            day_index: 1,
            meal_type: "lunch",
            items: [%{recipe_id: ctx.recipe.id, part: "main", cooking_portions: 2, servings: 1}]
          }
        ]
      })

    {:ok, _} = PlanDrafts.approve(draft)
    {_view, html} = open_planning(ctx)

    assert html =~ "approved draft"
  end

  test "reopening makes a draft and opens its week; it is not called an AI draft", ctx do
    sent = send_week(ctx)
    target = Date.add(ctx.week, 7)
    {view, _html} = open_planning(ctx)
    view |> element("#plan-history-view-#{sent.id}") |> render_click()

    view
    |> form("#plan-history-reopen", %{week: Date.to_iso8601(target), mode: "fill_gaps"})
    |> render_submit()

    path = "/nutritionist/clients/#{ctx.client.id}/plan/#{Date.to_iso8601(target)}"
    flash = assert_redirect(view, path)

    assert flash["info"] =~
             "Draft made from the week of #{MehungryWeb.DateFmt.strftime(ctx.week, "%-d %b %Y")}."

    draft = PlanDrafts.get_pending(ctx.pro.id, ctx.client.id)
    assert draft.reopened_from_id == sent.id
    assert draft.start_date == target

    {:ok, plan, html} =
      ctx.conn |> put_connect_params(%{"viewport" => %{"width" => 1200}}) |> live(path)

    assert has_element?(plan, "#plan-draft-title", "Review the reopened week for Aoife Byrne")
    assert has_element?(plan, "#draft-legend", "Draft — not on the client's calendar")
    assert html =~ "Lentil soup"
    refute html =~ "Review the AI draft"
    refute html =~ "AI draft — not on the client&#39;s calendar"
    refute html =~ "AI draft — review and approve it above"
  end

  test "a week that is over is refused, with no draft made", ctx do
    sent = send_week(ctx)
    {view, _html} = open_planning(ctx)

    html =
      render_submit(view, "plan_history_reopen", %{
        "sent_id" => "#{sent.id}",
        "week" => Date.to_iso8601(Date.add(ctx.week, -28)),
        "mode" => "fill_gaps"
      })

    assert html =~ "That week is over."
    assert PlanDrafts.get_pending(ctx.pro.id, ctx.client.id) == nil
  end

  test "another nutritionist's sent week cannot be opened or reopened", ctx do
    # A client has one nutritionist, so theirs is a week for a client of their own.
    other_pro = Mehungry.AccountsFixtures.user_fixture()
    other_client = Mehungry.AccountsFixtures.user_fixture()

    Repo.insert!(%TutorClientAssignment{
      professional_id: other_pro.id,
      client_id: other_client.id
    })

    theirs = send_week(ctx, other_pro, other_client)

    {view, _html} = open_planning(ctx)

    html = render_click(view, "plan_history_open", %{"id" => "#{theirs.id}"})
    assert html =~ "This sent week was not found."
    refute has_element?(view, "#plan-history-week")

    html =
      render_submit(view, "plan_history_reopen", %{
        "sent_id" => "#{theirs.id}",
        "week" => Date.to_iso8601(ctx.week),
        "mode" => "fill_gaps"
      })

    assert html =~ "This sent week was not found."
    assert PlanDrafts.get_pending(ctx.pro.id, ctx.client.id) == nil
    assert PlanDrafts.get_pending(other_pro.id, other_client.id) == nil
  end

  test "a sent week of another client of the same nutritionist cannot be used here", ctx do
    other_client = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: ctx.pro.id, client_id: other_client.id})
    other = send_week(ctx, ctx.pro, other_client)

    {view, _html} = open_planning(ctx)

    html = render_click(view, "plan_history_open", %{"id" => "#{other.id}"})
    assert html =~ "This sent week was not found."
    refute html =~ "Lentil soup"

    render_submit(view, "plan_history_reopen", %{
      "sent_id" => "#{other.id}",
      "week" => Date.to_iso8601(ctx.week),
      "mode" => "fill_gaps"
    })

    assert PlanDrafts.get_pending(ctx.pro.id, ctx.client.id) == nil
    assert PlanDrafts.get_pending(ctx.pro.id, other_client.id) == nil
  end

  test "the panel in Greek", ctx do
    sent = send_week(ctx)
    conn = Plug.Conn.put_session(ctx.conn, "locale", "el")
    {view, html} = open_planning(ctx, conn)

    assert html =~ "Εβδομάδες που στάλθηκαν στον πελάτη"
    assert html =~ "Η λίστα ξεκινά τον Δεκέμβριο 2026"
    assert html =~ "στάλθηκε από το πλάνο"
    assert html =~ "1 γεύμα"

    html = view |> element("#plan-history-view-#{sent.id}") |> render_click()
    assert html =~ "Όπως ήταν όταν στάλθηκε."
    assert html =~ "Άνοιγμα ξανά ως προσχέδιο"
    assert html =~ "Συμπλήρωση μόνο των κενών γευμάτων"
  end

  test "the Plan page links to the sent weeks", ctx do
    {:ok, view, _html} =
      ctx.conn
      |> put_connect_params(%{"viewport" => %{"width" => 1200}})
      |> live("/nutritionist/clients/#{ctx.client.id}/plan/#{Date.to_iso8601(ctx.week)}")

    assert has_element?(
             view,
             ~s|#sent-weeks-link[href="/nutritionist/clients/#{ctx.client.id}?tab=planning#plan-history"]|,
             "Sent weeks"
           )
  end
end
