defmodule MehungryWeb.NutritionistLive.ClientCalendarConsentTest do
  @moduledoc """
  Outside review D-3/D-7 follow-up: until the client gives health-data consent
  the nutritionist's Plan, plan status and printout show — and the Plan
  touches — only the meals the nutritionist planned and the client never
  changed. A banner says so and asks for consent. With consent nothing
  changes; a client with no login gets no banner.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{History, Professionals, Repo, Subscriptions}
  alias Mehungry.History.UserMeal
  alias Mehungry.Professionals.TutorClientAssignment

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    client = Mehungry.AccountsFixtures.user_fixture()
    other = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

    # Next week: every day can still be changed.
    monday = Date.add(Date.beginning_of_week(Date.utc_today()), 7)

    ctx = %{pro: pro, client: client, monday: monday}

    meals = %{
      planned: meal(ctx, monday, "dinner", "Prescribed soup", pro.id),
      own: meal(ctx, monday, "lunch", "Client pie", client.id),
      changed:
        ctx
        |> meal(monday, "breakfast", "Changed stew", pro.id)
        |> Ecto.Changeset.change(client_changed_at: ~N[2026-01-01 10:00:00])
        |> Repo.update!(),
      other: meal(ctx, Date.add(monday, 1), "lunch", "Other plan", other.id)
    }

    conn =
      conn
      |> log_in_user(pro)
      |> put_connect_params(%{"viewport" => %{"width" => 1280}})

    Map.merge(ctx, %{conn: conn, meals: meals})
  end

  defp meal(ctx, date, meal_type, name, added_by) do
    {:ok, meal} =
      History.create_user_meal(
        %{
          user_id: ctx.client.id,
          title: History.MealType.label(meal_type),
          meal_type: meal_type,
          start_dt: NaiveDateTime.new!(date, ~T[00:00:00]),
          free_food_user_meals: [%{name: name, grams: 100.0, nutrients_per_100g: %{}}]
        },
        added_by: added_by
      )

    meal
  end

  defp consent(ctx) do
    {:ok, _} =
      Professionals.grant_clinical_consent(
        ctx.client.id,
        Professionals.clinical_consent_version()
      )
  end

  defp plan(ctx), do: "/nutritionist/clients/#{ctx.client.id}/plan/#{ctx.monday}"

  describe "the Plan without consent" do
    test "shows only the nutritionist's untouched meals, with a banner", ctx do
      {:ok, view, html} = live(ctx.conn, plan(ctx))

      assert html =~ "Prescribed soup"
      refute html =~ "Client pie"
      refute html =~ "Changed stew"
      refute html =~ "Other plan"
      refute html =~ "logged by the client"
      refute html =~ "changed by the client"

      assert has_element?(
               view,
               "#plan-consent",
               "Only the meals you planned are shown."
             )

      view |> element("#plan-consent-request") |> render_click()
      assert has_element?(view, "#plan-consent-sent")
      refute has_element?(view, "#plan-consent-request")
    end

    test "the nutritionist's own meal opens; a hidden one is 'not found'", ctx do
      {:ok, _view, _html} =
        live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/edit/#{ctx.meals.planned.id}")

      for hidden <- [ctx.meals.own, ctx.meals.changed, ctx.meals.other] do
        assert {:error, {:live_redirect, %{flash: flash}}} =
                 live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/edit/#{hidden.id}")

        assert flash["error"] =~ "Meal not found"
      end
    end

    test "a hidden meal can't be deleted", ctx do
      {:ok, view, _html} = live(ctx.conn, plan(ctx))

      html = render_click(view, "delete_user_meal", %{"id" => to_string(ctx.meals.own.id)})

      assert html =~ "Meal not found."
      assert Repo.get(UserMeal, ctx.meals.own.id)
    end

    test "copy day brings only the nutritionist's meal and counts it so", ctx do
      {:ok, view, _html} = live(ctx.conn, plan(ctx))
      to = Date.add(ctx.monday, 3)

      view
      |> element(~s(button[phx-click="copy_day_open"][phx-value-date="#{ctx.monday}"]))
      |> render_click()

      html = view |> form("#copy-day-form", %{"to" => Date.to_iso8601(to)}) |> render_submit()

      assert html =~ "Copied 1 meal onto"
      assert [%{added_by_id: pid}] = History.list_user_meals_in_range(ctx.client.id, to, to)
      assert pid == ctx.pro.id
    end

    test "the template preview counts only what applying would replace", ctx do
      # A template from a later week of the nutritionist's own recipe meal.
      later = Date.add(ctx.monday, 14)
      recipe = Mehungry.FoodFixtures.recipe_fixture(ctx.pro, %{title: "Template bowl"})

      {:ok, _} =
        History.create_user_meal(
          %{
            user_id: ctx.client.id,
            title: "Lunch",
            meal_type: "lunch",
            start_dt: NaiveDateTime.new!(later, ~T[12:00:00]),
            recipe_user_meals: [
              %{recipe_id: recipe.id, cooking: true, cooking_portions: 2, consume_portions: 1}
            ]
          },
          added_by: ctx.pro.id
        )

      {:ok, %{plan: template}} =
        Mehungry.MealBlueprints.save_week_as_template(
          ctx.pro.id,
          ctx.client.id,
          later,
          "Week",
          planned_by: ctx.pro.id
        )

      {:ok, view, _html} = live(ctx.conn, plan(ctx))

      preview =
        view
        |> element("#apply-template-form")
        |> render_change(%{
          "assign" => %{
            "plan_id" => to_string(template.id),
            "start_date" => Date.to_iso8601(ctx.monday)
          }
        })

      assert preview =~ "Applying replaces 1 meal already on these days."
    end

    test "consent withdrawn while the page is open applies on the next week load", ctx do
      consent(ctx)
      {:ok, view, html} = live(ctx.conn, plan(ctx))
      assert html =~ "Client pie"

      {:ok, _} = Professionals.withdraw_clinical_consent(ctx.client.id)

      html =
        view
        |> element("#plan-next-week")
        |> render_click()

      refute html =~ "Client pie"

      # A guard on one meal reads the scope again, not the loaded week.
      assert render_click(view, "delete_user_meal", %{"id" => to_string(ctx.meals.own.id)}) =~
               "Meal not found."
    end

    test "a copy started after a withdrawal copies only the nutritionist's meal", ctx do
      consent(ctx)
      {:ok, view, _html} = live(ctx.conn, plan(ctx))

      {:ok, _} = Professionals.withdraw_clinical_consent(ctx.client.id)
      to = Date.add(ctx.monday, 3)

      view
      |> element(~s(button[phx-click="copy_day_open"][phx-value-date="#{ctx.monday}"]))
      |> render_click()

      html = view |> form("#copy-day-form", %{"to" => Date.to_iso8601(to)}) |> render_submit()

      assert html =~ "Copied 1 meal onto"
      assert [%{added_by_id: pid}] = History.list_user_meals_in_range(ctx.client.id, to, to)
      assert pid == ctx.pro.id
    end
  end

  describe "with consent" do
    test "everything shows, as before, and no banner", ctx do
      consent(ctx)
      {:ok, view, html} = live(ctx.conn, plan(ctx))

      assert html =~ "Client pie"
      assert html =~ "Changed stew"
      assert html =~ "Other plan"
      refute has_element?(view, "#plan-consent")
    end
  end

  test "a client with no login gets no banner", ctx do
    {:ok, %{user: managed}} = Professionals.create_managed_client(ctx.pro.id, "Eleni")

    {:ok, view, _html} =
      live(ctx.conn, "/nutritionist/clients/#{managed.id}/plan/#{ctx.monday}")

    refute has_element?(view, "#plan-consent")
  end

  describe "other views of the week without consent" do
    test "the client file's plan status counts only the nutritionist's meal", ctx do
      {:ok, view, _html} =
        live(
          ctx.conn,
          "/nutritionist/clients/#{ctx.client.id}?tab=planning&week=#{ctx.monday}"
        )

      assert has_element?(view, "#plan-status-state", "1 meal planned")

      consent(ctx)

      {:ok, view, _html} =
        live(
          ctx.conn,
          "/nutritionist/clients/#{ctx.client.id}?tab=planning&week=#{ctx.monday}"
        )

      assert has_element?(view, "#plan-status-state", "4 meals planned")
    end

    test "the nutritionist's printout leaves out the client's meals; the client's does not",
         ctx do
      {:ok, _view, html} =
        live(
          ctx.conn,
          "/nutritionist/clients/#{ctx.client.id}/plan/print?week=#{ctx.monday}&lang=en"
        )

      assert html =~ "Prescribed soup"
      refute html =~ "Client pie"
      refute html =~ "Changed stew"

      client_conn = log_in_user(build_conn(), ctx.client)

      {:ok, _view, html} =
        live(client_conn, "/en/my-nutritionist/plan?week=#{Date.to_iso8601(ctx.monday)}")

      assert html =~ "Prescribed soup"
      assert html =~ "Client pie"
      assert html =~ "Changed stew"
    end
  end
end
