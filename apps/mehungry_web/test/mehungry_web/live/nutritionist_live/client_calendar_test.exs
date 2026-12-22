defmodule MehungryWeb.NutritionistLive.ClientCalendarTest do
  @moduledoc """
  Regression tests for the nutritionist client meal-planning calendar.

  These guard the create/edit-meal flow that was previously missing: the
  calendar's "Add Meal" button and per-meal edit buttons fire events that
  `push_patch` to `/nutritionist/clients/:id/calendar/:date/:title` and
  `/nutritionist/clients/:id/calendar/edit/:meal_id`. If those routes,
  `apply_action` clauses, or the modal are dropped again, these tests fail.
  """
  use MehungryWeb.ConnCase

  import Mehungry.FoodFixtures
  import Phoenix.LiveViewTest

  import Ecto.Query

  alias Mehungry.History
  alias Mehungry.Professionals.TutorClientAssignment
  alias Mehungry.Repo
  alias Mehungry.Subscriptions

  setup %{conn: conn} do
    nutritionist = Mehungry.AccountsFixtures.user_fixture()
    client = Mehungry.AccountsFixtures.user_fixture()

    # The :nutritionist live_session requires a "pro" subscription tier.
    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    {:ok, _assignment} =
      %TutorClientAssignment{}
      |> TutorClientAssignment.changeset(%{
        professional_id: nutritionist.id,
        client_id: client.id
      })
      |> Repo.insert()

    # The nutritionist sees the client's own meals only with their
    # health-data consent (D-3/D-7 follow-up).
    {:ok, _} =
      Mehungry.Professionals.grant_clinical_consent(
        client.id,
        Mehungry.Professionals.clinical_consent_version()
      )

    # The calendar widget only renders (instead of a loading spinner) once it
    # knows the viewport width, which is read from the LiveView connect params.
    conn =
      conn
      |> log_in_user(nutritionist)
      |> Phoenix.LiveViewTest.put_connect_params(%{"viewport" => %{"width" => 1280}})

    %{conn: conn, nutritionist: nutritionist, client: client}
  end

  defp client_meal(client) do
    recipe = recipe_fixture(client)

    {:ok, meal} =
      History.create_user_meal(%{
        start_dt: NaiveDateTime.utc_now(),
        end_dt: NaiveDateTime.utc_now(),
        user_id: client.id,
        title: "Client lunch",
        recipe_user_meals: [
          %{recipe_id: recipe.id, consume_portions: 1, cooking: true, cooking_portions: 1}
        ]
      })

    meal
  end

  describe "meal creation flow" do
    test "the editor grid renders with in-cell add affordances", %{
      conn: conn,
      client: client
    } do
      {:ok, view, html} = live(conn, "/nutritionist/clients/#{client.id}/plan")
      assert html =~ "Plan"
      # The week grid lays meal-type rows out with per-cell "add" controls.
      assert html =~ "Breakfast"
      assert has_element?(view, ~s(button[phx-click="add_cell"]))
    end

    test "meal cards show what is eaten and its kcal; totals read against the range", %{
      conn: conn,
      client: client
    } do
      {:ok, _} =
        client.id
        |> Mehungry.Accounts.get_user_profile_by_user_id()
        |> Mehungry.Accounts.update_user_profile(%{daily_calorie_target: 2000})

      {recipe, _ids} = macro_recipe_fixture(client)

      {:ok, _meal} =
        History.create_user_meal(%{
          start_dt: NaiveDateTime.utc_now(),
          end_dt: NaiveDateTime.utc_now(),
          user_id: client.id,
          title: "Client lunch",
          meal_type: "lunch",
          recipe_user_meals: [
            %{recipe_id: recipe.id, consume_portions: 0.5, cooking: true, cooking_portions: 1}
          ]
        })

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")
      grid = view |> element(~s([style*="grid-template-columns"])) |> render()

      assert grid =~ ~r/0\.5 portions · \d+ kcal/
      # One calorie expression, the range (8-H): 2,000 kcal ± 10%.
      assert grid =~ "Range 1800–2200 kcal"
      assert grid =~ ~r/\d+ kcal under/
      refute grid =~ "% of target"
    end

    test "clicking an empty cell opens the meal form modal pre-set to that day/type", %{
      conn: conn,
      client: client
    } do
      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")
      today = Date.utc_today() |> Date.to_iso8601()

      # Today's breakfast cell is empty → its "+ add" routes through `add_cell`
      # -> push_patch(:new). It must land on a real route (the whole chain) ...
      # (Scoped to the desktop grid; the mobile focus-day view renders a twin.)
      view
      |> element(
        ~s([style*="grid-template-columns"] button[phx-click="add_cell"][phx-value-date="#{today}"][phx-value-type="breakfast"])
      )
      |> render_click()

      path = assert_patch(view)
      assert path =~ ~r{^/nutritionist/clients/#{client.id}/plan/.+}

      # ...and the modal only renders for the :new/:edit live actions, so its
      # presence proves the whole create-meal chain resolved.
      assert has_element?(view, "#client_calendar_modal")
    end

    test "navigating directly to the :new route renders the modal", %{
      conn: conn,
      client: client
    } do
      today = Date.utc_today() |> Date.to_iso8601()

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/#{today}/breakfast")

      assert has_element?(view, "#client_calendar_modal")
    end
  end

  describe "macro targets (C-8)" do
    setup %{client: client} do
      {recipe, _ids} = macro_recipe_fixture(client)

      {:ok, _meal} =
        History.create_user_meal(%{
          start_dt: NaiveDateTime.utc_now(),
          end_dt: NaiveDateTime.utc_now(),
          user_id: client.id,
          title: "Client lunch",
          meal_type: "lunch",
          recipe_user_meals: [
            %{recipe_id: recipe.id, consume_portions: 1, cooking: true, cooking_portions: 1}
          ]
        })

      :ok
    end

    defp file_with_split(nutritionist, client, split) do
      {:ok, record} =
        Mehungry.Professionals.create_client_record(%{
          professional_id: nutritionist.id,
          user_id: client.id,
          full_name: "Macro Client"
        })

      {:ok, _intake} =
        Mehungry.Professionals.create_intake(
          Map.merge(%{"professional_client_id" => record.id, "target_kcal" => 2000}, split)
        )

      record
    end

    test "each day's protein, carbohydrate and fat read against the targets", %{
      conn: conn,
      nutritionist: nutritionist,
      client: client
    } do
      # 2,000 kcal at 49 / 50 / 1: 245 g protein, 250 g carbohydrate, 2 g fat.
      file_with_split(nutritionist, client, %{
        "target_protein_pct" => 49,
        "target_carbs_pct" => 50,
        "target_fat_pct" => 1
      })

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      assert view |> element("#plan-macro-targets") |> render() =~ "P 245 g · C 250 g · F 2 g"

      day = view |> element("#macros-#{Date.utc_today()}") |> render()
      assert day =~ ~r/P \d+ \/ 245/
      assert day =~ ~r/C \d+ \/ 250/
      # The dish's fat is far above 2 g: marked, in words too.
      assert day =~ ~r/F \d+ \/ 2<span[^>]*>▲/
      assert day =~ ~r/Fat \d+ g of 2 g target, above target/
      assert day =~ ~r/Protein \d+ g of 245 g target, below target/

      # The phone's day total carries the same three figures.
      assert view |> element("#focus-macros") |> render() =~ ~r/P \d+ \/ 245/
    end

    test "without macro targets the plain line stays", %{
      conn: conn,
      nutritionist: nutritionist,
      client: client
    } do
      file_with_split(nutritionist, client, %{})

      {:ok, view, html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      refute has_element?(view, "#plan-macro-targets")
      refute has_element?(view, "#macros-#{Date.utc_today()}")
      refute has_element?(view, "#focus-macros")
      assert html =~ ~r/P \d+ · C \d+ · F \d+/
    end

    test "another nutritionist reads no targets and cannot open the plan", %{
      conn: conn,
      nutritionist: nutritionist,
      client: client
    } do
      file_with_split(nutritionist, client, %{
        "target_protein_pct" => 25,
        "target_carbs_pct" => 45,
        "target_fat_pct" => 30
      })

      other = Mehungry.AccountsFixtures.user_fixture()
      {:ok, _} = Subscriptions.upsert_subscription(other.id, %{tier: "pro", status: "active"})

      assert Mehungry.Professionals.client_macro_targets(other.id, client.id) == nil

      conn =
        Phoenix.ConnTest.build_conn()
        |> log_in_user(other)
        |> Phoenix.LiveViewTest.put_connect_params(%{"viewport" => %{"width" => 1280}})

      assert {:error, {_redirect, _}} = live(conn, "/nutritionist/clients/#{client.id}/plan")
    end
  end

  describe "meal dialog" do
    setup %{client: client} do
      date = Date.add(Date.utc_today(), 1)
      %{date: date, path: "/nutritionist/clients/#{client.id}/plan/#{date}/Meal"}
    end

    test "explains itself on a phone: search hint, Cook / Eat, Unsorted (5-H)", %{
      conn: conn,
      path: path
    } do
      {:ok, view, html} = live(conn, path)

      assert html =~ "Search recipes — e.g. lentil"
      assert html =~ "Cook: portions made"
      # A meal opened with no slot is Unsorted, and says what that means.
      assert html =~ "Unsorted: eaten some time that day"
      refute has_element?(view, "#meal-total-kcal")
    end

    test "says which day it is for and starts at one portion", %{
      conn: conn,
      date: date,
      path: path
    } do
      {:ok, view, _html} = live(conn, path)

      assert view |> element("#client_calendar_modal h2") |> render() =~
               Calendar.strftime(date, "%A %-d %B")

      assert has_element?(
               view,
               ~s(input[name="user_meal[recipe_user_meals][0][cooking_portions]"][value="1"])
             )

      assert has_element?(
               view,
               ~s(input[name="user_meal[recipe_user_meals][0][consume_portions]"][value="1"])
             )
    end

    test "is named by its day and says which meal type is chosen", %{
      conn: conn,
      client: client
    } do
      # Today: always on the week the grid opens on, and never locked.
      date = Date.utc_today()
      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      # (Today's add button is on both the desktop grid and the phone day view.)
      render_click(view, "add_cell", %{"date" => Date.to_iso8601(date), "type" => "lunch"})

      # The modal is aria-labelledby "<id>-title": the day heading carries it.
      assert has_element?(view, "#client_calendar_modal-title[tabindex='-1']")
      assert has_element?(view, ~s(button[phx-value-meal_type="lunch"][aria-pressed="true"]))
      assert has_element?(view, ~s(button[phx-value-meal_type="dinner"][aria-pressed="false"]))
    end

    test "grid controls say which slot and day they belong to", %{
      conn: conn,
      client: client
    } do
      date = Date.utc_today()
      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      label = "Add a meal — Lunch, " <> Calendar.strftime(date, "%A %-d %B")

      assert has_element?(
               view,
               ~s(button[phx-value-date="#{date}"][phx-value-type="lunch"][aria-label="#{label}"])
             )
    end

    test "saving with nothing picked says what is missing", %{conn: conn, path: path} do
      {:ok, view, _html} = live(conn, path)

      html = view |> form("#client_calendar_modal form") |> render_submit()

      assert html =~ "Pick a recipe or an ingredient first."
      # One message for the whole dialog, not a second one on the empty picker.
      refute html =~ "Choose a recipe"
      assert has_element?(view, "#client_calendar_modal")

      # Saving again still reads the date (the re-rendered field used to carry
      # a time and broke the second save) ...
      assert view |> form("#client_calendar_modal form") |> render_submit() =~
               "Pick a recipe or an ingredient first."

      # ... and the other tab still has a row to fill in.
      view |> element("#client_calendar_modal button", "Ingredient") |> render_click()

      assert has_element?(
               view,
               ~s(input[name="user_meal[ingredient_user_meals][0][quantity]"][value="1"])
             )
    end
  end

  describe "week grid" do
    test "with no calorie target the totals link to the client file", %{
      conn: conn,
      client: client
    } do
      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      assert has_element?(
               view,
               ~s(a[href="/nutritionist/clients/#{client.id}?tab=overview"]),
               "Set a calorie target"
             )
    end

    test "a week that is over is read-only and offers a way back", %{
      conn: conn,
      client: client
    } do
      past = Date.utc_today() |> Date.beginning_of_week() |> Date.add(-14)
      {:ok, view, html} = live(conn, "/nutritionist/clients/#{client.id}/plan/#{past}")

      refute html =~ "AI draft week"
      refute has_element?(view, ~s(button[phx-click="add_cell"]))
      assert html =~ "This week is over"

      # The week is navigated from the page header (7-E).
      view |> element("#plan-this-week") |> render_click()

      this_week = Date.utc_today() |> Date.beginning_of_week()
      assert_patch(view, "/nutritionist/clients/#{client.id}/plan/#{this_week}")
      assert render(view) =~ "AI draft week"
    end
  end

  describe "past meals" do
    setup %{client: client} do
      recipe = recipe_fixture(client)
      past = NaiveDateTime.utc_now() |> NaiveDateTime.add(-3 * 86_400)

      {:ok, meal} =
        History.create_user_meal(%{
          start_dt: past,
          end_dt: past,
          user_id: client.id,
          title: "Old lunch",
          meal_type: "lunch",
          recipe_user_meals: [
            %{recipe_id: recipe.id, consume_portions: 1, cooking: true, cooking_portions: 1}
          ]
        })

      %{meal: meal}
    end

    test "open read-only: no save, no delete, a note why", %{
      conn: conn,
      client: client,
      meal: meal
    } do
      {:ok, view, html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/edit/#{meal.id}")

      assert html =~ "This day has passed"
      assert has_element?(view, "#client_calendar_modal")
      refute has_element?(view, "#client_calendar_modal button[type=submit]")
      refute has_element?(view, ~s(#client_calendar_modal button[phx-click="delete_user_meal"]))
      refute has_element?(view, ~s(button[name="then_adapt"]))
    end

    test "the grid lets you open them", %{conn: conn, client: client, meal: meal} do
      date = NaiveDateTime.to_date(meal.start_dt)
      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan/#{date}")

      assert has_element?(view, ~s(button[phx-click="edit_modal"][phx-value-id="#{meal.id}"]))
    end

    test "can't be deleted by a direct event", %{conn: conn, client: client, meal: meal} do
      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      render_hook(view, "delete_user_meal", %{"id" => Integer.to_string(meal.id)})

      assert Repo.get(Mehungry.History.UserMeal, meal.id)
    end
  end

  describe "AI draft" do
    test "the client calendar exposes the client-aware AI draft trigger", %{
      conn: conn,
      client: client
    } do
      {:ok, view, html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      # The trigger + its (collapsed) prompt panel are present, tailored to the client.
      assert html =~ "AI draft week"
      assert html =~ "tailored to this client"
      assert has_element?(view, ~s(form[phx-submit="ai_plan_week"]))
    end
  end

  describe "meal editing flow" do
    test "the edit route renders the modal for a meal owned by the client", %{
      conn: conn,
      client: client
    } do
      meal = client_meal(client)

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/edit/#{meal.id}")

      assert has_element?(view, "#client_calendar_modal")
    end

    test "a nutritionist cannot edit a meal that does not belong to their client", %{
      conn: conn,
      client: client
    } do
      other_user = Mehungry.AccountsFixtures.user_fixture()
      foreign_meal = client_meal(other_user)

      # The guard patches back to the plain calendar with a flash, which
      # LiveViewTest surfaces as a live_redirect — the modal is never shown.
      assert {:error, {:live_redirect, %{to: to, flash: flash}}} =
               live(conn, "/nutritionist/clients/#{client.id}/plan/edit/#{foreign_meal.id}")

      assert to == "/nutritionist/clients/#{client.id}/plan"
      assert flash["error"] =~ "Meal not found"
    end

    test "saving closes the dialog and confirms", %{conn: conn, client: client} do
      meal = client_meal(client)

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/edit/#{meal.id}")

      # What `CalendarLive.MealFormComponent` sends after a successful save;
      # with no handler the LiveView crashed and reopened the dialog.
      send(view.pid, {:meal_saved, %{return_to: "/ignored", flash: nil}})

      assert_patch(view, "/nutritionist/clients/#{client.id}/plan")
      refute has_element?(view, "#client_calendar_modal")
      assert render(view) =~ "Meal saved."
    end

    test "deleting closes the dialog, and the old edit link no longer crashes", %{
      conn: conn,
      client: client
    } do
      meal = client_meal(client)
      path = "/nutritionist/clients/#{client.id}/plan/edit/#{meal.id}"

      {:ok, view, _html} = live(conn, path)
      view |> element(~s(button[phx-click="delete_user_meal"])) |> render_click()

      assert_patch(view, "/nutritionist/clients/#{client.id}/plan")
      refute has_element?(view, "#client_calendar_modal")
      assert render(view) =~ "Meal deleted."
      assert Repo.get(Mehungry.History.UserMeal, meal.id) == nil

      assert {:error, {:live_redirect, %{flash: flash}}} = live(conn, path)
      assert flash["error"] =~ "Meal not found"
    end
  end

  describe "who added a meal" do
    test "a meal the client logged is marked; the nutritionist's is not", %{
      conn: conn,
      client: client,
      nutritionist: nutritionist
    } do
      food = fn name -> [%{name: name, grams: 100.0, nutrients_per_100g: %{}}] end
      at = NaiveDateTime.new!(Date.utc_today(), ~T[00:00:00])

      {:ok, _} =
        History.create_user_meal(
          %{
            start_dt: at,
            user_id: client.id,
            title: "Lunch",
            meal_type: "lunch",
            free_food_user_meals: food.("Client pie")
          },
          added_by: client.id
        )

      {:ok, _} =
        History.create_user_meal(
          %{
            start_dt: at,
            user_id: client.id,
            title: "Dinner",
            meal_type: "dinner",
            free_food_user_meals: food.("Prescribed soup")
          },
          added_by: nutritionist.id
        )

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      assert has_element?(
               view,
               ~s(button[aria-label^="Edit Client pie"][aria-label*="logged by the client"])
             )

      refute has_element?(
               view,
               ~s(button[aria-label^="Edit Prescribed soup"][aria-label*="logged by the client"])
             )

      assert render(view) =~ "logged by the client, not part of your plan"
    end

    test "a planned meal the client changed is marked (8-D)", %{
      conn: conn,
      client: client,
      nutritionist: nutritionist
    } do
      at = NaiveDateTime.new!(Date.utc_today(), ~T[00:00:00])

      {:ok, meal} =
        History.create_user_meal(
          %{
            start_dt: at,
            user_id: client.id,
            title: "Dinner",
            meal_type: "dinner",
            free_food_user_meals: [
              %{name: "Prescribed soup", grams: 300.0, nutrients_per_100g: %{}}
            ]
          },
          added_by: nutritionist.id
        )

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")
      refute render(view) =~ "changed by the client"

      {:ok, _} = History.update_user_meal(meal, %{meal_type: "lunch"}, changed_by: client.id)

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      assert has_element?(
               view,
               ~s(button[aria-label^="Edit Prescribed soup"][aria-label*="changed by the client"])
             )

      refute has_element?(view, ~s(button[aria-label*="logged by the client"]))
      assert render(view) =~ "the client changed it since"
    end

    test "meals the nutritionist adds or copies are recorded as theirs", %{
      conn: conn,
      client: client,
      nutritionist: nutritionist
    } do
      meal = client_meal(client)
      from = NaiveDateTime.to_date(meal.start_dt)
      to = Date.add(from, 1)

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      view
      |> element(~s(button[phx-click="copy_day_open"][phx-value-date="#{from}"]))
      |> render_click()

      view |> form("#copy-day-form", %{"to" => Date.to_iso8601(to)}) |> render_submit()

      assert [%{added_by_id: added_by}] = History.list_user_meals_in_range(client.id, to, to)
      assert added_by == nutritionist.id
    end
  end

  describe "add to several days" do
    setup %{client: client} do
      %{recipe: recipe_fixture(client), today: Date.utc_today()}
    end

    defp open_days_dialog(conn, client, type \\ "lunch") do
      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      view
      |> element(
        ~s([style*="grid-template-columns"] button[phx-click="add_days_open"][phx-value-type="#{type}"])
      )
      |> render_click()

      view
    end

    defp open_days(today) do
      week = Date.beginning_of_week(today)
      Enum.filter(Enum.map(0..6, &Date.add(week, &1)), &(Date.compare(&1, today) != :lt))
    end

    test "the row label opens the dialog with a day picker instead of slot buttons", ctx do
      view = open_days_dialog(ctx.conn, ctx.client)

      assert_patch(view)
      assert has_element?(view, "#client_calendar_modal", "Add to Lunch")
      assert has_element?(view, ~s(button[phx-click="toggle_day"]))
      refute has_element?(view, ~s(button[phx-click="set_meal_type"]))
    end

    test "a recipe on the chosen days lands on each, recorded as the nutritionist's", ctx do
      days = ctx.today |> open_days() |> Enum.take(2)
      view = open_days_dialog(ctx.conn, ctx.client)

      for day <- days do
        view
        |> element(~s(button[phx-click="toggle_day"][phx-value-date="#{day}"]))
        |> render_click()
      end

      # Two open days, or one when today is Sunday.
      assert render(view) =~ if(length(days) == 2, do: "Add to 2 days", else: "Add to 1 day")

      view
      |> form("#client_calendar_modal form")
      |> render_submit(%{
        "user_meal" => %{"recipe_user_meals" => %{"0" => %{"recipe_id" => ctx.recipe.id}}}
      })

      assert render(view) =~ "Added to Lunch on"

      for day <- days do
        assert [%{meal_type: "lunch", added_by_id: by}] =
                 History.list_user_meals_in_range(ctx.client.id, day, day)

        assert by == ctx.nutritionist.id
      end
    end

    test "without a day it says so and adds nothing", ctx do
      view = open_days_dialog(ctx.conn, ctx.client)

      html =
        view
        |> form("#client_calendar_modal form")
        |> render_submit(%{
          "user_meal" => %{"recipe_user_meals" => %{"0" => %{"recipe_id" => ctx.recipe.id}}}
        })

      assert html =~ "Choose at least one day."

      week = Date.beginning_of_week(ctx.today)
      assert History.list_user_meals_in_range(ctx.client.id, week, Date.add(week, 6)) == []
    end

    test "a day that already has that meal keeps it; the new one goes alongside", ctx do
      existing = client_meal(ctx.client)
      day = NaiveDateTime.to_date(existing.start_dt)
      {:ok, _} = History.update_user_meal(existing, %{meal_type: "lunch"})

      view = open_days_dialog(ctx.conn, ctx.client)

      assert has_element?(
               view,
               ~s(button[phx-value-date="#{day}"][aria-label*="already has a meal"])
             )

      view
      |> element(~s(button[phx-click="toggle_day"][phx-value-date="#{day}"]))
      |> render_click()

      view
      |> form("#client_calendar_modal form")
      |> render_submit(%{
        "user_meal" => %{"recipe_user_meals" => %{"0" => %{"recipe_id" => ctx.recipe.id}}}
      })

      meals = History.list_user_meals_in_range(ctx.client.id, day, day)
      assert length(meals) == 2
      assert Enum.any?(meals, &(&1.id == existing.id))
    end

    test "past days can't be picked and the slot survives a reload", ctx do
      week = Date.beginning_of_week(ctx.today)

      {:ok, view, _html} =
        live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/#{week}/add/dinner")

      assert has_element?(view, "#client_calendar_modal", "Add to Dinner")

      for day <- Enum.map(0..6, &Date.add(week, &1)), Date.compare(day, ctx.today) == :lt do
        assert has_element?(view, ~s(button[phx-value-date="#{day}"][disabled]))
      end
    end

    test "an unknown slot or a past week is refused", ctx do
      week = Date.beginning_of_week(ctx.today)

      assert {:error, {_, %{to: to}}} =
               live(
                 ctx.conn,
                 "/nutritionist/clients/#{ctx.client.id}/plan/#{week}/add/brunch"
               )

      assert to == "/nutritionist/clients/#{ctx.client.id}/plan"

      past = Date.add(week, -7)

      assert {:error, {_, %{to: _}}} =
               live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/#{past}/add/lunch")
    end
  end

  describe "meal groups (one meal on several days)" do
    alias Mehungry.History.MealGroups

    setup %{client: client, nutritionist: nutritionist} do
      today = Date.utc_today()
      week = Date.beginning_of_week(today)
      open = Enum.filter(Enum.map(0..6, &Date.add(week, &1)), &(Date.compare(&1, today) != :lt))
      recipe = recipe_fixture(client)

      attrs = %{
        "user_id" => client.id,
        "meal_type" => "lunch",
        "title" => "Lunch",
        "recipe_user_meals" => %{
          "0" => %{"recipe_id" => recipe.id, "cooking_portions" => "1", "consume_portions" => "1"}
        }
      }

      # Two open days when possible (one on a Sunday).
      days = Enum.take(open, 2)
      {:ok, [meal | _] = meals} = MealGroups.create(attrs, days, added_by: nutritionist.id)

      %{group_id: meal.meal_group_id, meals: meals, days: days, recipe: recipe}
    end

    test "the days show a link and the meal label lists the group", ctx do
      {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan")

      assert has_element?(view, ~s(button[aria-label*="part of a group"]))

      assert has_element?(
               view,
               ~s(button[phx-click="edit_group"][phx-value-group="#{ctx.group_id}"])
             )
    end

    test "a day of the group opens the group, not the single meal", ctx do
      [meal | _] = ctx.meals
      group_path = "/nutritionist/clients/#{ctx.client.id}/plan/group/#{ctx.group_id}"

      assert {:error, {:live_redirect, %{to: ^group_path}}} =
               live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/edit/#{meal.id}")

      {:ok, view, _html} = live(ctx.conn, group_path)
      assert has_element?(view, "#client_calendar_modal", "on several days")

      for day <- ctx.days do
        assert has_element?(view, ~s(button[phx-value-date="#{day}"][aria-pressed="true"]))
      end

      assert has_element?(view, ~s(button[phx-click="ungroup"]))
      assert has_element?(view, ~s(button[phx-click="delete_group"]))
    end

    test "saving the group rewrites its days; an unticked day loses the meal", ctx do
      {:ok, view, _html} =
        live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/group/#{ctx.group_id}")

      [first | rest] = ctx.days

      if rest != [] do
        view
        |> element(~s(button[phx-click="toggle_day"][phx-value-date="#{first}"]))
        |> render_click()
      end

      view
      |> form("#client_calendar_modal form")
      |> render_submit(%{
        "user_meal" => %{
          "recipe_user_meals" => %{
            "0" => %{"recipe_id" => ctx.recipe.id, "consume_portions" => "0.5"}
          }
        }
      })

      kept = if rest == [], do: ctx.days, else: rest

      for day <- kept do
        assert [%{meal_group_id: gid} = meal] =
                 History.list_user_meals_in_range(ctx.client.id, day, day)

        assert gid == ctx.group_id

        assert [%{consume_portions: 0.5}] =
                 Repo.preload(meal, :recipe_user_meals).recipe_user_meals
      end

      if rest != [],
        do: assert(History.list_user_meals_in_range(ctx.client.id, first, first) == [])
    end

    test "ungroup and delete group", ctx do
      {:ok, view, _html} =
        live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/group/#{ctx.group_id}")

      view |> element(~s(button[phx-click="ungroup"])) |> render_click()
      assert MealGroups.get(ctx.client.id, ctx.group_id) == nil

      assert length(
               History.list_user_meals_in_range(ctx.client.id, hd(ctx.days), List.last(ctx.days))
             ) == length(ctx.days)

      {:ok, [m | _]} =
        MealGroups.create(
          %{
            "user_id" => ctx.client.id,
            "meal_type" => "dinner",
            "title" => "Dinner",
            "free_food_user_meals" => %{
              "0" => %{"name" => "Soup", "grams" => "300", "nutrients_per_100g" => %{}}
            }
          },
          ctx.days
        )

      {:ok, view, _html} =
        live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/group/#{m.meal_group_id}")

      view |> element(~s(button[phx-click="delete_group"])) |> render_click()
      assert MealGroups.get(ctx.client.id, m.meal_group_id) == nil
    end

    test "a single day of a group can't be deleted on its own", ctx do
      [meal | _] = ctx.meals
      {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan")

      html = render_hook(view, "delete_user_meal", %{"id" => to_string(meal.id)})

      assert html =~ "part of a group"
      assert Repo.get(History.UserMeal, meal.id)
    end
  end

  describe "changing an ingredient row's food" do
    test "grams stay grams; a portion amount restarts at one portion of the new food",
         %{conn: conn, client: client} do
      gram = Mehungry.FoodFixtures.measurement_unit_fixture(%{name: "gram"})
      rice = Mehungry.FoodFixtures.ingredient_fixture(%{name: "Rice, cooked"})
      banana = Mehungry.FoodFixtures.ingredient_fixture(%{name: "Bananas, raw"})

      cup =
        Repo.insert!(%Mehungry.Food.IngredientPortion{
          ingredient_id: rice.id,
          description: "cup",
          gram_weight: 158.0
        })

      Repo.insert!(%Mehungry.Food.IngredientPortion{
        ingredient_id: banana.id,
        description: "medium",
        gram_weight: 118.0
      })

      {:ok, meal} =
        History.create_user_meal(%{
          start_dt: NaiveDateTime.new!(Date.utc_today(), ~T[00:00:00]),
          user_id: client.id,
          title: "Lunch",
          meal_type: "lunch",
          ingredient_user_meals: [
            %{ingredient_id: rice.id, quantity: 100.0, measurement_unit_id: gram.id},
            %{ingredient_id: rice.id, quantity: 2.0, ingredient_portion_id: cup.id}
          ]
        })

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/edit/#{meal.id}")

      for index <- [0, 1] do
        Phoenix.LiveView.send_update(view.pid, MehungryWeb.CalendarLive.MealFormComponent,
          id: meal.id,
          ingredient_selected: {index, banana.id}
        )
      end

      quantity = fn index ->
        view
        |> element(~s(input[name="user_meal[ingredient_user_meals][#{index}][quantity]"]))
        |> render()
      end

      # 100 g of rice → 100 g of banana (grams exist for every food).
      assert quantity.(0) =~ ~s(value="100")
      # 2 cups of rice → 100 g of banana: a nutritionist planning a client's
      # day always starts in grams, never on a per-food portion (9-C).
      assert quantity.(1) =~ ~s(value="100")
    end
  end

  describe "implausible amounts (9-C)" do
    setup %{client: client} do
      bread = Mehungry.FoodFixtures.ingredient_fixture(%{name: "Bread, white, test"})

      slice =
        Repo.insert!(%Mehungry.Food.IngredientPortion{
          ingredient_id: bread.id,
          description: "slice",
          gram_weight: 30.0
        })

      {:ok, meal} =
        History.create_user_meal(%{
          start_dt: NaiveDateTime.new!(Date.add(Date.utc_today(), 1), ~T[08:00:00]),
          user_id: client.id,
          title: "Breakfast",
          meal_type: "breakfast",
          ingredient_user_meals: [
            %{ingredient_id: bread.id, quantity: 40.0, ingredient_portion_id: slice.id}
          ]
        })

      %{meal: meal}
    end

    test "40 slices are asked about before saving; Save anyway saves", %{
      conn: conn,
      client: client,
      meal: meal
    } do
      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/edit/#{meal.id}")

      html = view |> form("form[phx-submit=submit]") |> render_submit()
      assert html =~ "Check before saving"
      assert html =~ "40 portions — did you mean grams?"
      assert has_element?(view, "#client_calendar_modal")

      view
      |> form("form[phx-submit=submit]")
      |> Phoenix.LiveViewTest.put_submitter("#meal-implausible button[name=confirm_implausible]")
      |> render_submit()

      assert_patch(view, "/nutritionist/clients/#{client.id}/plan")
    end
  end

  describe "a food the client is allergic to (9-D)" do
    test "is asked about before saving, with the reaction on file", %{
      conn: conn,
      client: client,
      nutritionist: nutritionist
    } do
      {:ok, record} = Mehungry.Professionals.ensure_client_record(nutritionist.id, client)

      {:ok, _} =
        Mehungry.Professionals.set_client_allergies(record, %{
          "allergens" => ["nuts"],
          "allergy_notes" => "Walnuts (anaphylaxis 2019)"
        })

      gram = Mehungry.FoodFixtures.measurement_unit_fixture(%{name: "gram"})
      walnuts = Mehungry.FoodFixtures.ingredient_fixture(%{name: "Nuts, walnuts, english, test"})

      {:ok, meal} =
        History.create_user_meal(%{
          start_dt: NaiveDateTime.new!(Date.add(Date.utc_today(), 1), ~T[10:00:00]),
          user_id: client.id,
          title: "Breakfast",
          meal_type: "breakfast",
          ingredient_user_meals: [
            %{ingredient_id: walnuts.id, quantity: 30.0, measurement_unit_id: gram.id}
          ]
        })

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/edit/#{meal.id}")

      html = view |> form("form[phx-submit=submit]") |> render_submit()
      assert html =~ "the client must avoid"
      assert html =~ "anaphylaxis 2019"
      assert has_element?(view, "#client_calendar_modal")
    end
  end

  describe "whose calendar" do
    test "an open edit dialog survives the page re-rendering it", %{conn: conn, client: client} do
      meal = client_meal(client)

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/edit/#{meal.id}")

      # The page re-sends the dialog its attrs (add_days is `false` outside the
      # several-days mode) whenever one of them changes.
      Phoenix.LiveView.send_update(view.pid, MehungryWeb.CalendarLive.MealFormComponent,
        id: meal.id,
        title: "Lunch",
        dates: %{start: meal.start_dt},
        current_user: client,
        add_days: false
      )

      assert has_element?(view, "#client_calendar_modal")
    end

    test "a meal can't be saved with someone else's private recipe", %{
      conn: conn,
      client: client
    } do
      secret = recipe_fixture(Mehungry.AccountsFixtures.user_fixture(), %{private: true})
      today = Date.utc_today()

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/#{today}/Meal")

      html =
        view
        |> form("#client_calendar_modal form")
        |> render_submit(%{
          "user_meal" => %{"recipe_user_meals" => %{"0" => %{"recipe_id" => secret.id}}}
        })

      assert html =~ "That recipe isn"
      assert History.list_user_meals_in_range(client.id, today, today) == []
    end

    test "a forged user_id in the meal form is ignored: the meal goes to the client", %{
      conn: conn,
      client: client
    } do
      victim = Mehungry.AccountsFixtures.user_fixture()
      recipe = recipe_fixture(client)
      today = Date.utc_today()

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/#{today}/Meal")

      view
      |> form("#client_calendar_modal form")
      |> render_submit(%{
        "user_meal" => %{
          "user_id" => to_string(victim.id),
          "recipe_user_meals" => %{"0" => %{"recipe_id" => recipe.id}}
        }
      })

      assert History.list_user_meals_in_range(victim.id, today, today) == []
      assert [_] = History.list_user_meals_in_range(client.id, today, today)

      {:ok, view, _html} =
        live(
          conn,
          "/nutritionist/clients/#{client.id}/plan/#{Date.beginning_of_week(today)}/add/dinner"
        )

      view
      |> element(~s(button[phx-click="toggle_day"][phx-value-date="#{today}"]))
      |> render_click()

      view
      |> form("#client_calendar_modal form")
      |> render_submit(%{
        "user_meal" => %{
          "user_id" => to_string(victim.id),
          "recipe_user_meals" => %{"0" => %{"recipe_id" => recipe.id}}
        }
      })

      assert History.list_user_meals_in_range(victim.id, today, today) == []
    end
  end

  describe "copying meals" do
    test "copy day puts a day's meals onto the chosen day", %{conn: conn, client: client} do
      meal = client_meal(client)
      from = NaiveDateTime.to_date(meal.start_dt)
      to = Date.add(from, 3)

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      view
      |> element(~s(button[phx-click="copy_day_open"][phx-value-date="#{from}"]))
      |> render_click()

      assert has_element?(view, "#client_copy_modal")

      html = view |> form("#copy-day-form", %{"to" => Date.to_iso8601(to)}) |> render_submit()

      assert html =~ "Copied 1 meal onto"
      refute has_element?(view, "#client_copy_modal")
      assert [_] = History.list_user_meals_in_range(client.id, to, to)
    end

    test "onto a day with meals it asks fill gaps or replace", %{conn: conn, client: client} do
      meal = client_meal(client)
      from = NaiveDateTime.to_date(meal.start_dt)
      to = Date.add(from, 2)

      {:ok, _} =
        History.create_user_meal(%{
          start_dt: NaiveDateTime.new!(to, ~T[00:00:00]),
          user_id: client.id,
          title: "Breakfast",
          meal_type: "breakfast",
          free_food_user_meals: [%{name: "Toast", grams: 50.0, nutrients_per_100g: %{}}]
        })

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      view
      |> element(~s(button[phx-click="copy_day_open"][phx-value-date="#{from}"]))
      |> render_click()

      view |> form("#copy-day-form", %{"to" => Date.to_iso8601(to)}) |> render_submit()
      assert render(view) =~ "That day already has 1 meal."

      view
      |> element(~s(#meal-plan-mode-prompt button[phx-value-mode="replace_week"]))
      |> render_click()

      assert [%{title: "Client lunch"}] = History.list_user_meals_in_range(client.id, to, to)
    end

    test "copy last week fills this week from today on", %{conn: conn, client: client} do
      today = Date.utc_today()

      {:ok, _} =
        History.create_user_meal(%{
          start_dt: NaiveDateTime.new!(Date.add(today, -7), ~T[00:00:00]),
          user_id: client.id,
          title: "Dinner",
          meal_type: "dinner",
          free_food_user_meals: [%{name: "Soup", grams: 300.0, nutrients_per_100g: %{}}]
        })

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")
      html = view |> element("#copy-last-week") |> render_click()
      # It says what it will copy first (6-C).
      assert html =~ "Copies 1 meal from"
      html = view |> element("#copy-week-confirm") |> render_click()

      assert html =~ "Copied 1 meal from last week."
      assert [%{meal_type: "dinner"}] = History.list_user_meals_in_range(client.id, today, today)
    end

    test "copy last week keeps a group as a new group", %{conn: conn, client: client} do
      today = Date.utc_today()
      last = [Date.add(today, -7), Date.add(today, -6)]

      {:ok, [old | _]} =
        Mehungry.History.MealGroups.create(
          %{
            "user_id" => client.id,
            "meal_type" => "dinner",
            "title" => "Dinner",
            "free_food_user_meals" => %{
              "0" => %{"name" => "Soup", "grams" => "300", "nutrients_per_100g" => %{}}
            }
          },
          [today]
        )

      Repo.update_all(
        from(m in History.UserMeal, where: m.meal_group_id == ^old.meal_group_id),
        set: [start_dt: NaiveDateTime.new!(hd(last), ~T[00:00:00])]
      )

      {:ok, _} =
        History.create_user_meal(
          %{
            "user_id" => client.id,
            "meal_type" => "dinner",
            "title" => "Dinner",
            "start_dt" => NaiveDateTime.new!(List.last(last), ~T[00:00:00]),
            "free_food_user_meals" => %{
              "0" => %{"name" => "Soup", "grams" => "300", "nutrients_per_100g" => %{}}
            }
          },
          meal_group_id: old.meal_group_id
        )

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")
      view |> element("#copy-last-week") |> render_click()
      view |> element("#copy-week-confirm") |> render_click()

      [copy] = History.list_user_meals_in_range(client.id, today, today)
      assert is_binary(copy.meal_group_id) and copy.meal_group_id != old.meal_group_id
    end

    test "copy day refuses the same day", %{conn: conn, client: client} do
      meal = client_meal(client)
      day = NaiveDateTime.to_date(meal.start_dt)

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      view
      |> element(~s(button[phx-click="copy_day_open"][phx-value-date="#{day}"]))
      |> render_click()

      html = view |> form("#copy-day-form", %{"to" => Date.to_iso8601(day)}) |> render_submit()

      assert html =~ "Choose another day to copy onto."
      assert [_] = History.list_user_meals_in_range(client.id, day, day)
    end

    test "copy day refuses a past day", %{conn: conn, client: client} do
      meal = client_meal(client)
      from = NaiveDateTime.to_date(meal.start_dt)

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      view
      |> element(~s(button[phx-click="copy_day_open"][phx-value-date="#{from}"]))
      |> render_click()

      view
      |> form("#copy-day-form", %{"to" => Date.to_iso8601(Date.add(Date.utc_today(), -1))})
      |> render_submit()

      assert [] =
               History.list_user_meals_in_range(
                 client.id,
                 Date.add(Date.utc_today(), -1),
                 Date.add(Date.utc_today(), -1)
               )
    end
  end

  describe "adapting a recipe to macros" do
    @target %{"kcal" => "500", "protein_pct" => "45", "carbs_pct" => "30", "fat_pct" => "25"}

    test "the adapter works in what the client eats (the meal's Eat portions)", %{
      conn: conn,
      client: client
    } do
      {:ok, _} =
        client.id
        |> Mehungry.Accounts.get_user_profile_by_user_id()
        |> Mehungry.Accounts.update_user_profile(%{daily_calorie_target: 2000})

      {recipe, _ids} = macro_recipe_fixture(client)

      {:ok, meal} =
        History.create_user_meal(%{
          start_dt: NaiveDateTime.utc_now(),
          end_dt: NaiveDateTime.utc_now(),
          user_id: client.id,
          title: "Client breakfast",
          meal_type: "breakfast",
          recipe_user_meals: [
            %{recipe_id: recipe.id, consume_portions: 2, cooking: true, cooking_portions: 2}
          ]
        })

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/edit/#{meal.id}")

      view |> form("#client_calendar_modal form") |> render_submit(%{"then_adapt" => "0"})

      # Breakfast is 25% of 2000 = 500 kcal: offered as it is, for the meal.
      assert has_element?(
               view,
               "#client-macro-adapter button",
               "Use the client's target for this meal (500 kcal)"
             )

      html =
        view
        |> element("#client-macro-adapter button", "Use the client's target")
        |> render_click()

      # The numbers shown are what is eaten (2 portions)...
      assert html =~ "Eaten (2 portions)"

      assert view |> element("#client-macro-adapter-result tbody tr", "Calories") |> render() =~
               "500 kcal"

      view |> element("#client-macro-adapter button", "Use for this meal") |> render_click()

      # ...and the copy is stored per serving: 2 servings of it carry the meal.
      copy = Repo.get_by!(Mehungry.Food.Recipe, adapted_from_recipe_id: recipe.id)
      per_serving = Mehungry.Food.MacroAdapter.per_serving_macros(copy).kcal
      assert_in_delta per_serving * 2, 500, 500 * 0.15
    end

    test "typing an eaten amount stores the whole-recipe amount", %{conn: conn, client: client} do
      {recipe, _ids} = macro_recipe_fixture(client)
      servings = max(recipe.servings || 1, 1)

      {:ok, meal} =
        History.create_user_meal(%{
          start_dt: NaiveDateTime.utc_now(),
          end_dt: NaiveDateTime.utc_now(),
          user_id: client.id,
          title: "Client lunch",
          meal_type: "lunch",
          recipe_user_meals: [
            %{recipe_id: recipe.id, consume_portions: 2, cooking: true, cooking_portions: 2}
          ]
        })

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/edit/#{meal.id}")

      view |> form("#client_calendar_modal form") |> render_submit(%{"then_adapt" => "0"})
      view |> form("#client-macro-adapter form", target: @target) |> render_submit()

      ri =
        Repo.preload(recipe, :recipe_ingredients).recipe_ingredients
        |> Enum.filter(&(&1.quantity && &1.quantity > 0))
        |> Enum.min_by(& &1.id)

      # 2 portions eaten of a recipe of `servings`: typing 30 on the plate is
      # 30 × servings ÷ 2 for the whole recipe.
      view
      |> form("#client-macro-adapter-quantities")
      |> render_change(%{"_target" => ["qty", to_string(ri.id)], "qty" => %{ri.id => "30"}})

      assert view |> element("#client-macro-adapter-qty-#{ri.id}") |> render() =~ ~s(value="30")

      view |> element("#client-macro-adapter button", "Use for this meal") |> render_click()

      copy =
        Mehungry.Food.Recipe
        |> Repo.get_by!(adapted_from_recipe_id: recipe.id)
        |> Repo.preload(:recipe_ingredients)

      typed = Enum.find(copy.recipe_ingredients, &(&1.ingredient_id == ri.ingredient_id))
      assert_in_delta typed.quantity, 30 * servings / 2, 0.001
    end

    test "half a portion can be saved, even from the other tab", %{conn: conn, client: client} do
      meal = client_meal(client)

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/edit/#{meal.id}")

      view
      |> element(~s(button[phx-click="set_mode"][phx-value-mode="ingredient"]))
      |> render_click()

      view
      |> form("#client_calendar_modal form", %{
        "user_meal" => %{"recipe_user_meals" => %{"0" => %{"consume_portions" => "0.5"}}}
      })
      |> render_submit()

      assert [%{consume_portions: 0.5}] =
               Repo.preload(Repo.reload!(meal), :recipe_user_meals).recipe_user_meals
    end

    test "a bad portion opens the tab that holds it", %{conn: conn, client: client} do
      meal = client_meal(client)

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/edit/#{meal.id}")

      view
      |> element(~s(button[phx-click="set_mode"][phx-value-mode="ingredient"]))
      |> render_click()

      html =
        view
        |> form("#client_calendar_modal form", %{
          "user_meal" => %{"recipe_user_meals" => %{"0" => %{"consume_portions" => "-1"}}}
        })
        |> render_submit()

      assert html =~ "must be greater than or equal to 0"
      assert has_element?(view, ~s(button[phx-value-mode="recipe"][aria-pressed="true"]))
    end

    test "a calendar meal's recipe is replaced by the client's adapted copy", %{
      conn: conn,
      client: client,
      nutritionist: nutritionist
    } do
      {recipe, _ids} = macro_recipe_fixture(client)

      {:ok, meal} =
        History.create_user_meal(%{
          start_dt: NaiveDateTime.utc_now(),
          end_dt: NaiveDateTime.utc_now(),
          user_id: client.id,
          title: "Client lunch",
          recipe_user_meals: [
            %{recipe_id: recipe.id, consume_portions: 1, cooking: true, cooking_portions: 1}
          ]
        })

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/edit/#{meal.id}")

      # "Adapt to macros" submits the meal (saving what was typed) first.
      view
      |> form("#client_calendar_modal form", %{
        "user_meal" => %{"recipe_user_meals" => %{"0" => %{"cooking_portions" => "3"}}}
      })
      |> render_submit(%{"then_adapt" => "0"})

      assert has_element?(view, "#client_recipe_adapter_modal")

      assert [%{cooking_portions: 3}] =
               Repo.preload(Repo.reload!(meal), :recipe_user_meals).recipe_user_meals

      view |> form("#client-macro-adapter form", target: @target) |> render_submit()
      view |> element("#client-macro-adapter button", "Use for this meal") |> render_click()

      copy = Repo.get_by!(Mehungry.Food.Recipe, adapted_from_recipe_id: recipe.id)
      assert copy.user_id == client.id
      assert copy.private
      assert copy.meal_only

      # It lives on the meal only: not in the client's recipe lists, but the
      # client and their nutritionist can both open it.
      refute copy.id in Enum.map(
               Mehungry.Accounts.UserContent.list_user_created_recipes(client),
               & &1.id
             )

      assert Mehungry.Food.count_user_created_recipes(client.id) == 1
      assert Mehungry.Food.can_view_recipe?(copy, client)
      assert Mehungry.Food.can_view_recipe?(copy, nutritionist)
      refute Mehungry.Food.can_view_recipe?(copy, Mehungry.AccountsFixtures.user_fixture())

      [rum] = Repo.preload(History.get_user_meal!(meal.id), :recipe_user_meals).recipe_user_meals
      assert rum.recipe_id == copy.id
      refute has_element?(view, "#client_recipe_adapter_modal")

      # Re-opening the meal shows the adapted copy, although it is left out of
      # every recipe list (it used to come up empty).
      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/edit/#{meal.id}")

      assert has_element?(
               view,
               ~s(input[name="user_meal[recipe_user_meals][0][recipe_id]"][value="#{copy.id}"])
             )
    end

    test "the client's own private recipe on a meal can be adapted", %{
      conn: conn,
      client: client
    } do
      {recipe, _ids} = macro_recipe_fixture(client)
      recipe = recipe |> Ecto.Changeset.change(private: true) |> Repo.update!()

      {:ok, meal} =
        History.create_user_meal(%{
          start_dt: NaiveDateTime.utc_now(),
          user_id: client.id,
          title: "Lunch",
          recipe_user_meals: [
            %{recipe_id: recipe.id, consume_portions: 1, cooking: true, cooking_portions: 1}
          ]
        })

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/edit/#{meal.id}")

      view |> form("#client_calendar_modal form") |> render_submit(%{"then_adapt" => "0"})

      assert has_element?(view, "#client_recipe_adapter_modal")
    end

    test "adapting refuses a recipe that is not on the draft meal", %{
      conn: conn,
      client: client,
      nutritionist: nutritionist
    } do
      alias Mehungry.Professionals.PlanDrafts
      {recipe, _ids} = macro_recipe_fixture(client)
      {secret, _} = macro_recipe_fixture(Mehungry.AccountsFixtures.user_fixture())

      {:ok, draft} =
        PlanDrafts.save_pending(%{
          professional_id: nutritionist.id,
          client_id: client.id,
          start_date: Date.beginning_of_week(Date.utc_today()),
          mode: :fill_gaps,
          entries: [
            %{
              day_index: 7,
              meal_type: "lunch",
              items: [%{recipe_id: recipe.id, part: "main", cooking_portions: 1, servings: 1}]
            }
          ]
        })

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      render_hook(view, "draft_adapt_item", %{
        "id" => to_string(draft.id),
        "index" => "0",
        "recipe" => to_string(secret.id)
      })

      refute has_element?(view, "#client_recipe_adapter_modal")
      refute render(view) =~ secret.title
    end

    test "a drafted recipe is replaced in the pending draft", %{
      conn: conn,
      client: client,
      nutritionist: nutritionist
    } do
      alias Mehungry.Professionals.PlanDrafts
      {recipe, _ids} = macro_recipe_fixture(client)

      {:ok, draft} =
        PlanDrafts.save_pending(%{
          professional_id: nutritionist.id,
          client_id: client.id,
          start_date: Date.beginning_of_week(Date.utc_today()),
          mode: :fill_gaps,
          entries: [
            %{
              day_index: 7,
              meal_type: "lunch",
              items: [%{recipe_id: recipe.id, part: "main", cooking_portions: 2, servings: 1}]
            },
            %{
              day_index: 7,
              meal_type: "dinner",
              items: [%{recipe_id: recipe.id, leftover: true, servings: 1}]
            }
          ]
        })

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      view
      |> element(~s(button[phx-click="draft_adapt_item"][phx-value-index="0"]))
      |> render_click()

      view |> form("#client-macro-adapter form", target: @target) |> render_submit()
      view |> element("#client-macro-adapter button", "Use for this meal") |> render_click()

      copy = Repo.get_by!(Mehungry.Food.Recipe, adapted_from_recipe_id: recipe.id)
      draft = Repo.reload!(draft)

      # The lunch and its leftover dinner are the same dish: both now use the copy.
      assert Enum.map(draft.entries, fn e -> hd(e["items"])["recipe_id"] end) == [
               copy.id,
               copy.id
             ]
    end

    test "a recipe id that is not in the draft does not open the adapter", %{
      conn: conn,
      client: client,
      nutritionist: nutritionist
    } do
      alias Mehungry.Professionals.PlanDrafts
      {recipe, _ids} = macro_recipe_fixture(client)
      stranger = Mehungry.AccountsFixtures.user_fixture()
      {secret, _ids} = macro_recipe_fixture(stranger, %{private: true, title: "Secret dish"})

      {:ok, draft} =
        PlanDrafts.save_pending(%{
          professional_id: nutritionist.id,
          client_id: client.id,
          start_date: Date.beginning_of_week(Date.utc_today()),
          mode: :fill_gaps,
          entries: [
            %{
              day_index: 7,
              meal_type: "lunch",
              items: [%{recipe_id: recipe.id, part: "main", cooking_portions: 1, servings: 1}]
            }
          ]
        })

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      html =
        render_hook(view, "draft_adapt_item", %{
          "id" => to_string(draft.id),
          "index" => "0",
          "recipe" => to_string(secret.id)
        })

      refute has_element?(view, "#client_recipe_adapter_modal")
      refute html =~ "Secret dish"
    end

    test "a stranger's private recipe on a meal does not open the adapter", %{
      conn: conn,
      client: client
    } do
      stranger = Mehungry.AccountsFixtures.user_fixture()
      {secret, _ids} = macro_recipe_fixture(stranger, %{private: true, title: "Secret dish"})

      {:ok, meal} =
        History.create_user_meal(%{
          start_dt: NaiveDateTime.utc_now(),
          end_dt: NaiveDateTime.utc_now(),
          user_id: client.id,
          title: "Client lunch",
          meal_type: "lunch",
          recipe_user_meals: [
            %{recipe_id: secret.id, consume_portions: 1, cooking: true, cooking_portions: 1}
          ]
        })

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/edit/#{meal.id}")

      view |> form("#client_calendar_modal form") |> render_submit(%{"then_adapt" => "0"})

      refute has_element?(view, "#client_recipe_adapter_modal")
      refute Repo.get_by(Mehungry.Food.Recipe, adapted_from_recipe_id: secret.id)
    end
  end

  describe "the Plan toolbar (5-J)" do
    defp template_plan(nutritionist) do
      alias Mehungry.MealBlueprints

      {:ok, bp} =
        MealBlueprints.create_blueprint(
          MealBlueprints.default_blueprint_attrs(nutritionist.id, "UC Weekly")
        )

      {:ok, plan} =
        MealBlueprints.create_plan(%{
          name: "Week 1",
          start_date: Date.utc_today(),
          status: "generating",
          blueprint_id: bp.id,
          user_id: nutritionist.id
        })

      recipe = recipe_fixture(nutritionist)

      {:ok, plan} =
        MealBlueprints.store_plan_meals(plan, [
          %{
            day_index: 1,
            meal_type: "breakfast",
            recipe_id: recipe.id,
            cooking_portions: 2,
            ingredient_id: nil,
            quantity: nil,
            measurement_unit_id: nil,
            ingredient_portion_id: nil
          }
        ])

      plan
    end

    test "applies a template to the client's plan", %{
      conn: conn,
      nutritionist: nutritionist,
      client: client
    } do
      plan = template_plan(nutritionist)
      start = Date.add(Date.beginning_of_week(Date.utc_today()), 7)

      {:ok, view, html} = live(conn, "/nutritionist/clients/#{client.id}/plan/#{start}")
      assert html =~ "UC Weekly — Week 1"

      html =
        view
        |> form("#apply-template-form", %{
          "assign" => %{"plan_id" => to_string(plan.id), "start_date" => Date.to_iso8601(start)}
        })
        |> render_submit()

      assert html =~ "Added 1 meals"
      assert [_] = History.list_user_meals_in_range(client.id, start, Date.add(start, 6))
    end

    test "a template can't start in the past", %{
      conn: conn,
      nutritionist: nutritionist,
      client: client
    } do
      plan = template_plan(nutritionist)
      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")

      html =
        render_submit(view, "assign_plan", %{
          "assign" => %{
            "plan_id" => to_string(plan.id),
            "start_date" => Date.to_iso8601(Date.add(Date.utc_today(), -3))
          }
        })

      assert html =~ "can&#39;t be in the past"
    end

    test "a pending draft's meals show in the week grid, marked draft", %{
      conn: conn,
      nutritionist: nutritionist,
      client: client
    } do
      recipe = recipe_fixture(nutritionist, %{title: "Draft lentil bowl"})
      week = Date.add(Date.beginning_of_week(Date.utc_today()), 7)

      Repo.insert!(%Mehungry.Professionals.PlanDraft{
        professional_id: nutritionist.id,
        client_id: client.id,
        start_date: week,
        status: "pending",
        entries: [
          %{
            "day_index" => 2,
            "meal_type" => "lunch",
            "items" => [%{"recipe_id" => recipe.id, "servings" => 1}]
          }
        ]
      })

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan/#{week}")
      chip = view |> element(".draft-chip") |> render()
      assert chip =~ "Draft"
      assert chip =~ "Draft lentil bowl"

      # Not on the client's calendar, and not shown on another week.
      assert History.list_user_meals_in_range(client.id, week, Date.add(week, 6)) == []

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{client.id}/plan/#{Date.add(week, 7)}")

      refute has_element?(view, ".draft-chip")
    end

    test "an approved week says when it was sent and whether the client opened it", %{
      conn: conn,
      nutritionist: nutritionist,
      client: client
    } do
      week = Date.beginning_of_week(Date.utc_today())

      Repo.insert!(%Mehungry.Professionals.PlanDraft{
        professional_id: nutritionist.id,
        client_id: client.id,
        start_date: week,
        status: "approved",
        approved_at: DateTime.utc_now() |> DateTime.truncate(:second),
        entries: []
      })

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")
      assert view |> element("#plan-delivery") |> render() =~ "Not opened yet"

      # The client opens their calendar on that week.
      client_conn = Phoenix.ConnTest.build_conn() |> log_in_user(client)
      {:ok, _client_view, _html} = live(client_conn, "/en/calendar")

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")
      delivery = view |> element("#plan-delivery") |> render()
      assert delivery =~ "Seen"
      refute delivery =~ "Not opened yet"
    end

    test "without templates it points to Templates; exchanges and print are a click away", %{
      conn: conn,
      client: client
    } do
      {:ok, view, html} = live(conn, "/nutritionist/clients/#{client.id}/plan")
      assert html =~ "Make one in Templates"

      # The exchanges open here, on the Plan (8-H).
      view |> element("#plan-exchanges-link") |> render_click()
      assert has_element?(view, "#exchange-plan-form")

      assert has_element?(view, "#plan-print-link")
    end
  end
end
