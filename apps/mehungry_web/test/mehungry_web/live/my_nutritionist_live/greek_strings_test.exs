defmodule MehungryWeb.MyNutritionistLive.GreekStringsTest do
  @moduledoc """
  The client-connection screens added on 2026-12-04 (health-data consent,
  questionnaire card, invite-a-booker) render in Greek under /el.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.Professionals
  alias Mehungry.Professionals.TutorClientAssignment
  alias Mehungry.{Repo, Subscriptions}

  setup :register_and_log_in_user

  test "the client hub asks for consent and offers the questionnaire in Greek",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: professional.id, client_id: client.id})

    {:ok, _} =
      Mehungry.Onboarding.create_question(%{
        "scope" => "client_default",
        "prompt_en" => "Reason for visit",
        "question_type" => "value"
      })

    {:ok, view, html} = live(conn, "/el/my-nutritionist")

    assert html =~ "Η συγκατάθεσή σας για δεδομένα υγείας"
    assert html =~ "Συμφωνώ"
    assert html =~ "Συμπληρώστε το ερωτηματολόγιο"
    assert html =~ "0 από 1 απαντημένες"

    html = render_click(view, "grant_clinical_consent")
    assert html =~ "Ευχαριστούμε — η συγκατάθεσή σας καταγράφηκε."
    assert html =~ "Ανάκληση συγκατάθεσης"
  end

  test "a non-client booker's appointment offers the invitation in Greek",
       %{conn: conn, user: nutritionist} do
    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    booker = Mehungry.AccountsFixtures.user_fixture()

    {:ok, appt} =
      Professionals.create_appointment(%{
        professional_id: nutritionist.id,
        client_id: booker.id,
        scheduled_at: ~N[2099-03-01 10:00:00],
        ends_at: ~N[2099-03-01 11:00:00],
        title: "Intro",
        status: "requested"
      })

    # The workspace has no URL locale; it follows the session locale.
    conn = Plug.Conn.put_session(conn, "locale", "el")
    {:ok, view, html} = live(conn, "/nutritionist/appointments")
    assert html =~ "Δεν είναι ακόμη πελάτης σας"

    html = render_click(view, "edit_appointment", %{"id" => to_string(appt.id)})
    assert html =~ "Πρόσκληση ως πελάτη"
  end
end
