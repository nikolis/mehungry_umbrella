defmodule MehungryWeb.NutritionistLive.GreekWordingTest do
  @moduledoc """
  Worklist 7-F: the paywall, the questionnaire list, the claim page, the
  services dialog, the dietary phase, the confirm dialog, the template editor
  and the research search in Greek.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Accounts, Onboarding, Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.TutorClientAssignment

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    profile = Accounts.create_user_profile_if_needed(pro)
    {:ok, _} = Accounts.update_user_language(profile, "el")

    conn = conn |> log_in_user(pro) |> Plug.Conn.put_session("locale", "el")
    %{conn: conn, pro: pro}
  end

  test "the paywall is Greek", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/el/upgrade")

    assert html =~ "Το πακέτο Pro σας"
    assert html =~ "Τρέχον πακέτο"
    assert html =~ "Διαχείριση συνδρομής"
    refute html =~ "Current plan"
    refute html =~ "Manage subscription"
  end

  test "the questionnaire list shows the Greek prompt", %{conn: conn} do
    {:ok, _} =
      Onboarding.create_question(%{
        "scope" => "client_default",
        "prompt_en" => "Reason for visit",
        "prompt_el" => "Αιτία προσέλευσης",
        "question_type" => "value"
      })

    {:ok, _view, html} = live(conn, ~p"/nutritionist/onboarding-questions")
    assert html =~ "Αιτία προσέλευσης"
    refute html =~ "Reason for visit"
  end

  test "the claim page follows the nutritionist's language and names them, not the username",
       %{pro: pro} do
    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: pro.id,
        display_name: "Ελένη Παππά",
        specialization: "Διαιτολόγος - Διατροφολόγος",
        city: "Αθήνα",
        bio: "Κλινική διαιτολόγος."
      })

    {:ok, %{claim_token: token}} = Professionals.create_managed_client(pro.id, "maria.k.test")

    # A fresh browser asking for English still gets the practice's Greek.
    html =
      build_conn()
      |> put_req_header("accept-language", "en")
      |> get("/claim/#{token}")
      |> html_response(200)

    assert html =~ "Ενεργοποιήστε τον λογαριασμό σας"
    assert html =~ "Ελένη Παππά"
    refute html =~ "maria.k.test"

    html = build_conn() |> get("/claim/#{token}?lang=en") |> html_response(200)
    assert html =~ "Claim your account"
  end

  test "the services dialog and the free intro are Greek", %{conn: conn} do
    {:ok, view, html} = live(conn, "/nutritionist/payments")
    assert html =~ "Δωρεάν γνωριμία 15′"

    html = view |> element(~s(button[phx-value-kind="session"])) |> render_click()
    assert html =~ "Νέα συνεδρία"
    refute html =~ "Νέο session"
  end

  test "no dietary phase reads Καμία", %{conn: conn, pro: pro} do
    client = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

    {:ok, _view, html} = live(conn, "/nutritionist/clients/#{client.id}/plan")
    assert html =~ "Διατροφική φάση: Καμία"
  end

  test "the confirm dialog's dismiss is Πίσω, not a second Ακύρωση", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments")
    assert view |> element("#confirm-dialog [data-confirm-cancel]") |> render() =~ "Πίσω"
  end

  test "the template editor's labels are Greek", %{conn: conn, pro: pro} do
    {:ok, blueprint} =
      Mehungry.MealBlueprints.create_blueprint(
        Mehungry.MealBlueprints.default_blueprint_attrs(pro.id, "Πρότυπο")
      )

    {:ok, _view, html} = live(conn, "/nutritionist/blueprints/#{blueprint.id}/edit")
    assert html =~ "Ορατότητα"
    assert html =~ "Τυπική ημέρα"
    refute html =~ "Condition (disease)"
  end

  test "a Greek research query is searched in English", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/nutritionist/research")
    view |> element(~s(button[phx-click="set_mode"][phx-value-mode="papers"])) |> render_click()

    html = view |> element("#research-search-form") |> render_change(%{"q" => "ψευδάργυρος"})
    assert html =~ "“zinc”"
    refute has_element?(view, "#research-search-in-english")

    view |> element("#research-search-form") |> render_change(%{"q" => "ξυλοκερατιά"})
    assert has_element?(view, "#research-search-in-english")
  end
end
