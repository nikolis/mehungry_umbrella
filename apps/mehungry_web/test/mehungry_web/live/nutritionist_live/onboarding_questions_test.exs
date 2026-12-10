defmodule MehungryWeb.NutritionistLive.OnboardingQuestionsTest do
  @moduledoc """
  Covers the nutritionist's client questionnaire editor (snapshot-on-first-use),
  the client self-fill form, and the user-onboarding answers surfaced back to the
  nutritionist on the client file.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Onboarding, Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.TutorClientAssignment

  setup %{conn: conn} do
    nutritionist = user_fixture()

    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    client = user_fixture()

    Repo.insert!(%TutorClientAssignment{professional_id: nutritionist.id, client_id: client.id})

    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client.id,
        full_name: "Test Client"
      })

    # An admin default the nutritionist's set is seeded from.
    {:ok, _} =
      Onboarding.create_question(%{
        "scope" => "client_default",
        "prompt_en" => "Reason for visit",
        "question_type" => "value"
      })

    %{nutritionist: nutritionist, client: client, record: record}
  end

  test "nutritionist editor seeds from the default on first open", %{
    conn: conn,
    nutritionist: nutritionist
  } do
    {:ok, _view, html} =
      conn |> log_in_user(nutritionist) |> live(~p"/nutritionist/onboarding-questions")

    assert html =~ "Questionnaire"
    assert html =~ "Reason for visit"
    assert [%{scope: "client"}] = Onboarding.list_questions("client", nutritionist.id)
  end

  test "client self-fills the questionnaire", %{
    conn: conn,
    nutritionist: nutritionist,
    client: client,
    record: record
  } do
    # Seed the nutritionist's own set.
    Onboarding.ensure_client_questions(nutritionist.id)
    [q] = Onboarding.list_active_questions("client", nutritionist.id)

    {:ok, view, html} =
      conn
      |> log_in_user(client)
      |> live(~p"/nutritionist-onboarding/#{nutritionist.id}")

    # The answers are health data: nothing is asked before the client consents.
    assert html =~ "Your consent for health data"
    refute html =~ "Reason for visit"

    # A crafted submit without consent stores nothing.
    render_submit(view, "save", %{
      "answers" => %{to_string(q.id) => %{"value_text" => "Sneaked in"}}
    })

    assert Onboarding.get_answers("professional_client", record.id) == %{}

    html = render_click(view, "grant_clinical_consent")
    assert html =~ "Reason for visit"
    assert Professionals.clinical_consent_granted?(client.id)

    view
    |> form("form", %{"answers" => %{to_string(q.id) => %{"value_text" => "Weight management"}}})
    |> render_submit()

    answers = Onboarding.get_answers("professional_client", record.id)
    assert answers[q.id].value_text == "Weight management"
  end

  test "a client who already consented goes straight to the questions", %{
    conn: conn,
    nutritionist: nutritionist,
    client: client
  } do
    {:ok, _} =
      Professionals.grant_clinical_consent(client.id, Professionals.clinical_consent_version())

    {:ok, _view, html} =
      conn
      |> log_in_user(client)
      |> live(~p"/nutritionist-onboarding/#{nutritionist.id}")

    assert html =~ "Reason for visit"
    refute html =~ "Your consent for health data"
  end

  # 8-C: a seeded clinical prompt carries a plain-language line for the client
  # (until the nutritionist rewords it), and the save button clears the phone's
  # bottom bar.
  test "seeded prompts explain themselves; a reworded one doesn't", %{
    conn: conn,
    nutritionist: nutritionist,
    client: client
  } do
    {:ok, _} =
      Professionals.grant_clinical_consent(client.id, Professionals.clinical_consent_version())

    for {prompt, key} <- [
          {"Milestone events", "milestone_events"},
          {"Life so far", "past_attempts"}
        ] do
      {:ok, _} =
        Onboarding.create_question(%{
          "scope" => "client",
          "professional_id" => nutritionist.id,
          "prompt_en" => prompt,
          "question_type" => "value",
          "source_key" => key
        })
    end

    {:ok, view, html} =
      conn
      |> log_in_user(client)
      |> live(~p"/nutritionist-onboarding/#{nutritionist.id}")

    assert html =~ "Life events that changed how you eat or your weight"
    refute html =~ "Diets or programmes you&#39;ve tried before"
    assert has_element?(view, "#client-questionnaire.pb-28")
  end

  test "a new client with no file yet can answer; the first save starts the file", %{
    conn: conn,
    nutritionist: nutritionist
  } do
    newcomer = user_fixture()

    Repo.insert!(%TutorClientAssignment{professional_id: nutritionist.id, client_id: newcomer.id})

    {:ok, _} =
      Professionals.grant_clinical_consent(newcomer.id, Professionals.clinical_consent_version())

    {:ok, view, html} =
      conn
      |> log_in_user(newcomer)
      |> live(~p"/nutritionist-onboarding/#{nutritionist.id}")

    assert html =~ "Reason for visit"
    # Opening the page alone does not create a file.
    assert Professionals.get_client_record_by_user(nutritionist.id, newcomer.id) == nil

    [q] = Onboarding.list_active_questions("client", nutritionist.id)

    html =
      view
      |> form("form", %{"answers" => %{to_string(q.id) => %{"value_text" => "New here"}}})
      |> render_submit()

    assert html =~ "your answers have been saved"
    record = Professionals.get_client_record_by_user(nutritionist.id, newcomer.id)
    assert record
    assert Onboarding.get_answers("professional_client", record.id)[q.id].value_text == "New here"
  end

  test "self-fill is refused to a non-client", %{conn: conn, nutritionist: nutritionist} do
    stranger = user_fixture()

    assert {:error, {:redirect, %{to: "/home"}}} =
             conn
             |> log_in_user(stranger)
             |> live(~p"/nutritionist-onboarding/#{nutritionist.id}")
  end

  test "user onboarding answers surface on the client file", %{
    conn: conn,
    nutritionist: nutritionist,
    client: client
  } do
    {:ok, uq} =
      Onboarding.create_question(%{
        "scope" => "user",
        "prompt_en" => "What is your main goal?",
        "question_type" => "value"
      })

    Onboarding.upsert_answers(
      "user",
      client.id,
      %{to_string(uq.id) => %{"value_text" => "Lower cholesterol"}},
      [uq]
    )

    # Onboarding answers live on the client file's Record tab.
    {:ok, _view, html} =
      conn
      |> log_in_user(nutritionist)
      |> live(~p"/nutritionist/clients/#{client.id}?tab=record")

    assert html =~ "Onboarding answers"
    assert html =~ "What is your main goal?"
    assert html =~ "Lower cholesterol"
  end

  describe "questions only for the nutritionist (5-F)" do
    setup %{nutritionist: nutritionist} do
      {:ok, _} =
        Onboarding.create_question(%{
          "scope" => "client_default",
          "prompt_en" => "Observations",
          "question_type" => "value",
          "audience" => "clinician"
        })

      Onboarding.ensure_client_questions(nutritionist.id)

      observations =
        Enum.find(
          Onboarding.list_questions("client", nutritionist.id),
          &(&1.prompt_en == "Observations")
        )

      %{observations: observations}
    end

    test "are never shown to the client", %{conn: conn, nutritionist: n, client: client} do
      {:ok, _} =
        Professionals.grant_clinical_consent(client.id, Professionals.clinical_consent_version())

      {:ok, _view, html} =
        conn |> log_in_user(client) |> live(~p"/nutritionist-onboarding/#{n.id}")

      assert html =~ "Reason for visit"
      refute html =~ "Observations"
    end

    test "are filled in on the client file, apart from the client's answers", %{
      conn: conn,
      nutritionist: n,
      client: client,
      record: record,
      observations: observations
    } do
      {:ok, view, _html} =
        conn |> log_in_user(n) |> live(~p"/nutritionist/clients/#{client.id}?tab=record")

      assert has_element?(view, "#clinician-questions", "Observations")

      view
      |> form("#clinician-questions-form", %{
        "answers" => %{to_string(observations.id) => %{"value_text" => "Anxious about weighing"}}
      })
      |> render_submit()

      assert Onboarding.get_answers("professional_client", record.id)[observations.id].value_text ==
               "Anxious about weighing"

      assert has_element?(view, "#clinician-questions textarea", "Anxious about weighing")
    end

    test "the editor marks and sets them", %{conn: conn, nutritionist: n} do
      {:ok, view, html} = conn |> log_in_user(n) |> live(~p"/nutritionist/onboarding-questions")
      assert html =~ "only for you"
      assert has_element?(view, "#onboarding-questions", "Observations")
    end
  end
end
