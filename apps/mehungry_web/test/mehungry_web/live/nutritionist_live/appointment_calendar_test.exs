defmodule MehungryWeb.NutritionistLive.AppointmentCalendarTest do
  @moduledoc """
  Access-control regression tests for the nutritionist appointment calendar:
  a nutritionist must never be able to mutate another nutritionist's
  appointments by posting a crafted appointment id (IDOR).
  """
  use MehungryWeb.ConnCase

  import Ecto.Query
  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Repo, Subscriptions}

  setup %{conn: conn} do
    attacker = Mehungry.AccountsFixtures.user_fixture()
    victim = Mehungry.AccountsFixtures.user_fixture()
    client = Mehungry.AccountsFixtures.user_fixture()

    for n <- [attacker, victim] do
      {:ok, _} = Subscriptions.upsert_subscription(n.id, %{tier: "pro", status: "active"})
    end

    # An appointment owned by the victim nutritionist, currently requested.
    {:ok, appt} =
      Professionals.create_appointment(%{
        professional_id: victim.id,
        client_id: client.id,
        scheduled_at: ~N[2099-01-01 10:00:00],
        ends_at: ~N[2099-01-01 11:00:00],
        title: "Victim's consultation",
        status: "requested"
      })

    %{conn: log_in_user(conn, attacker), appt: appt, attacker: attacker}
  end

  test "cannot delete another nutritionist's appointment", %{conn: conn, appt: appt} do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments")

    render_click(view, "delete_appointment", %{"id" => to_string(appt.id)})

    assert Repo.get(Professionals.Appointment, appt.id)
    assert render(view) =~ "Appointment not found."
  end

  test "cannot accept another nutritionist's appointment", %{conn: conn, appt: appt} do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments")

    render_click(view, "accept_appointment", %{"appointment_id" => to_string(appt.id)})

    assert Repo.get(Professionals.Appointment, appt.id).status == "requested"
    assert render(view) =~ "Appointment not found."
  end

  test "cannot decline another nutritionist's appointment", %{conn: conn, appt: appt} do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments")

    render_click(view, "decline_appointment", %{"id" => to_string(appt.id)})

    assert Repo.get(Professionals.Appointment, appt.id).status == "requested"
  end

  test "cannot re-home another nutritionist's appointment via edit+save", %{
    conn: conn,
    appt: appt
  } do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments")

    # Edit is refused, so editing_appointment is never set and a subsequent save
    # cannot reassign the victim's appointment to the attacker.
    render_click(view, "edit_appointment", %{"id" => to_string(appt.id)})

    assert render(view) =~ "Appointment not found."
    assert Repo.get(Professionals.Appointment, appt.id).professional_id == appt.professional_id
  end

  test "junk appointment ids are rejected without crashing", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments")

    render_click(view, "delete_appointment", %{"id" => "not-a-number"})

    assert render(view) =~ "Appointment not found."
  end

  test "the day agenda is an always-visible pane; selecting a day updates it",
       %{conn: conn} do
    {:ok, view, html} = live(conn, "/nutritionist/appointments")

    # The console always shows the triage rail and the agenda — no modal needed.
    assert html =~ "Needs you"
    assert html =~ "06:00"

    html =
      render_click(view, "select_date", %{
        "date" => Date.to_iso8601(Date.add(Date.utc_today(), 3))
      })

    # Day modal shows an hourly agenda with its "+ New" affordance.
    assert html =~ "+ New"
    # The hour labels of the 06:00–22:00 agenda are rendered.
    assert html =~ "06:00"
    assert html =~ "22:00" or html =~ "21:00"
  end

  test "any nutritionist can connect Google Calendar", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/nutritionist/appointments")
    assert html =~ "Connect Google Calendar"

    conn = get(conn, "/nutritionist/google-calendar/connect")
    assert redirected_to(conn) =~ "/auth/google?"
    assert get_session(conn, "google_calendar_connect")
  end

  describe "Google Calendar sync pulled back to owner-only" do
    setup do
      previous = Application.get_env(:mehungry, :google_calendar_sync)
      Application.put_env(:mehungry, :google_calendar_sync, :owner_only)
      on_exit(fn -> Application.put_env(:mehungry, :google_calendar_sync, previous) end)
    end

    test "hides the Connect prompt from other nutritionists", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/nutritionist/appointments")
      refute html =~ "Connect Google Calendar"

      conn = get(conn, "/nutritionist/google-calendar/connect")
      assert redirected_to(conn) == "/nutritionist/appointments"
      refute get_session(conn, "google_calendar_connect")
    end

    test "shows the Connect prompt to the owner account" do
      owner =
        Mehungry.AccountsFixtures.user_fixture(%{
          email: Application.get_env(:mehungry, :admin_email)
        })

      {:ok, _} = Subscriptions.upsert_subscription(owner.id, %{tier: "pro", status: "active"})
      conn = log_in_user(Phoenix.ConnTest.build_conn(), owner)

      {:ok, _view, html} = live(conn, "/nutritionist/appointments")
      assert html =~ "Connect Google Calendar"

      conn = get(conn, "/nutritionist/google-calendar/connect")
      assert redirected_to(conn) =~ "/auth/google?"
      assert get_session(conn, "google_calendar_connect") == owner.id
    end
  end

  test "shows the connected state once a Google Calendar is linked", %{
    conn: conn,
    attacker: attacker
  } do
    {:ok, _} =
      Professionals.connect_google_calendar(attacker.id, %{
        "access_token" => "ya29.x",
        "refresh_token" => "1//r",
        "expires_in" => 3600,
        "scope" => "calendar"
      })

    {:ok, _view, html} = live(conn, "/nutritionist/appointments")
    assert html =~ "Google Calendar synced"
  end

  test "cannot manually create an appointment for a user who is not your client",
       %{conn: conn} do
    stranger = Mehungry.AccountsFixtures.user_fixture()
    {:ok, view, _html} = live(conn, "/nutritionist/appointments")

    before = Repo.aggregate(Professionals.Appointment, :count)

    render_submit(view, "save_appointment", %{
      "appointment" => %{
        "client_id" => to_string(stranger.id),
        "title" => "Sneaky",
        "date" => Date.to_iso8601(Date.add(Date.utc_today(), 3)),
        "start_hour" => "9",
        "start_minute" => "0",
        "end_hour" => "10",
        "end_minute" => "0"
      }
    })

    assert render(view) =~ "Select one of your own clients."
    assert Repo.aggregate(Professionals.Appointment, :count) == before
  end

  test "editing a requested appointment surfaces Accept, which transitions it", %{
    conn: conn,
    attacker: attacker
  } do
    client = Mehungry.AccountsFixtures.user_fixture()

    {:ok, pending} =
      Professionals.create_appointment(%{
        professional_id: attacker.id,
        client_id: client.id,
        scheduled_at: ~N[2099-04-01 10:00:00],
        ends_at: ~N[2099-04-01 11:00:00],
        title: "Pending one",
        status: "requested"
      })

    {:ok, view, _html} = live(conn, "/nutritionist/appointments")

    html = render_click(view, "edit_appointment", %{"id" => to_string(pending.id)})
    assert html =~ "This is a pending request."

    render_click(view, "accept_appointment", %{"appointment_id" => to_string(pending.id)})
    assert Repo.get(Professionals.Appointment, pending.id).status == "accepted"
  end

  test "accepting a paid booking whose payment isn't completed says why", %{
    conn: conn,
    attacker: attacker
  } do
    client = Mehungry.AccountsFixtures.user_fixture()

    {:ok, pending} =
      Professionals.create_appointment(%{
        professional_id: attacker.id,
        client_id: client.id,
        scheduled_at: ~N[2099-04-03 10:00:00],
        ends_at: ~N[2099-04-03 11:00:00],
        title: "Paid consult",
        status: "requested"
      })

    Repo.insert!(%Professionals.AppointmentPayment{
      appointment_id: pending.id,
      professional_id: attacker.id,
      client_id: client.id,
      stripe_checkout_session_id: "cs_test_unfinished",
      amount_cents: 5000,
      currency: "eur",
      platform_fee_cents: 250,
      status: "pending"
    })

    {:ok, view, _html} = live(conn, "/nutritionist/appointments")

    html = render_click(view, "accept_appointment", %{"appointment_id" => to_string(pending.id)})

    assert html =~ "completed payment for this booking yet"
    assert Repo.get(Professionals.Appointment, pending.id).status == "requested"
  end

  test "a client's cancellation shows under 'Needs you', live, until acknowledged", %{
    conn: conn,
    attacker: attacker
  } do
    client = Mehungry.AccountsFixtures.user_fixture()
    client = Repo.update!(Ecto.Changeset.change(client, name: "Cancelling Client"))

    {:ok, appt} =
      Professionals.create_appointment(%{
        professional_id: attacker.id,
        client_id: client.id,
        scheduled_at: ~N[2099-04-04 10:00:00],
        ends_at: ~N[2099-04-04 11:00:00],
        title: "Check-in",
        status: "accepted"
      })

    {:ok, view, html} = live(conn, "/nutritionist/appointments")
    refute html =~ "Cancelled by client"

    {:ok, _} = Professionals.cancel_appointment(appt)

    html = render(view)
    assert html =~ "Cancelled by client"
    assert html =~ "Cancelling Client"
    assert html =~ "A client cancelled an appointment"

    view |> element("#client-cancellations button") |> render_click()
    refute render(view) =~ "Cancelled by client"

    {:ok, _view, html} = live(conn, "/nutritionist/appointments")
    refute html =~ "Cancelled by client"
  end

  test "cancelling with no payment tells the client, without promising a refund", %{
    conn: conn,
    attacker: attacker
  } do
    client = Mehungry.AccountsFixtures.user_fixture()

    {:ok, appt} =
      Professionals.create_appointment(%{
        professional_id: attacker.id,
        client_id: client.id,
        scheduled_at: ~N[2099-04-02 10:00:00],
        ends_at: ~N[2099-04-02 11:00:00],
        title: "Free intro",
        status: "accepted"
      })

    {:ok, view, _html} = live(conn, "/nutritionist/appointments")

    html = render_click(view, "cancel_appointment_professional", %{"id" => to_string(appt.id)})

    assert html =~ "the client has been notified"
    refute html =~ "refunded"
    assert Repo.get(Professionals.Appointment, appt.id).status == "cancelled"
  end

  describe "an appointment booked by someone who is not a client yet" do
    setup %{attacker: nutritionist} do
      booker = Mehungry.AccountsFixtures.user_fixture()
      booker = Repo.update!(Ecto.Changeset.change(booker, name: "Booker Person"))

      {:ok, appt} =
        Professionals.create_appointment(%{
          professional_id: nutritionist.id,
          client_id: booker.id,
          scheduled_at: ~N[2099-03-01 10:00:00],
          ends_at: ~N[2099-03-01 11:00:00],
          title: "Intro call",
          status: "accepted"
        })

      %{nutritionist: nutritionist, booker: booker, booked: appt}
    end

    test "the appointment offers 'Invite as client', which invites and then shows it as pending",
         %{conn: conn, nutritionist: nutritionist, booker: booker, booked: appt} do
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")

      html = render_click(view, "edit_appointment", %{"id" => to_string(appt.id)})
      assert html =~ "Booker Person"
      assert html =~ "not yet your client"
      # No clinical record for a non-client, and no file to open.
      refute html =~ "Log measurement"
      refute html =~ "Open client file"

      html =
        view
        |> element("button[phx-click=invite_booker][phx-value-id='#{appt.id}']")
        |> render_click()

      assert html =~ "Invitation sent"
      assert html =~ "waiting for them to accept"
      refute has_element?(view, "button[phx-click=invite_booker]")

      assert [inv] = Professionals.list_sent_invitations(nutritionist.id)
      assert inv.client_id == booker.id
      # The plain "Invite as client" does not send the questionnaire.
      assert inv.questionnaire_requested_at == nil
      assert inv.status == "pending"
    end

    test "a crafted log_measurement for a non-client is refused and creates no record",
         %{conn: conn, nutritionist: nutritionist, booker: booker, booked: appt} do
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")

      html = render_click(view, "log_measurement", %{"id" => to_string(appt.id)})

      refute html =~ "measurement-modal"
      assert Professionals.get_client_record_by_user(nutritionist.id, booker.id) == nil
    end

    test "moving the appointment keeps the person who booked it",
         %{conn: conn, booker: booker, booked: appt} do
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")
      render_click(view, "edit_appointment", %{"id" => to_string(appt.id)})

      html =
        view
        |> form("#appointment-form",
          appointment: %{date: "2099-03-02", start_hour: "12", end_hour: "13"}
        )
        |> render_submit()

      assert html =~ "Appointment saved"
      moved = Repo.get(Professionals.Appointment, appt.id)
      assert moved.client_id == booker.id
      assert NaiveDateTime.to_date(moved.scheduled_at) == ~D[2099-03-02]
    end

    test "once they are a client, the appointment offers the file and measurements instead",
         %{conn: conn, nutritionist: nutritionist, booker: booker, booked: appt} do
      Repo.insert!(%Professionals.TutorClientAssignment{
        professional_id: nutritionist.id,
        client_id: booker.id
      })

      # Measurements are offered once the meeting's day has come, so this one
      # took place already.
      appt =
        Repo.update!(
          Ecto.Changeset.change(appt,
            scheduled_at: ~N[2026-02-01 10:00:00],
            ends_at: ~N[2026-02-01 11:00:00]
          )
        )

      {:ok, view, _html} = live(conn, "/nutritionist/appointments")
      html = render_click(view, "edit_appointment", %{"id" => to_string(appt.id)})

      refute html =~ "not yet your client"
      assert html =~ "Log measurement"
      assert html =~ "/nutritionist/clients/#{booker.id}"
    end

    test "a request the client moved to a new time is tagged (C-5)",
         %{conn: conn, nutritionist: nutritionist} do
      client = Mehungry.AccountsFixtures.user_fixture()

      request = fn at, moved_at ->
        Repo.insert!(%Professionals.Appointment{
          professional_id: nutritionist.id,
          client_id: client.id,
          scheduled_at: at,
          ends_at: NaiveDateTime.add(at, 3600),
          title: "Request",
          status: "requested",
          client_rescheduled_at: moved_at
        })
      end

      request.(~N[2099-05-02 10:00:00], nil)
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")
      refute has_element?(view, "[data-role=moved-by-client]")

      request.(~N[2099-05-03 10:00:00], ~N[2026-12-01 09:00:00])
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")
      assert has_element?(view, "[data-role=moved-by-client]", "Moved by the client")
    end

    test "the request card shows the time on the practice's clock, converted once",
         %{conn: conn, nutritionist: nutritionist} do
      {:ok, _profile} =
        Professionals.create_professional_profile(%{
          user_id: nutritionist.id,
          specialization: "Dietitian",
          display_name: "Maria Athens",
          timezone: "Europe/Athens"
        })

      client = Mehungry.AccountsFixtures.user_fixture()

      Repo.insert!(%Professionals.Appointment{
        professional_id: nutritionist.id,
        client_id: client.id,
        scheduled_at: ~N[2099-01-15 10:00:00],
        ends_at: ~N[2099-01-15 11:00:00],
        title: "Request",
        status: "requested"
      })

      {:ok, _view, html} = live(conn, "/nutritionist/appointments")
      # 10:00 UTC is 12:00 in Athens in winter — not 14:00.
      assert html =~ "12:00 EET"
      refute html =~ "14:00 EET"
    end

    test "a pending request from a non-client is tagged in the requests panel",
         %{conn: conn, nutritionist: nutritionist} do
      stranger = Mehungry.AccountsFixtures.user_fixture()

      {:ok, _} =
        Professionals.create_appointment(%{
          professional_id: nutritionist.id,
          client_id: stranger.id,
          scheduled_at: ~N[2099-05-01 10:00:00],
          ends_at: ~N[2099-05-01 11:00:00],
          title: "New request",
          status: "requested"
        })

      {:ok, _view, html} = live(conn, "/nutritionist/appointments")
      assert html =~ "Not yet your client"
    end

    test "'Accept & invite as client' accepts the request and invites the booker in one click",
         %{conn: conn, nutritionist: nutritionist} do
      stranger = Mehungry.AccountsFixtures.user_fixture()

      {:ok, _} =
        Mehungry.Onboarding.create_question(%{
          scope: "client",
          professional_id: nutritionist.id,
          prompt_en: "Any food allergies?",
          question_type: "value",
          value_kind: "text",
          active: true
        })

      {:ok, request} =
        Professionals.create_appointment(%{
          professional_id: nutritionist.id,
          client_id: stranger.id,
          scheduled_at: ~N[2099-05-01 10:00:00],
          ends_at: ~N[2099-05-01 11:00:00],
          title: "New request",
          status: "requested"
        })

      {:ok, view, html} = live(conn, "/nutritionist/appointments")
      assert html =~ "Accept &amp; invite as client"
      assert html =~ "Accept only"

      html =
        view
        |> form(~s|form[phx-submit="accept_appointment"]|)
        |> render_submit(%{"invite" => "true"})

      assert html =~ "invitation sent"
      assert Repo.get!(Professionals.Appointment, request.id).status == "accepted"

      # The questionnaire this path promises goes with the invitation (D-6).
      assert [%{professional_id: pro_id, questionnaire_requested_at: %DateTime{}}] =
               Professionals.list_pending_invitations_for_client(stranger.id)

      assert pro_id == nutritionist.id
    end

    test "'Accept only' accepts without inviting", %{conn: conn, nutritionist: nutritionist} do
      stranger = Mehungry.AccountsFixtures.user_fixture()

      {:ok, request} =
        Professionals.create_appointment(%{
          professional_id: nutritionist.id,
          client_id: stranger.id,
          scheduled_at: ~N[2099-05-01 10:00:00],
          ends_at: ~N[2099-05-01 11:00:00],
          title: "New request",
          status: "requested"
        })

      {:ok, view, _html} = live(conn, "/nutritionist/appointments")

      view
      |> form(~s|form[phx-submit="accept_appointment"]|)
      |> render_submit()

      assert Repo.get!(Professionals.Appointment, request.id).status == "accepted"
      assert Professionals.list_pending_invitations_for_client(stranger.id) == []
    end
  end

  describe "log measurement" do
    setup %{attacker: attacker} do
      client = Mehungry.AccountsFixtures.user_fixture()

      # Measurements go on a client file, so the person must be a client.
      Repo.insert!(%Professionals.TutorClientAssignment{
        professional_id: attacker.id,
        client_id: client.id
      })

      {:ok, appt} =
        Professionals.create_appointment(%{
          professional_id: attacker.id,
          client_id: client.id,
          # A meeting that has happened: measurements can't be logged ahead.
          scheduled_at: ~N[2026-02-01 10:00:00],
          ends_at: ~N[2026-02-01 11:00:00],
          title: "My consultation",
          status: "accepted"
        })

      %{own_appt: appt, measured_client: client}
    end

    test "logs a measurement linked to the appointment, auto-filling BMI/BMR", %{
      conn: conn,
      attacker: attacker,
      own_appt: appt,
      measured_client: client
    } do
      # Pre-create the client file + an intake so BMI/BMR can be derived.
      {:ok, record} = Professionals.ensure_client_record(attacker.id, client)

      {:ok, _intake} =
        Professionals.create_intake(%{
          "professional_client_id" => record.id,
          "assessed_on" => "2026-01-01",
          "height_m" => "1.70",
          "sex" => "female",
          "age" => "34"
        })

      {:ok, view, _html} = live(conn, "/nutritionist/appointments")

      html = render_click(view, "edit_appointment", %{"id" => to_string(appt.id)})
      assert html =~ "Log measurement"

      render_click(view, "log_measurement", %{"id" => to_string(appt.id)})

      render_submit(view, "save_measurement", %{
        "consultation_note" => %{
          "visit_date" => "2026-02-01",
          "weight_kg" => "72",
          "body_fat_percentage" => "28"
        }
      })

      note =
        Professionals.ConsultationNote
        |> Repo.get_by(appointment_id: appt.id)

      assert note
      assert note.professional_client_id == record.id
      assert note.weight_kg == 72.0
      assert note.body_fat_percentage == 28.0
      assert note.bmi == 24.9
      assert note.bmr_kcal == 1452
    end

    test "a future appointment offers no Log measurement and refuses the event", %{
      conn: conn,
      attacker: attacker,
      measured_client: client
    } do
      {:ok, future} =
        Professionals.create_appointment(%{
          professional_id: attacker.id,
          client_id: client.id,
          scheduled_at: ~N[2099-02-01 10:00:00],
          ends_at: ~N[2099-02-01 11:00:00],
          title: "Next month",
          status: "accepted"
        })

      {:ok, view, _html} = live(conn, "/nutritionist/appointments")

      html = render_click(view, "edit_appointment", %{"id" => to_string(future.id)})
      refute html =~ "Log measurement"

      html = render_click(view, "log_measurement", %{"id" => to_string(future.id)})
      assert html =~ "once the appointment day has come"
      refute Repo.get_by(Professionals.ConsultationNote, appointment_id: future.id)
    end

    test "hides Log measurement for an external-client appointment", %{
      conn: conn,
      attacker: attacker
    } do
      {:ok, external} =
        Professionals.create_appointment(%{
          professional_id: attacker.id,
          external_client_name: "Walk-in",
          scheduled_at: ~N[2099-03-01 10:00:00],
          ends_at: ~N[2099-03-01 11:00:00],
          title: "External",
          status: "accepted"
        })

      {:ok, view, _html} = live(conn, "/nutritionist/appointments")
      html = render_click(view, "edit_appointment", %{"id" => to_string(external.id)})

      refute html =~ "Log measurement"
    end
  end

  describe "non-UTC professional (Europe/Athens)" do
    setup %{conn: conn} do
      tz = "Europe/Athens"
      pro = Mehungry.AccountsFixtures.user_fixture()
      {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})

      {:ok, _profile} =
        Professionals.create_professional_profile(%{
          user_id: pro.id,
          specialization: "Dietitian",
          display_name: "Maria Athens",
          timezone: tz
        })

      %{conn: log_in_user(conn, pro), pro: pro, tz: tz}
    end

    test "renders a stored-UTC appointment in the professional's local time", %{
      conn: conn,
      pro: pro,
      tz: tz
    } do
      client = Mehungry.AccountsFixtures.user_fixture()
      local_date = %{Mehungry.Time.local_today(tz) | day: 15}
      utc_sched = Mehungry.Time.to_utc(NaiveDateTime.new!(local_date, ~T[09:30:00]), tz)

      {:ok, _appt} =
        Professionals.create_appointment(%{
          professional_id: pro.id,
          client_id: client.id,
          scheduled_at: utc_sched,
          ends_at: Mehungry.Time.to_utc(NaiveDateTime.new!(local_date, ~T[10:30:00]), tz),
          title: "Athens consult",
          status: "accepted"
        })

      # Stored value really is offset from the 09:30 the professional sees.
      refute NaiveDateTime.to_time(utc_sched) == ~T[09:30:00]

      {:ok, view, _html} = live(conn, "/nutritionist/appointments")
      html = render_click(view, "select_date", %{"date" => Date.to_iso8601(local_date)})

      # 09:30 is not an hourly gridline label, so it can only come from the block.
      assert html =~ "09:30"
      assert html =~ "Athens consult"
    end

    test "manual create converts the entered local time to stored UTC", %{
      conn: conn,
      tz: tz
    } do
      local_date = %{Mehungry.Time.local_today(tz) | day: 16}
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")

      render_submit(view, "save_appointment", %{
        "appointment" => %{
          "external_client_name" => "Walk-in",
          "title" => "Local 14:00 booking",
          "date" => Date.to_iso8601(local_date),
          "start_hour" => "14",
          "start_minute" => "0",
          "end_hour" => "15",
          "end_minute" => "0"
        }
      })

      appt = Repo.get_by(Professionals.Appointment, title: "Local 14:00 booking")
      assert appt

      assert appt.scheduled_at ==
               Mehungry.Time.to_utc(NaiveDateTime.new!(local_date, ~T[14:00:00]), tz)

      assert appt.ends_at ==
               Mehungry.Time.to_utc(NaiveDateTime.new!(local_date, ~T[15:00:00]), tz)
    end
  end

  describe "P1-12 wording" do
    test "an unpaid appointment offers 'Cancel appointment', not a refund", %{
      conn: conn,
      attacker: nutritionist
    } do
      client = Mehungry.AccountsFixtures.user_fixture()

      {:ok, appt} =
        Professionals.create_appointment(%{
          professional_id: nutritionist.id,
          client_id: client.id,
          scheduled_at: ~N[2099-07-01 10:00:00],
          ends_at: ~N[2099-07-01 11:00:00],
          title: "Unpaid consult",
          status: "accepted"
        })

      {:ok, view, _html} = live(conn, "/nutritionist/appointments")
      html = render_click(view, "edit_appointment", %{"id" => to_string(appt.id)})

      assert html =~ "Cancel appointment"
      refute html =~ "Cancel &amp; refund"
    end

    test "cancelling a paid session warns that the platform fee is not returned", %{
      conn: conn,
      attacker: nutritionist
    } do
      client = Mehungry.AccountsFixtures.user_fixture()

      {:ok, appt} =
        Professionals.create_appointment(%{
          professional_id: nutritionist.id,
          client_id: client.id,
          scheduled_at: ~N[2099-07-02 10:00:00],
          ends_at: ~N[2099-07-02 11:00:00],
          title: "Paid consult",
          status: "accepted"
        })

      {:ok, _} =
        Professionals.create_appointment_payment(%{
          appointment_id: appt.id,
          amount_cents: 5000,
          currency: "eur",
          platform_fee_cents: 300,
          status: "paid",
          stripe_payment_intent_id: "pi_fee_warning"
        })

      {:ok, view, _html} = live(conn, "/nutritionist/appointments")
      html = render_click(view, "edit_appointment", %{"id" => to_string(appt.id)})

      assert html =~ "Cancel &amp; refund"
      assert html =~ "The €3.00 platform fee is not returned to you."
      # No stored rule on this booking → the platform rule (D-12).
      assert html =~ "Client cancellation rule on this booking: 24h / 4h"
    end

    test "an unpaid session shows no client cancellation rule (D-12)", %{
      conn: conn,
      attacker: nutritionist
    } do
      client = Mehungry.AccountsFixtures.user_fixture()

      {:ok, appt} =
        Professionals.create_appointment(%{
          professional_id: nutritionist.id,
          client_id: client.id,
          scheduled_at: ~N[2099-07-03 10:00:00],
          ends_at: ~N[2099-07-03 11:00:00],
          title: "Free consult",
          status: "accepted"
        })

      {:ok, view, _html} = live(conn, "/nutritionist/appointments")
      render_click(view, "edit_appointment", %{"id" => to_string(appt.id)})

      refute has_element?(view, "#session-cancellation-rule")
    end

    test "a request is labelled with the person's name, not their email", %{
      conn: conn,
      attacker: nutritionist
    } do
      booker = Mehungry.AccountsFixtures.user_fixture()
      booker = Repo.update!(Ecto.Changeset.change(booker, name: "Nadia Named"))

      {:ok, _} =
        Professionals.create_appointment(%{
          professional_id: nutritionist.id,
          client_id: booker.id,
          scheduled_at: ~N[2099-07-02 10:00:00],
          ends_at: ~N[2099-07-02 11:00:00],
          title: "Intro",
          status: "requested"
        })

      {:ok, _view, html} = live(conn, "/nutritionist/appointments")
      assert html =~ "Nadia Named"
      refute html =~ booker.email
    end
  end

  describe "a session the nutritionist books (5-A)" do
    test "moving From moves Until, keeping the length", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")
      render_click(view, "new_appointment", %{})

      view
      |> form("#appointment-form", appointment: %{start_hour: "17", start_minute: "30"})
      |> render_change(%{"_target" => ["appointment", "start_hour"]})

      # The default one-hour session keeps its length: 17:30–18:30.
      assert has_element?(view, ~s|#appointment_end_hour option[value="18"][selected]|)

      assert has_element?(
               view,
               ~s|select[name="appointment[end_minute]"] option[value="30"][selected]|
             )
    end

    test "a session ending before it starts is refused with a message",
         %{conn: conn, attacker: pro} do
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")
      render_click(view, "new_appointment", %{})

      html =
        view
        |> form("#appointment-form",
          appointment: %{
            external_client_name: "Walk-in",
            title: "Session",
            date: "2099-03-02",
            start_hour: "17",
            start_minute: "30",
            end_hour: "10",
            end_minute: "0"
          }
        )
        |> render_submit()

      assert html =~ "The session must end after it starts."

      refute Repo.exists?(
               from(a in Professionals.Appointment, where: a.professional_id == ^pro.id)
             )
    end

    test "it is saved as confirmed", %{conn: conn, attacker: pro} do
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")
      render_click(view, "new_appointment", %{})

      view
      |> form("#appointment-form",
        appointment: %{
          external_client_name: "Walk-in",
          title: "Session",
          date: "2099-03-02",
          start_hour: "10",
          end_hour: "11"
        }
      )
      |> render_submit()

      assert [%{status: "accepted"}] =
               Repo.all(from(a in Professionals.Appointment, where: a.professional_id == ^pro.id))
    end
  end

  describe "no-show (outside review C-1)" do
    defp own_appt(attacker, attrs) do
      at = Map.get(attrs, :scheduled_at, NaiveDateTime.add(NaiveDateTime.utc_now(), -7200))
      at = NaiveDateTime.truncate(at, :second)

      {:ok, appt} =
        Professionals.create_appointment(
          Map.merge(
            %{
              professional_id: attacker.id,
              external_client_name: "Walk-in Client",
              scheduled_at: at,
              ends_at: NaiveDateTime.add(at, 3600),
              title: "Follow-up",
              status: "accepted"
            },
            Map.put(attrs, :scheduled_at, at)
          )
        )

      appt
    end

    defp card_paid(appt) do
      {:ok, payment} =
        Professionals.create_appointment_payment(%{
          appointment_id: appt.id,
          professional_id: appt.professional_id,
          client_id: appt.client_id,
          amount_cents: 5000,
          platform_fee_cents: 250,
          currency: "eur",
          status: "paid",
          stripe_payment_intent_id: "pi_no_show_#{appt.id}"
        })

      payment
    end

    defp status_of(appt), do: Repo.get(Professionals.Appointment, appt.id).status

    test "cannot mark or undo another nutritionist's appointment", %{conn: conn, appt: appt} do
      past =
        Repo.update!(
          Ecto.Changeset.change(appt,
            status: "accepted",
            scheduled_at: ~N[2020-01-01 10:00:00],
            ends_at: ~N[2020-01-01 11:00:00]
          )
        )

      {:ok, view, _html} = live(conn, "/nutritionist/appointments")

      render_click(view, "mark_no_show", %{"id" => to_string(past.id)})
      assert status_of(past) == "accepted"
      assert render(view) =~ "Appointment not found."

      Repo.update!(Ecto.Changeset.change(past, status: "no_show"))
      render_click(view, "undo_no_show", %{"id" => to_string(past.id)})
      assert status_of(past) == "no_show"
      assert render(view) =~ "Appointment not found."
    end

    test "a started, confirmed session can be marked from its dialog", %{
      conn: conn,
      attacker: me
    } do
      appt = own_appt(me, %{})
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")

      render_click(view, "edit_appointment", %{"id" => to_string(appt.id)})
      assert has_element?(view, "#mark-no-show", "No-show")
      refute has_element?(view, "#no-show-strip")

      html = view |> element("#mark-no-show") |> render_click()
      assert status_of(appt) == "no_show"
      assert html =~ "Marked as a no-show."
      refute html =~ "The card payment is not refunded."
    end

    test "a card-paid session says the payment is not refunded", %{conn: conn, attacker: me} do
      client = Mehungry.AccountsFixtures.user_fixture()
      appt = own_appt(me, %{client_id: client.id, external_client_name: nil})
      payment = card_paid(appt)
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")

      html = render_click(view, "edit_appointment", %{"id" => to_string(appt.id)})
      assert html =~ "card payment is not refunded"

      html = view |> element("#mark-no-show") |> render_click()
      assert html =~ "Marked as a no-show. The card payment is not refunded."
      assert Repo.get(Professionals.AppointmentPayment, payment.id).status == "paid"
    end

    test "a session that has not started, or is only requested, is refused", %{
      conn: conn,
      attacker: me
    } do
      future = own_appt(me, %{scheduled_at: ~N[2099-03-01 10:00:00]})
      requested = own_appt(me, %{status: "requested"})
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")

      render_click(view, "edit_appointment", %{"id" => to_string(future.id)})
      refute has_element?(view, "#mark-no-show")

      for appt <- [future, requested] do
        html = render_click(view, "mark_no_show", %{"id" => to_string(appt.id)})
        assert html =~ "Only a confirmed session that has already started"
        assert status_of(appt) == appt.status
      end
    end

    test "a no-show can be undone, and deleted when no card payment is on it", %{
      conn: conn,
      attacker: me
    } do
      appt = own_appt(me, %{status: "no_show"})
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")

      html = render_click(view, "edit_appointment", %{"id" => to_string(appt.id)})
      assert has_element?(view, "#no-show-strip", "Marked as a no-show.")
      refute html =~ "The card payment was not refunded."
      assert has_element?(view, "[phx-click=delete_appointment]")

      html = view |> element("#undo-no-show") |> render_click()
      assert html =~ "The session is confirmed again."
      assert status_of(appt) == "accepted"

      html = render_click(view, "undo_no_show", %{"id" => to_string(appt.id)})
      assert html =~ "This session is not marked as a no-show."

      Repo.update!(
        Ecto.Changeset.change(Repo.get(Professionals.Appointment, appt.id), status: "no_show")
      )

      render_click(view, "delete_appointment", %{"id" => to_string(appt.id)})
      refute Repo.get(Professionals.Appointment, appt.id)
    end

    test "a no-show is not undone onto a time another session has taken", %{
      conn: conn,
      attacker: me
    } do
      appt = own_appt(me, %{status: "no_show"})
      _other = own_appt(me, %{scheduled_at: appt.scheduled_at})
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")

      html = render_click(view, "undo_no_show", %{"id" => to_string(appt.id)})
      assert html =~ "Another session now has this time"
      assert status_of(appt) == "no_show"
    end

    test "a no-show with a kept card payment cannot be deleted", %{conn: conn, attacker: me} do
      client = Mehungry.AccountsFixtures.user_fixture()
      appt = own_appt(me, %{client_id: client.id, external_client_name: nil, status: "no_show"})
      payment = card_paid(appt)
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")

      html = render_click(view, "edit_appointment", %{"id" => to_string(appt.id)})
      assert html =~ "The card payment was not refunded."
      assert has_element?(view, "#undo-no-show")
      refute has_element?(view, "[phx-click=delete_appointment]")

      html = render_click(view, "delete_appointment", %{"id" => to_string(appt.id)})
      assert html =~ "with a card payment can&#39;t be deleted"
      assert Repo.get(Professionals.Appointment, appt.id)
      assert Repo.get(Professionals.AppointmentPayment, payment.id)
    end

    test "a no-show still carrying a practice payment says so", %{conn: conn, attacker: me} do
      appt = own_appt(me, %{})

      {:ok, _} =
        Professionals.PracticePayments.record(me.id, appt.id, %{
          "amount" => "40",
          "method" => "cash"
        })

      {:ok, _} = Professionals.mark_no_show(Repo.get(Professionals.Appointment, appt.id))
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")

      render_click(view, "edit_appointment", %{"id" => to_string(appt.id)})

      assert has_element?(
               view,
               "#no-show-strip",
               "A payment recorded at the practice is still on this session."
             )

      refute has_element?(view, "#practice-payment")
    end

    test "the buttons are written in Greek", %{conn: conn, attacker: me} do
      started = own_appt(me, %{})
      missed = own_appt(me, %{status: "no_show", scheduled_at: ~N[2020-02-02 10:00:00]})

      {:ok, view, _html} =
        conn |> Plug.Conn.put_session("locale", "el") |> live("/nutritionist/appointments")

      render_click(view, "edit_appointment", %{"id" => to_string(started.id)})
      assert has_element?(view, "#mark-no-show", "Μη εμφάνιση")

      render_click(view, "edit_appointment", %{"id" => to_string(missed.id)})
      assert has_element?(view, "#undo-no-show", "Αναίρεση μη εμφάνισης")
      assert has_element?(view, "#no-show-strip", "Σημειώθηκε ως μη εμφάνιση.")
    end
  end
end
