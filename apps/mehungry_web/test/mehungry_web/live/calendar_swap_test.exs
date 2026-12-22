defmodule MehungryWeb.CalendarSwapTest do
  @moduledoc """
  Outside review D-11: on the web calendar a client swaps a food their
  nutritionist planned for an equivalent from the nutritionist's exchange
  lists; the nutritionist's calendar shows what it replaced.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.FoodFixtures, only: [ingredient_fixture: 1, measurement_unit_fixture: 0]

  alias Mehungry.Food.{Exchanges, IngredientNutrient, Nutrient}
  alias Mehungry.{History, Professionals, Repo, Subscriptions}
  alias Mehungry.History.IngredientUserMeal
  alias Mehungry.Professionals.TutorClientAssignment

  defp food(name, protein) do
    ingredient = ingredient_fixture(%{name: "#{name} #{System.unique_integer([:positive])}"})
    nutrient = Repo.get_by(Nutrient, name: "Protein") || Repo.insert!(%Nutrient{name: "Protein"})

    Repo.insert!(%IngredientNutrient{
      ingredient_id: ingredient.id,
      nutrient_id: nutrient.id,
      amount: protein
    })

    {:ok, _} = Exchanges.add_food(ingredient.id, "meat_lean")
    ingredient
  end

  setup %{conn: conn} do
    Mehungry.Languages.get_language_by_name("el") ||
      Mehungry.Languages.create_language(%{name: "el"})

    pro = Mehungry.AccountsFixtures.user_fixture()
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
    {:ok, record} = Professionals.set_exchange_plan(record, %{"meat_lean" => "4"})
    {:ok, _} = Professionals.set_client_allergies(record, %{"allergens" => ["crustaceans"]})
    gram = measurement_unit_fixture()

    chicken = food("Chicken breast, roasted", 31.0)
    cod = food("Cod, cooked", 23.0)
    shrimp = food("Shrimp, cooked", 24.0)

    at = NaiveDateTime.new!(Date.utc_today(), ~T[13:00:00])

    {:ok, meal} =
      History.create_user_meal(
        %{
          user_id: client.id,
          title: "Lunch",
          meal_type: "lunch",
          start_dt: at,
          end_dt: at,
          ingredient_user_meals: [
            %{ingredient_id: chicken.id, measurement_unit_id: gram.id, quantity: 50.0}
          ]
        },
        added_by: pro.id
      )

    [ium] = Repo.preload(meal, :ingredient_user_meals).ingredient_user_meals

    %{
      conn: conn,
      pro: pro,
      client: client,
      gram: gram,
      meal: meal,
      ium: ium,
      chicken: chicken,
      cod: cod,
      shrimp: shrimp
    }
  end

  defp open_calendar(conn, user, path \\ ~p"/calendar") do
    {:ok, view, _html} =
      conn
      |> log_in_user(user)
      |> put_connect_params(%{"viewport" => %{"width" => 1200}})
      |> live(path)

    view
  end

  test "a planned food shows Swap; a food the client logged does not", ctx do
    at = NaiveDateTime.new!(Date.utc_today(), ~T[18:00:00])

    {:ok, own} =
      History.create_user_meal(
        %{
          user_id: ctx.client.id,
          title: "Dinner",
          meal_type: "dinner",
          start_dt: at,
          end_dt: at,
          ingredient_user_meals: [
            %{ingredient_id: ctx.cod.id, measurement_unit_id: ctx.gram.id, quantity: 60.0}
          ]
        },
        added_by: ctx.client.id
      )

    [own_ium] = Repo.preload(own, :ingredient_user_meals).ingredient_user_meals
    view = open_calendar(ctx.conn, ctx.client)

    assert has_element?(view, ~s(button.swap-button[phx-value-id="#{ctx.ium.id}"]))
    refute has_element?(view, ~s(button.swap-button[phx-value-id="#{own_ium.id}"]))
  end

  test "the dialog leaves out the allergen food; a click swaps and flashes", ctx do
    view = open_calendar(ctx.conn, ctx.client)

    view |> element(~s(button.swap-button[phx-value-id="#{ctx.ium.id}"])) |> render_click()

    assert has_element?(view, "#swap-dialog")
    assert has_element?(view, ~s(button.swap-option[phx-value-ingredient="#{ctx.cod.id}"]))
    refute has_element?(view, ~s(button.swap-option[phx-value-ingredient="#{ctx.shrimp.id}"]))
    assert render(view) =~ "≈ 60 g"

    html =
      view
      |> element(~s(button.swap-option[phx-value-ingredient="#{ctx.cod.id}"]))
      |> render_click()

    assert html =~ "Swapped. Your nutritionist will see the change."
    refute has_element?(view, "#swap-dialog")
    assert html =~ "Planned: "

    row = Repo.get!(IngredientUserMeal, ctx.ium.id)
    assert row.ingredient_id == ctx.cod.id and row.quantity == 60.0

    # Back to the planned food.
    view |> element(~s(button.swap-button[phx-value-id="#{ctx.ium.id}"])) |> render_click()
    view |> element("#swap-back") |> render_click()
    assert Repo.get!(IngredientUserMeal, ctx.ium.id).ingredient_id == ctx.chicken.id
  end

  test "a forged swap is refused", ctx do
    stranger = Mehungry.AccountsFixtures.user_fixture()
    view = open_calendar(ctx.conn, stranger)

    html = render_click(view, "swap_food", %{"id" => ctx.ium.id, "ingredient" => ctx.cod.id})
    assert html =~ "This food can no longer be swapped."
    assert Repo.get!(IngredientUserMeal, ctx.ium.id).ingredient_id == ctx.chicken.id

    html = render_click(view, "open_swap", %{"id" => ctx.ium.id})
    assert html =~ "This food can no longer be swapped."
    refute has_element?(view, "#swap-dialog")

    # The client, but a food the list does not offer (the allergen).
    view = open_calendar(ctx.conn, ctx.client)
    render_click(view, "swap_food", %{"id" => ctx.ium.id, "ingredient" => ctx.shrimp.id})
    assert Repo.get!(IngredientUserMeal, ctx.ium.id).ingredient_id == ctx.chicken.id

    render_click(view, "swap_food", %{"id" => "x", "ingredient" => "1"})
  end

  test "in Greek", ctx do
    view = open_calendar(ctx.conn, ctx.client, ~p"/el/calendar")

    assert has_element?(view, ~s(button.swap-button[aria-label^="Αλλαγή: "]))
    view |> element(~s(button.swap-button[phx-value-id="#{ctx.ium.id}"])) |> render_click()
    html = render(view)
    assert html =~ "Αλλαγή με ισοδύναμο"
    assert html =~ "πίνακες ισοδυνάμων"
  end

  test "another user's food cannot be opened in the ingredient view", ctx do
    stranger = Mehungry.AccountsFixtures.user_fixture()

    assert_raise Ecto.NoResultsError, fn ->
      open_calendar(ctx.conn, stranger, ~p"/calendar/ingredient/#{ctx.ium.id}")
    end

    # The owner still can.
    view = open_calendar(ctx.conn, ctx.client, ~p"/calendar/ingredient/#{ctx.ium.id}")
    assert has_element?(view, "#calendar_ingredient_details_modal")
  end

  test "the nutritionist's calendar shows what the client's swap replaced", ctx do
    {:ok, _} = Professionals.swap_planned_food(ctx.client.id, ctx.ium.id, ctx.cod.id)
    {:ok, _} = Subscriptions.upsert_subscription(ctx.pro.id, %{tier: "pro", status: "active"})

    view = open_calendar(ctx.conn, ctx.pro, "/nutritionist/clients/#{ctx.client.id}/plan")

    assert render(view) =~ ~r/Swapped by the client · was Chicken breast, roasted \d+ \(50 g\)/
    assert has_element?(view, ~s(button[aria-label*="swapped by the client from Chicken breast"]))
    assert has_element?(view, ~s(button[aria-label*="changed by the client"]))
  end

  describe "without the client's health-data consent" do
    setup ctx do
      {:ok, _} = Professionals.withdraw_clinical_consent(ctx.client.id)
      :ok
    end

    test "the swap does not promise the nutritionist will see it", ctx do
      view = open_calendar(ctx.conn, ctx.client)
      view |> element(~s(button.swap-button[phx-value-id="#{ctx.ium.id}"])) |> render_click()

      html =
        view
        |> element(~s(button.swap-option[phx-value-ingredient="#{ctx.cod.id}"]))
        |> render_click()

      assert html =~ "Swapped."
      refute html =~ "Your nutritionist will see the change."
    end

    test "the nutritionist's calendar leaves the swapped meal out", ctx do
      {:ok, _} = Professionals.swap_planned_food(ctx.client.id, ctx.ium.id, ctx.cod.id)
      {:ok, _} = Subscriptions.upsert_subscription(ctx.pro.id, %{tier: "pro", status: "active"})

      view = open_calendar(ctx.conn, ctx.pro, "/nutritionist/clients/#{ctx.client.id}/plan")

      html = render(view)
      refute html =~ "Swapped by the client"
      refute has_element?(view, ~s(button[aria-label*="changed by the client"]))

      # Back to the planned food: still changed by the client, still hidden.
      {:ok, _} = Professionals.swap_planned_food(ctx.client.id, ctx.ium.id, ctx.chicken.id)
      view = open_calendar(ctx.conn, ctx.pro, "/nutritionist/clients/#{ctx.client.id}/plan")
      refute render(view) =~ "Chicken breast"
    end
  end
end
