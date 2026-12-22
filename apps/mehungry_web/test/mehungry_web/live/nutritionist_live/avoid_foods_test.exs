defmodule MehungryWeb.NutritionistLive.AvoidFoodsTest do
  @moduledoc """
  Worklist 8-G: a food note can name foods to avoid. "Χαμηλό κάλιο — όχι
  μπανάνα" used to stop nothing. Hard: enforced like an allergy — marked on the
  Plan, in the AI's guard, printed. Soft: kept out of AI drafts, and a hand
  edit that adds one warns.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.{History, Professionals, Repo, Subscriptions}
  alias Mehungry.Food.IngredientTranslation
  alias Mehungry.Professionals.{ClientFoodNotes, ClientMealContext, TutorClientAssignment}

  setup %{conn: conn} do
    Mehungry.Languages.get_language_by_name("el") ||
      Mehungry.Languages.create_language(%{name: "el"})

    pro = user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

    # The nutritionist sees the client's own meals only with their
    # health-data consent (D-3/D-7 follow-up).
    {:ok, _} =
      Mehungry.Professionals.grant_clinical_consent(
        client.id,
        Mehungry.Professionals.clinical_consent_version()
      )

    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: pro.id,
        user_id: client.id,
        full_name: "CKD Client"
      })

    mu = measurement_unit_fixture(%{name: "g"})
    banana = ingredient_fixture(%{name: "Bananas, raw #{System.unique_integer([:positive])}"})

    Repo.insert!(%IngredientTranslation{
      ingredient_id: banana.id,
      language_name: "el",
      name: "Μπανάνες, ωμές",
      status: "verified"
    })

    %{
      conn: log_in_user(conn, pro),
      pro: pro,
      client: client,
      record: record,
      banana: banana,
      mu: mu
    }
  end

  defp avoid(pro, client, strength, text) do
    {:ok, _} =
      ClientFoodNotes.add_note(pro.id, client.id, %{
        "kind" => "avoid",
        "strength" => strength,
        "text" => text
      })
  end

  defp banana_meal(client, banana, mu) do
    {:ok, meal} =
      History.create_user_meal(%{
        user_id: client.id,
        title: "Snack",
        meal_type: "morning_snack",
        start_dt: NaiveDateTime.new!(Date.utc_today(), ~T[10:00:00]),
        ingredient_user_meals: [
          %{ingredient_id: banana.id, measurement_unit_id: mu.id, quantity: 120.0}
        ]
      })

    meal
  end

  test "an avoid note needs a strength and a food" do
    pro = user_fixture()
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

    # The nutritionist sees the client's own meals only with their
    # health-data consent (D-3/D-7 follow-up).
    {:ok, _} =
      Mehungry.Professionals.grant_clinical_consent(
        client.id,
        Mehungry.Professionals.clinical_consent_version()
      )

    assert {:error, cs} =
             ClientFoodNotes.add_note(pro.id, client.id, %{"kind" => "avoid", "text" => "x y z"})

    assert cs.errors[:strength]

    assert {:error, cs} =
             ClientFoodNotes.add_note(pro.id, client.id, %{
               "kind" => "avoid",
               "strength" => "hard"
             })

    assert cs.errors[:text]
  end

  test "hard: the Greek word is enforced like an allergy", ctx do
    avoid(ctx.pro, ctx.client, "hard", "μπανάνα")
    allergies = Professionals.client_allergies(ctx.pro.id, ctx.client.id)

    assert allergies.avoid_foods == ["μπανάνα"]
    # The AI's guard gets the English catalogue word too.
    assert Enum.any?(
             ClientMealContext.resolve(ctx.pro.id, ctx.client.id).allergen_terms,
             &(&1 =~ "banana")
           )

    banana_meal(ctx.client, ctx.banana, ctx.mu)
    monday = Date.beginning_of_week(Date.utc_today())

    assert [%{codes: ["μπανάνα"]}] =
             Mehungry.Professionals.CalendarAllergens.hits(
               ctx.pro.id,
               ctx.client.id,
               monday,
               Date.add(monday, 6)
             )

    assert "Avoid: μπανάνα" in MehungryWeb.AllergenMarks.card_lines(allergies, "en")
  end

  test "soft: kept out of AI drafts, not marked, and a hand edit warns", ctx do
    avoid(ctx.pro, ctx.client, "soft", "μπανάνα")

    assert Professionals.client_allergies(ctx.pro.id, ctx.client.id).avoid_foods == []

    assert Enum.any?(
             ClientMealContext.resolve(ctx.pro.id, ctx.client.id).allergen_terms,
             &(&1 =~ "banana")
           )

    {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}/plan")
    # A meal added by hand: the dialog tells the page it saved.
    banana_meal(ctx.client, ctx.banana, ctx.mu)
    send(view.pid, {:meal_saved, %{}})

    assert render(view) =~ "list of foods to avoid"
    # Soft foods aren't marked like an allergy.
    refute render(view) =~ "must always avoid"
  end

  test "the client file's form adds a hard avoid note", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}")

    view
    |> form("#food-note-form", food_note: %{target: "avoid_hard", text: "μπανάνα"})
    |> render_submit()

    assert render(view) =~ "Avoid always"
    assert [%{strength: "hard"}] = ClientFoodNotes.avoid_foods(ctx.record.id)
  end
end
