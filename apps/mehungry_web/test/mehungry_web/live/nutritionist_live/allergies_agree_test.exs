defmodule MehungryWeb.NutritionistLive.AllergiesAgreeTest do
  @moduledoc """
  Worklist 6-A, on screen: the client file shows inferred allergies as
  "Suggested — confirm" with their source; the printout prints only the record
  (with what the note says about it) and leaves allergen foods out of the
  exchange lists; the Plan marks an allergen meal in its own cell and in the
  meal dialog's recipe picker.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.FoodFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Food.ExchangeFood
  alias Mehungry.Professionals.TutorClientAssignment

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

    {:ok, record} = Professionals.ensure_client_record(pro.id, client)
    %{conn: log_in_user(conn, pro), pro: pro, client: client, record: record}
  end

  test "an allergen found in the note is suggested; Confirm ticks it, Dismiss drops it", ctx do
    {:ok, _} =
      Professionals.set_client_allergies(ctx.record, %{
        "allergy_notes" => "Αράπικα φιστίκια; sesame"
      })

    {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}")
    card = view |> element("#allergy-suggestions") |> render()
    assert card =~ "Suggested — confirm"
    assert card =~ "Peanuts"
    assert card =~ "your note"
    # Αράπικα φιστίκια are peanuts, not tree nuts.
    refute card =~ "Tree nuts"

    view
    |> element(~s(button[phx-click="confirm_allergy"][phx-value-key="allergen:peanuts"]))
    |> render_click()

    view
    |> element(~s(button[phx-click="dismiss_allergy"][phx-value-key="allergen:sesame"]))
    |> render_click()

    record = Professionals.get_client_record_by_user(ctx.pro.id, ctx.client.id)
    assert record.allergens == ["peanuts"]
    assert record.allergy_dismissed == ["allergen:sesame"]
    refute has_element?(view, "#allergy-suggestions")
    assert Professionals.client_allergies(ctx.pro.id, ctx.client.id).allergens == ["peanuts"]
  end

  test "the client's own answer: Dismiss asks first, the dismissed list restores it", ctx do
    {:ok, _} =
      Professionals.grant_clinical_consent(
        ctx.client.id,
        Professionals.clinical_consent_version()
      )

    {:ok, _} = Mehungry.Accounts.update_food_safety(ctx.client.id, %{"allergens" => ["sesame"]})

    {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}")

    dismiss =
      element(view, ~s(button[phx-click="dismiss_allergy"][phx-value-key="allergen:sesame|"]))

    assert render(dismiss) =~ "data-confirm"
    render_click(dismiss)

    refute has_element?(view, "#allergy-suggestions")
    refute "sesame" in Professionals.client_allergies(ctx.pro.id, ctx.client.id).allergens
    assert has_element?(view, "#allergy-dismissed", "Dismissed suggestions (1)")

    view |> element(~s(#allergy-dismissed button[phx-click="restore_allergy"])) |> render_click()
    assert has_element?(view, "#allergy-suggestions", "Sesame")
    refute has_element?(view, "#allergy-dismissed")
    assert "sesame" in Professionals.client_allergies(ctx.pro.id, ctx.client.id).allergens
  end

  test "the printout: the record with its severity, suggestions on screen only, allergen foods out of the exchange lists",
       ctx do
    {:ok, record} =
      Professionals.set_client_allergies(ctx.record, %{
        "allergens" => ["nuts"],
        "allergy_notes" => "Tree nut allergy (anaphylaxis, carries an EpiPen); milk"
      })

    {:ok, _} = Professionals.set_exchange_plan(record, %{"fat" => "2"})

    for name <- ["Almonds, raw", "Olive oil"] do
      ing = ingredient_fixture(%{name: "#{name} #{System.unique_integer()}"})

      Repo.insert!(%ExchangeFood{
        group: "fat",
        portion_g: 10.0,
        name_en: name,
        name_el: name,
        ingredient_id: ing.id
      })
    end

    {:ok, view, html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/print")

    box = view |> element("#plan-allergies") |> render()
    assert box =~ "Tree nuts — anaphylaxis, carries an EpiPen"
    # "milk" is in the note, so printed in its words — but Milk, inferred from
    # it, is not printed as a confirmed allergen; it's listed on screen to confirm.
    refute box =~ "Milk"
    assert view |> element("#plan-allergy-suggestions") |> render() =~ "Milk"
    assert html =~ ~s(id="plan-allergy-suggestions" class="no-print)

    lists = view |> element("#plan-exchanges") |> render()
    assert lists =~ "Olive oil"
    refute lists =~ "Almonds, raw —"
    assert view |> element("#exchange-allergy-note") |> render() =~ "Almonds, raw"
  end

  describe "the Plan" do
    setup ctx do
      peanut = ingredient_fixture(%{name: "Peanuts, roasted #{System.unique_integer()}"})
      mu = measurement_unit_fixture()

      recipe =
        recipe_fixture(ctx.client, %{
          title: "Asian salad",
          recipe_ingredients: [
            %{ingredient_id: peanut.id, measurement_unit_id: mu.id, quantity: 30}
          ]
        })

      {:ok, _} = Professionals.set_client_allergies(ctx.record, %{"allergens" => ["peanuts"]})
      %{recipe: recipe}
    end

    test "an allergen meal is marked in its own cell", ctx do
      today = Date.utc_today()

      {:ok, meal} =
        Mehungry.History.create_user_meal(%{
          user_id: ctx.client.id,
          title: "Lunch",
          meal_type: "lunch",
          start_dt: NaiveDateTime.new!(today, ~T[13:00:00]),
          end_dt: NaiveDateTime.new!(today, ~T[13:30:00]),
          recipe_user_meals: [
            %{recipe_id: ctx.recipe.id, consume_portions: 1, cooking_portions: 1}
          ]
        })

      {:ok, view, _html} =
        ctx.conn
        |> put_connect_params(%{"viewport" => %{"width" => 1200}})
        |> live("/nutritionist/clients/#{ctx.client.id}/plan/#{today}")

      assert has_element?(
               view,
               ~s(button[phx-click="edit_modal"][phx-value-id="#{meal.id}"] .allergen-mark)
             )
    end

    test "the meal dialog's picker marks a recipe holding an allergy before it's chosen", ctx do
      date = Date.add(Date.utc_today(), 1) |> Date.to_iso8601()

      {:ok, view, _html} =
        ctx.conn
        |> put_connect_params(%{"viewport" => %{"width" => 1200}})
        |> live("/nutritionist/clients/#{ctx.client.id}/plan/#{date}/lunch")

      html =
        view
        |> element("#select_component_recipe_search_component0 [phx-focus=search_input_focus]")
        |> render_keyup(%{"value" => "Asian"})

      assert html =~ ~r/Asian salad/i
      assert html =~ "⚠ Contains: Peanuts"
    end
  end
end
