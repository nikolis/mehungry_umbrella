defmodule MehungryWeb.NutritionistLive.PlanAdherenceTest do
  @moduledoc """
  Outside review D-3: the client file's Plan tab shows, per week, how many of
  the meals the nutritionist planned the client marked as eaten in the app —
  only to that nutritionist, only with the client's health-data consent, and
  never the client's day notes.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.FoodFixtures

  alias Mehungry.{History, Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.TutorClientAssignment

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    client = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    # The weeks show only with the client's health-data consent.
    {:ok, _} =
      Professionals.grant_clinical_consent(client.id, Professionals.clinical_consent_version())

    {:ok, record} = Professionals.ensure_client_record(pro.id, client)
    {:ok, _} = Professionals.update_client_record(record, %{full_name: "Aoife Byrne"})

    recipe = recipe_fixture(client, %{title: "Lentil soup"})
    # Two days back: a past day in any workspace zone.
    day = Date.add(Date.utc_today(), -2)

    %{conn: log_in_user(conn, pro), pro: pro, client: client, recipe: recipe, day: day}
  end

  defp planned_meal(ctx, client \\ nil, added_by \\ nil) do
    client = client || ctx.client

    {:ok, meal} =
      History.create_user_meal(
        %{
          user_id: client.id,
          title: "Lunch",
          meal_type: "lunch",
          start_dt: NaiveDateTime.new!(ctx.day, ~T[12:00:00]),
          recipe_user_meals: [
            %{recipe_id: ctx.recipe.id, cooking: true, cooking_portions: 2, consume_portions: 1}
          ]
        },
        added_by: added_by || ctx.pro.id
      )

    Repo.preload(meal, :recipe_user_meals)
  end

  defp tick(meal) do
    {:ok, _} = History.toggle_recipe_consumed(meal, hd(meal.recipe_user_meals))
    meal
  end

  defp open_planning(conn, client_id) do
    {:ok, view, html} = live(conn, "/nutritionist/clients/#{client_id}?tab=planning")
    {view, html}
  end

  test "shows the planned-vs-marked count per week and the caveat", ctx do
    planned_meal(ctx) |> tick()
    planned_meal(ctx)

    {view, html} = open_planning(ctx.conn, ctx.client.id)

    assert has_element?(view, "#plan-adherence h2", "Planned meals marked eaten")
    assert html =~ "Unmarked does not mean uneaten"

    monday = Date.beginning_of_week(ctx.day)

    assert has_element?(
             view,
             "#plan-adherence-#{Date.to_iso8601(monday)}",
             "1 of 2 planned meals marked eaten"
           )

    assert has_element?(view, "#plan-adherence-weeks", "No planned meals")
  end

  test "the card is hidden when nothing with a recipe was planned", ctx do
    # The client's own meal, ticked: not the nutritionist's plan.
    planned_meal(ctx, nil, ctx.client.id) |> tick()

    {view, _html} = open_planning(ctx.conn, ctx.client.id)
    refute has_element?(view, "#plan-adherence")
  end

  test "planned but nothing marked", ctx do
    planned_meal(ctx)

    {view, _html} = open_planning(ctx.conn, ctx.client.id)

    assert has_element?(view, "#plan-adherence-none", "Nothing marked eaten in the last 8 weeks.")
    refute has_element?(view, "#plan-adherence-weeks")
  end

  test "a client with no login is told apart", ctx do
    {:ok, %{user: managed}} = Professionals.create_managed_client(ctx.pro.id, "Eleni")
    planned_meal(ctx, managed)

    {view, _html} = open_planning(ctx.conn, managed.id)

    assert has_element?(
             view,
             "#plan-adherence-no-login",
             "This client has no login, so they can't mark meals as eaten."
           )
  end

  test "another nutritionist cannot open it", ctx do
    planned_meal(ctx) |> tick()
    other = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(other.id, %{tier: "pro", status: "active"})
    conn = log_in_user(build_conn(), other)

    assert {:error, {:redirect, %{to: "/nutritionist/clients"}}} =
             live(conn, "/nutritionist/clients/#{ctx.client.id}?tab=planning")
  end

  test "the client's day notes never appear", ctx do
    planned_meal(ctx) |> tick()
    {:ok, _} = History.upsert_day_note(ctx.client.id, ctx.day, "Skipped dinner, felt awful")

    {view, html} = open_planning(ctx.conn, ctx.client.id)

    assert has_element?(view, "#plan-adherence")
    refute html =~ "Skipped dinner"
    refute render(view) =~ "Skipped dinner"
  end

  test "renders in Greek", ctx do
    planned_meal(ctx) |> tick()
    conn = Plug.Conn.put_session(ctx.conn, "locale", "el")

    {view, _html} = open_planning(conn, ctx.client.id)

    assert has_element?(
             view,
             "#plan-adherence h2",
             "Προγραμματισμένα γεύματα που σημειώθηκαν ως φαγωμένα"
           )

    assert render(view) =~ "1 από 1 προγραμματισμένο γεύμα σημειωμένο ως φαγωμένο"
  end

  describe "without the client's health-data consent" do
    setup ctx do
      {:ok, _} = Professionals.withdraw_clinical_consent(ctx.client.id)
      :ok
    end

    test "says why and offers to request it; no counts", ctx do
      planned_meal(ctx) |> tick()

      {view, html} = open_planning(ctx.conn, ctx.client.id)

      assert has_element?(view, "#plan-adherence h2", "Planned meals marked eaten")

      assert has_element?(
               view,
               "#plan-adherence-consent",
               "Shown once the client gives consent to share health information."
             )

      refute has_element?(view, "#plan-adherence-weeks")
      refute html =~ "marked eaten in the last"
      refute html =~ "1 of 1"

      view |> element("#plan-adherence-consent-request") |> render_click()
      assert has_element?(view, "#plan-adherence-consent-sent")
    end

    test "hidden when the nutritionist planned nothing", ctx do
      planned_meal(ctx, nil, ctx.client.id) |> tick()

      {view, _html} = open_planning(ctx.conn, ctx.client.id)
      refute has_element?(view, "#plan-adherence")
    end

    test "the no-login line wins", ctx do
      {:ok, %{user: managed}} = Professionals.create_managed_client(ctx.pro.id, "Eleni")
      planned_meal(ctx, managed)

      {view, _html} = open_planning(ctx.conn, managed.id)

      assert has_element?(view, "#plan-adherence-no-login")
      refute has_element?(view, "#plan-adherence-consent")
    end

    test "in Greek", ctx do
      planned_meal(ctx) |> tick()
      conn = Plug.Conn.put_session(ctx.conn, "locale", "el")

      {view, _html} = open_planning(conn, ctx.client.id)

      assert has_element?(
               view,
               "#plan-adherence-consent",
               "Εμφανίζεται όταν ο πελάτης δώσει συγκατάθεση να μοιράζεται πληροφορίες υγείας."
             )
    end
  end
end
