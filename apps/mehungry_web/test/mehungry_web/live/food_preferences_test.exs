defmodule MehungryWeb.FoodPreferencesTest do
  @moduledoc """
  Food preferences, allergens, fasting and kitchen on the web: onboarding steps
  2–4, the profile panel, the nudge, the nutritionist's client card and the
  admin food list. See docs/features/food_preferences.md.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Accounts, Notifications, Professionals, Repo, Subscriptions}
  alias Mehungry.Food.PreferenceFoods
  alias Mehungry.Professionals.TutorClientAssignment

  defp food(label), do: Enum.find(PreferenceFoods.list_active(), &(&1.label_en == label))

  describe "onboarding" do
    setup :register_and_log_in_user

    test "steps through kitchen, safety and foods, and saves them", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, ~p"/home")
      eggs = food("Eggs")

      # Step 1 → 2: kitchen
      view |> element("button[phx-click=next_step]") |> render_click()
      assert has_element?(view, "#fp-kitchen")
      # A browser replaces a click's `value` with the button's own (empty)
      # `.value`, so the choice must never travel as `phx-value-value`
      # (LiveViewTest's render_click doesn't reproduce that; 2026-12-12).
      refute render(view) =~ "phx-value-value"

      view
      |> element("#fp-kitchen button[phx-value-field=cooking_time][phx-value-choice=quick]")
      |> render_click()

      # Step 3: safety
      view |> element("button[phx-click=next_step]") |> render_click()
      assert has_element?(view, "#fp-safety")
      view |> element("button[phx-click=fp_allergen][phx-value-code=peanuts]") |> render_click()

      view
      |> element("button[phx-click=fp_intolerance][phx-value-code=lactose]")
      |> render_click()

      view
      |> element("#fp-safety button[phx-value-field=fasting][phx-value-choice=wed_fri]")
      |> render_click()

      # Step 4: foods — tap once = love
      view |> element("button[phx-click=next_step]") |> render_click()
      assert has_element?(view, "#fp-foods")
      view |> element("#fp-food-#{eggs.id}") |> render_click()

      view |> element("#onboarding_submit_button") |> render_click()
      # The modal closes in place (no crash, no navigation).
      refute has_element?(view, "#onboarding-modal")

      summary = Accounts.food_preferences_summary(user.id)
      assert summary.allergens == ["peanuts"]
      assert summary.intolerances == ["lactose"]
      assert summary.fasting == "wed_fri"
      assert summary.cooking_time == "quick"
      assert Enum.map(summary.love, & &1.id) == [eggs.id]
      assert summary.complete?

      profile = Accounts.get_user_profile_by_user_id(user.id)
      assert profile.onboarding_level == 1
      assert profile.lactose_intolerant
    end

    test "skipping 'Foods you enjoy' saves no foods and keeps the nudge", %{
      conn: conn,
      user: user
    } do
      {:ok, view, _html} = live(conn, ~p"/home")

      for _ <- 1..3, do: view |> element("button[phx-click=next_step]") |> render_click()
      view |> element("#fp-food-#{food("Fish").id}") |> render_click()
      view |> element("#onboarding_skip_foods") |> render_click()

      assert Accounts.food_preference_levels(user.id) == %{}
      refute Accounts.food_preferences_complete?(user.id)
      assert Accounts.get_user_profile_by_user_id(user.id).onboarding_level == 1
    end
  end

  describe "profile panel + nudge" do
    setup :register_and_log_in_user

    setup %{user: user} do
      profile = Accounts.get_user_profile_by_user_id(user.id)
      {:ok, _} = Accounts.update_user_profile(profile, %{onboarding_level: 1})
      :ok
    end

    test "edits and saves preferences on /profile?tab=food_preferences", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, ~p"/profile?tab=food_preferences")
      assert has_element?(view, "#food-preferences-panel")

      lentils = food("Lentils")
      # fine → love → try
      view |> element("#fp-food-#{lentils.id}") |> render_click()
      view |> element("#fp-food-#{lentils.id}") |> render_click()
      view |> element("button[phx-click=fp_allergen][phx-value-code=sesame]") |> render_click()
      view |> element("#food-preferences-save") |> render_click()

      summary = Accounts.food_preferences_summary(user.id)
      assert Enum.map(summary.try, & &1.id) == [lentils.id]
      assert summary.allergens == ["sesame"]
      assert render(view) =~ "Saved"
    end

    test "the calendar nudges until a food is marked, and can be dismissed", %{
      conn: conn,
      user: user
    } do
      {:ok, view, _html} = live(conn, ~p"/calendar")
      assert has_element?(view, "#food-prefs-nudge")

      view |> element("#food-prefs-nudge button", "Not now") |> render_click()
      refute has_element?(view, "#food-prefs-nudge")

      {:ok, _} = Accounts.update_food_safety(user.id, %{"fasting" => "none"})
      :ok = Accounts.set_food_preference(user.id, food("Eggs").id, "love")
      {:ok, view, _html} = live(conn, ~p"/calendar")
      refute has_element?(view, "#food-prefs-nudge")
    end
  end

  describe "nutritionist client card" do
    setup %{conn: conn} do
      nutritionist = user_fixture()

      {:ok, _} =
        Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

      client = user_fixture()
      Repo.insert!(%TutorClientAssignment{professional_id: nutritionist.id, client_id: client.id})

      %{conn: log_in_user(conn, nutritionist), nutritionist: nutritionist, client: client}
    end

    test "without consent the client's answers are not shown", %{conn: conn, client: client} do
      {:ok, _} = Accounts.update_food_safety(client.id, %{"allergens" => ["peanuts"]})
      {:ok, _view, html} = live(conn, ~p"/nutritionist/clients/#{client.id}")

      assert html =~ "Food &amp; safety"
      assert html =~ "consent"
      refute html =~ "Peanuts"
    end

    test "with consent: allergens, loves, a nutritionist limit, and a reminder", %{
      conn: conn,
      nutritionist: nutritionist,
      client: client
    } do
      {:ok, _} =
        Professionals.grant_clinical_consent(client.id, Professionals.clinical_consent_version())

      {:ok, view, html} = live(conn, ~p"/nutritionist/clients/#{client.id}")
      # Nothing filled in yet → remind
      assert html =~ "hasn&#39;t filled in"
      view |> element("#remind-food-prefs") |> render_click()
      assert render(view) =~ "Reminder sent"

      assert Enum.any?(
               Notifications.list(client.id),
               &(&1.type == "food_preferences_requested" and &1.actor_id == nutritionist.id)
             )

      {:ok, _} = Accounts.update_food_safety(client.id, %{"allergens" => ["peanuts"]})
      feta = food("Feta")
      :ok = Accounts.set_food_preference(client.id, feta.id, "love")

      {:ok, view, html} = live(conn, ~p"/nutritionist/clients/#{client.id}")
      assert html =~ "Peanuts"
      assert html =~ "Feta"

      view
      |> form("#food-note-form", %{food_note: %{target: feta.id, text: "max 2× a week"}})
      |> render_submit()

      assert render(view) =~ "max 2× a week"
      record = Professionals.get_client_record_by_user(nutritionist.id, client.id)
      assert [%{kind: "limit"}] = Professionals.list_client_food_notes(record.id)
    end
  end

  describe "admin preference foods" do
    setup %{conn: conn} do
      admin = user_fixture(%{email: Application.get_env(:mehungry, :admin_email)})
      %{conn: log_in_user(conn, admin)}
    end

    test "lists a group, adds a food and switches it off", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/professional/preference-foods?group=proteins")
      assert html =~ "Eggs"

      view |> element("#add-preference-food") |> render_click()

      view
      |> form("#preference-food-form", %{
        preference_food: %{
          label_en: "Quail eggs",
          label_el: "Αυγά ορτυκιού",
          emoji: "🥚",
          match_terms: "quail, ορτυκ",
          group: "proteins"
        }
      })
      |> render_submit()

      food = Enum.find(PreferenceFoods.list_group("proteins"), &(&1.label_en == "Quail eggs"))
      assert food.match_terms == ["quail", "ορτυκ"]

      view
      |> element("#preference-food-#{food.id} button[phx-click=toggle_active]")
      |> render_click()

      refute Enum.any?(PreferenceFoods.list_active(), &(&1.id == food.id))
    end
  end
end
