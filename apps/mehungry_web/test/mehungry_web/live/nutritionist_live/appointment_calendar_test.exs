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

      assert Enum.any?(
               Professionals.list_pending_invitations_for_client(stranger.id),
               &(&1.professional_id == nutritionist.id)
             )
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
end
