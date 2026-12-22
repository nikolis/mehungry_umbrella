defmodule MehungryWeb.NutritionistLive.ClientAllergiesTest do
  @moduledoc """
  Worklist 5-B on the client file: the nutritionist records allergies on the
  Food & safety card without the client's consent, asks for consent instead of
  facing a dead wall, a draft holding an allergen needs "Approve anyway", and
  the plan printout lists the allergies.
  """
  use MehungryWeb.ConnCase
  use Oban.Testing, repo: Mehungry.Repo

  import Phoenix.LiveViewTest
  import Mehungry.FoodFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.ObanWorkers.ClientConnectionMailerWorker
  alias Mehungry.Professionals.{PlanDraft, TutorClientAssignment}

  setup %{conn: conn} do
    nutritionist = Mehungry.AccountsFixtures.user_fixture()

    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    client = Mehungry.AccountsFixtures.user_fixture()
    client = Repo.update!(Ecto.Changeset.change(client, name: "Aoife"))
    Repo.insert!(%TutorClientAssignment{professional_id: nutritionist.id, client_id: client.id})

    # The nutritionist sees the client's own meals only with their
    # health-data consent (D-3/D-7 follow-up).
    {:ok, _} =
      Mehungry.Professionals.grant_clinical_consent(
        client.id,
        Mehungry.Professionals.clinical_consent_version()
      )

    %{conn: log_in_user(conn, nutritionist), nutritionist: nutritionist, client: client}
  end

  test "allergies are recorded without consent, and consent can be requested", ctx do
    {:ok, _} = Mehungry.Professionals.withdraw_clinical_consent(ctx.client.id)
    {:ok, view, html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}")

    assert html =~ "Allergies you recorded"
    assert html =~ "None ticked."

    view |> element("#edit-allergies") |> render_click()

    html =
      view
      |> form("#allergies-form", %{
        "allergies" => %{
          "allergens" => ["", "peanuts"],
          "intolerances" => [""],
          "allergy_notes" => "anaphylaxis, carries an EpiPen; kiwi"
        }
      })
      |> render_submit()

    assert html =~ "Allergies saved"
    card = view |> element("#recorded-allergies") |> render()
    assert card =~ "Peanuts"
    assert card =~ "Checked by dish and ingredient name only"
    assert card =~ "kiwi"

    record = Professionals.get_client_record_by_user(ctx.nutritionist.id, ctx.client.id)
    assert record.allergens == ["peanuts"]

    # The nutritionist's own notes are usable without consent too.
    assert has_element?(view, "#food-note-form")

    view |> element("#request-consent") |> render_click()
    assert render(view) =~ "Request sent"

    assert_enqueued(
      worker: ClientConnectionMailerWorker,
      args: %{"kind" => "consent", "client_id" => ctx.client.id}
    )
  end

  test "condition chips are in Greek in a Greek workspace (5-C)", ctx do
    Mehungry.Languages.get_language_by_name("el") ||
      Mehungry.Languages.create_language(%{name: "el"})

    {:ok, condition} =
      Mehungry.Health.create_condition(%{name: "Type 2 Diabetes #{System.unique_integer()}"})

    Repo.insert!(%Mehungry.Health.ConditionTranslation{
      condition_id: condition.id,
      language_name: "el",
      name: "Διαβήτης τύπου 2"
    })

    {:ok, record} = Professionals.ensure_client_record(ctx.nutritionist.id, ctx.client)
    Professionals.add_client_condition(record.id, condition.id)

    conn = Plug.Conn.put_session(ctx.conn, "locale", "el")
    {:ok, _view, html} = live(conn, "/nutritionist/clients/#{ctx.client.id}")
    assert html =~ "Διαβήτης τύπου 2"
  end

  describe "a draft with an allergen" do
    setup ctx do
      peanut = ingredient_fixture(%{name: "Peanuts, roasted #{System.unique_integer()}"})
      mu = measurement_unit_fixture()

      recipe =
        recipe_fixture(ctx.nutritionist, %{
          title: "Asian salad",
          recipe_ingredients: [
            %{ingredient_id: peanut.id, measurement_unit_id: mu.id, quantity: 30}
          ]
        })

      {:ok, record} = Professionals.ensure_client_record(ctx.nutritionist.id, ctx.client)
      {:ok, _} = Professionals.set_client_allergies(record, %{"allergens" => ["peanuts"]})

      # Every main meal is planned and the client has no calorie range, so the
      # allergen is the only thing that blocks approval.
      entries =
        for day <- 1..7, type <- ~w(breakfast lunch dinner) do
          %{
            "day_index" => day,
            "meal_type" => type,
            "items" => [%{"recipe_id" => recipe.id, "servings" => 1}]
          }
        end

      draft =
        Repo.insert!(%PlanDraft{
          professional_id: ctx.nutritionist.id,
          client_id: ctx.client.id,
          start_date: Date.add(Date.beginning_of_week(Date.utc_today()), 7),
          status: "pending",
          mode: "replace_week",
          entries: entries
        })

      %{draft: draft}
    end

    test "is flagged, and a plain approve is refused", ctx do
      {:ok, view, _html} =
        live(
          ctx.conn,
          "/nutritionist/clients/#{ctx.client.id}/plan/#{Date.to_iso8601(ctx.draft.start_date)}"
        )

      flagged = view |> element("#plan-draft-allergens") |> render()
      assert flagged =~ "Asian salad"
      assert flagged =~ "Peanuts"
      assert render(view) =~ "Checked against every ingredient for: Peanuts"

      render_click(view, "draft_approve", %{"id" => ctx.draft.id})
      assert Repo.get!(PlanDraft, ctx.draft.id).status == "pending"

      # "Approve anyway" without the fingerprint of what the page showed is refused.
      render_click(view, "draft_approve", %{"id" => ctx.draft.id, "anyway" => "true"})
      assert Repo.get!(PlanDraft, ctx.draft.id).status == "pending"

      view |> element("#plan-draft-approve") |> render_click()
      refute Repo.get!(PlanDraft, ctx.draft.id).status == "pending"
    end

    test "'Approve anyway' doesn't cover an allergy recorded after the page loaded", ctx do
      {:ok, view, _html} =
        live(
          ctx.conn,
          "/nutritionist/clients/#{ctx.client.id}/plan/#{Date.to_iso8601(ctx.draft.start_date)}"
        )

      button = view |> element("#plan-draft-approve") |> render()
      [_, key] = Regex.run(~r/phx-value-acknowledged="([^"]+)"/, button)

      record = Professionals.get_client_record_by_user(ctx.nutritionist.id, ctx.client.id)

      {:ok, _} =
        Professionals.set_client_allergies(record, %{
          "allergens" => ["peanuts", "sesame"],
          "allergy_notes" => "salad"
        })

      html =
        render_click(view, "draft_approve", %{
          "id" => ctx.draft.id,
          "anyway" => "true",
          "acknowledged" => key
        })

      assert html =~ "The checks on this draft have changed"
      assert Repo.get!(PlanDraft, ctx.draft.id).status == "pending"
    end

    test "the printed plan lists the allergies", ctx do
      {:ok, _view, html} =
        live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/print")

      assert html =~ "Allergies and intolerances:"
      assert html =~ "Peanuts"
    end
  end

  describe "the client calendar" do
    setup ctx do
      peanut = ingredient_fixture(%{name: "Peanuts, roasted #{System.unique_integer()}"})
      mu = measurement_unit_fixture()

      recipe =
        recipe_fixture(ctx.nutritionist, %{
          title: "Asian salad",
          recipe_ingredients: [
            %{ingredient_id: peanut.id, measurement_unit_id: mu.id, quantity: 30}
          ]
        })

      {:ok, record} = Professionals.ensure_client_record(ctx.nutritionist.id, ctx.client)
      {:ok, _} = Professionals.set_client_allergies(record, %{"allergens" => ["peanuts"]})
      %{recipe: recipe}
    end

    defp put_on_calendar(ctx, date) do
      {:ok, meal} =
        Mehungry.History.create_user_meal(%{
          user_id: ctx.client.id,
          title: "Lunch",
          meal_type: "lunch",
          start_dt: NaiveDateTime.new!(date, ~T[13:00:00]),
          end_dt: NaiveDateTime.new!(date, ~T[13:30:00]),
          recipe_user_meals: [
            %{recipe_id: ctx.recipe.id, consume_portions: 1, cooking_portions: 1}
          ]
        })

      meal
    end

    test "flags a dish holding an allergen, however it got there", ctx do
      put_on_calendar(ctx, Date.utc_today())

      {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan")
      alert = view |> element("#calendar-allergen-hits") |> render()
      # One status strip above the grid; the dishes fold under a count (10-D).
      assert has_element?(view, "#plan-status-strip #plan-status-allergens")
      assert alert =~ "Asian salad"
      assert alert =~ "Peanuts"
    end

    test "a week without one shows no warning, and the warning follows the week", ctx do
      next_monday = Date.add(Date.beginning_of_week(Date.utc_today()), 7)
      put_on_calendar(ctx, next_monday)

      {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan")
      refute has_element?(view, "#calendar-allergen-hits")

      render_patch(
        view,
        "/nutritionist/clients/#{ctx.client.id}/plan/#{Date.to_iso8601(next_monday)}"
      )

      assert has_element?(view, "#calendar-allergen-hits")
    end
  end
end
