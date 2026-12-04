defmodule MehungryWeb.MyNutritionistLive.IndexTest do
  @moduledoc """
  Smoke + state tests for the client "My nutritionist" hub: the connected state
  shows ONLY the connected nutritionist (no directory search, no invitations from
  others), the unconnected state shows an empty-state prompt + a link to the full
  directory (no inline search/list), and a client connected to a professional
  with no published public profile still sees that nutritionist.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.Professionals
  alias Mehungry.Professionals.TutorClientAssignment
  alias Mehungry.Repo

  setup :register_and_log_in_user

  defp assign_nutritionist(client, professional) do
    %TutorClientAssignment{}
    |> TutorClientAssignment.changeset(%{professional_id: professional.id, client_id: client.id})
    |> Repo.insert!()
  end

  test "unconnected: shows an empty-state prompt + directory link, not a search/list",
       %{conn: conn} do
    {:ok, _view, html} = live(conn, "/en/my-nutritionist")

    assert html =~ "not connected to a nutritionist yet"
    assert html =~ "Browse the full directory"
    # No inline directory search/list on this screen anymore.
    refute html =~ ~s(name="q")
  end

  test "connected with a public profile: shows the nutritionist, no directory search",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()

    {:ok, _profile} =
      Professionals.create_professional_profile(%{
        user_id: professional.id,
        display_name: "Dr. Elena Papad-Test",
        specialization: "Sports nutrition",
        city: "Athens",
        bio: "Helping clients eat well, backed by USDA data.",
        is_public: true
      })

    assign_nutritionist(client, professional)

    {:ok, _view, html} = live(conn, "/en/my-nutritionist")

    assert html =~ "Your nutritionist"
    assert html =~ "Dr. Elena Papad-Test"
    assert html =~ "View full profile"
    # The directory search must NOT appear for a connected client.
    refute html =~ "Browse the full directory"
  end

  test "connected with open availability: can book an appointment from this screen",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()

    {:ok, _profile} =
      Professionals.create_professional_profile(%{
        user_id: professional.id,
        display_name: "Dr. Bookable",
        specialization: "Sports nutrition",
        city: "Athens",
        bio: "Helping clients eat well, backed by USDA data.",
        is_public: true
      })

    # A full week of 09:00–11:00 availability → future bookable slots.
    {:ok, _} =
      Professionals.replace_availabilities(
        professional.id,
        for(
          dow <- 0..6,
          do: %{day_of_week: dow, start_time: ~T[09:00:00], end_time: ~T[11:00:00]}
        )
      )

    assign_nutritionist(client, professional)

    {:ok, view, html} = live(conn, "/en/my-nutritionist")

    assert html =~ "Book an appointment"

    today = Date.utc_today()
    [slot | _] = Professionals.available_slots(professional.id, today, Date.add(today, 30))
    date = slot |> NaiveDateTime.to_date() |> Date.to_iso8601()

    view
    |> element(~s|button[phx-click="select_booking_date"][phx-value-date="#{date}"]|)
    |> render_click()

    view
    |> element(
      ~s|button[phx-click="select_booking_slot"][phx-value-at="#{NaiveDateTime.to_iso8601(slot)}"]|
    )
    |> render_click()

    html =
      view
      |> element(~s|form[phx-submit="confirm_booking"]|)
      |> render_submit(%{"notes" => ""})

    assert html =~ "Request sent!"

    appt =
      Repo.get_by(Professionals.Appointment,
        professional_id: professional.id,
        client_id: client.id
      )

    assert appt.status == "requested"
    assert appt.scheduled_at == slot
  end

  test "connected: appointments are shown on the nutritionist's clock, with the zone",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: professional.id,
        specialization: "Clinical",
        timezone: "Europe/Athens"
      })

    assign_nutritionist(client, professional)

    # 07:00 UTC on a winter day is 09:00 in Athens (EET, UTC+2).
    Repo.insert!(%Professionals.Appointment{
      professional_id: professional.id,
      client_id: client.id,
      scheduled_at: ~N[2099-01-15 07:00:00],
      title: "First consult",
      status: "accepted"
    })

    {:ok, _view, html} = live(conn, "/en/my-nutritionist")
    assert html =~ "09:00 EET"
  end

  test "connected without a published profile: still shows the nutritionist, never the directory",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()
    assign_nutritionist(client, professional)

    {:ok, _view, html} = live(conn, "/en/my-nutritionist")

    assert html =~ "Your nutritionist"
    assert html =~ (professional.name || professional.email)
    refute html =~ "Browse the full directory"
  end

  test "connected: the message thread is embedded on the hub — opening reads the nutritionist's messages, and the client can reply",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()
    professional = Repo.update!(Ecto.Changeset.change(professional, name: "Dr. Nutri"))
    assign_nutritionist(client, professional)

    {:ok, _} = Professionals.send_message(professional.id, client.id, professional.id, "Welcome!")
    assert Professionals.count_unread_messages_for(client.id) == 1

    {:ok, view, html} = live(conn, "/en/my-nutritionist")

    # The thread is embedded here (no standalone /messages page); opening the hub
    # shows the nutritionist's message and marks it read.
    assert html =~ "Welcome!"
    assert Professionals.count_unread_messages_for(client.id) == 0

    html =
      view
      |> form("form[phx-submit='send_message']", %{body: "Thanks, I have a question"})
      |> render_submit()

    assert html =~ "Thanks, I have a question"
    assert [_welcome, reply] = Professionals.list_messages(professional.id, client.id)
    assert reply.sender_user_id == client.id
  end

  test "connected: offers the Android app beside the thread; unconnected does not",
       %{conn: conn, user: client} do
    {:ok, _view, html} = live(conn, "/en/my-nutritionist")
    refute html =~ "android-app-card"

    assign_nutritionist(client, Mehungry.AccountsFixtures.user_fixture())
    {:ok, _view, html} = live(conn, "/en/my-nutritionist")

    assert html =~ "android-app-card"
    assert html =~ "play.google.com/store/apps/details?id=com.mehungry.app"
    assert html =~ "utm_medium%3Dclient_hub"
    # The Android-only strip ships hidden in the logged-in layout (the hook shows it).
    assert html =~ ~s(id="android-app-banner")
    assert html =~ "utm_medium%3Dmobile_strip"
  end

  test "connected: health-data consent is asked, recorded, and can be withdrawn here",
       %{conn: conn, user: client} do
    assign_nutritionist(client, Mehungry.AccountsFixtures.user_fixture())

    {:ok, view, html} = live(conn, "/en/my-nutritionist")
    assert html =~ "Your consent for health data"
    refute Professionals.clinical_consent_granted?(client.id)

    html = render_click(view, "grant_clinical_consent")
    assert html =~ "You agreed to share health data"
    refute html =~ "Your consent for health data"
    assert Professionals.clinical_consent_granted?(client.id)

    html = render_click(view, "withdraw_clinical_consent")
    assert html =~ "Your consent for health data"
    refute Professionals.clinical_consent_granted?(client.id)
  end

  test "a confirmed appointment shows its video link until it is over",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()
    assign_nutritionist(client, professional)
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    appt = fn attrs ->
      Repo.insert!(
        struct(
          %Professionals.Appointment{
            professional_id: professional.id,
            client_id: client.id,
            title: "Consultation",
            status: "accepted"
          },
          attrs
        )
      )
    end

    appt.(%{
      scheduled_at: NaiveDateTime.add(now, 86_400),
      ends_at: NaiveDateTime.add(now, 90_000),
      meeting_url: "https://meet.example.com/upcoming"
    })

    appt.(%{
      scheduled_at: NaiveDateTime.add(now, -172_800),
      ends_at: NaiveDateTime.add(now, -169_200),
      meeting_url: "https://meet.example.com/past"
    })

    appt.(%{
      scheduled_at: NaiveDateTime.add(now, 172_800),
      ends_at: NaiveDateTime.add(now, 176_400),
      meeting_url: "https://meet.example.com/still-requested",
      status: "requested"
    })

    {:ok, _view, html} = live(conn, "/en/my-nutritionist")

    assert html =~ "Join video call"
    assert html =~ "https://meet.example.com/upcoming"
    refute html =~ "https://meet.example.com/past"
    refute html =~ "https://meet.example.com/still-requested"
  end

  test "the nutritionist's questionnaire is offered on the hub, with progress",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()
    assign_nutritionist(client, professional)

    # No questions anywhere → nothing to offer.
    {:ok, _view, html} = live(conn, "/en/my-nutritionist")
    refute html =~ "questionnaire-card"

    {:ok, _} =
      Mehungry.Onboarding.create_question(%{
        "scope" => "client_default",
        "prompt_en" => "Reason for visit",
        "question_type" => "value"
      })

    # Offered to a new client even though the nutritionist has no file for them yet.
    {:ok, _view, html} = live(conn, "/en/my-nutritionist")
    assert html =~ "questionnaire-card"
    assert html =~ "Fill in the questionnaire"
    assert html =~ "0 of 1 answered"
    assert html =~ "/nutritionist-onboarding/#{professional.id}"

    [question] = Mehungry.Onboarding.list_active_questions("client", professional.id)
    {:ok, record} = Professionals.ensure_client_record(professional.id, client)

    Mehungry.Onboarding.upsert_answers(
      "professional_client",
      record.id,
      %{to_string(question.id) => %{"value_text" => "Weight"}},
      [question]
    )

    {:ok, _view, html} = live(conn, "/en/my-nutritionist")
    assert html =~ "Review your answers"
    assert html =~ "1 of 1 answered"
  end

  test "unconnected: consent is not asked", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/en/my-nutritionist")
    refute html =~ "health-data-consent"
  end

  test "unconnected: no message thread is shown", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/en/my-nutritionist")
    refute html =~ "send_message"
  end

  test "connected client can disconnect from their nutritionist",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()
    assign_nutritionist(client, professional)

    {:ok, view, html} = live(conn, "/en/my-nutritionist")
    assert html =~ "Disconnect"

    html = render_click(view, "unlink_nutritionist")

    # The assignment is gone and the hub falls back to the unconnected empty state.
    refute Professionals.get_assignment_for_client(client.id)
    assert html =~ "not connected to a nutritionist yet"
  end
end
