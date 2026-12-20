defmodule MehungryWeb.NutritionistLive.ClientDetailTest do
  @moduledoc """
  Smoke tests for the client "User Overview": showing the client's dietary-history
  visits as an accordion and recording a new visit.
  """
  use MehungryWeb.ConnCase
  use Oban.Testing, repo: Mehungry.Repo

  import Phoenix.LiveViewTest
  import Mehungry.FoodFixtures

  alias Mehungry.{History, MealBlueprints, Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{Appointment, TutorClientAssignment}

  setup %{conn: conn} do
    nutritionist = Mehungry.AccountsFixtures.user_fixture()

    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    client_user = Mehungry.AccountsFixtures.user_fixture()
    client_user = Repo.update!(Ecto.Changeset.change(client_user, name: "Platform Client"))

    Repo.insert!(%TutorClientAssignment{
      professional_id: nutritionist.id,
      client_id: client_user.id
    })

    %{
      conn: log_in_user(conn, nutritionist),
      nutritionist: nutritionist,
      client_user: client_user
    }
  end

  test "the summary strip survives a newest visit with no date", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, _note} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_number: 1,
        modality: "phone",
        body: "No date recorded for this visit"
      })

    {:ok, _view, html} = live(conn, "/nutritionist/clients/#{client_user.id}")
    assert html =~ "Last visit"
  end

  test "the latest visit is on the overview; all visits on the Record tab (6-H)", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, _note} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_number: 1,
        visit_date: ~D[2026-01-15],
        modality: "phone",
        body: "Detailed private notes here"
      })

    {:ok, view, html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    assert has_element?(view, "#latest-visit", "Visit 1")
    refute has_element?(view, "#visits")
    assert html =~ "Phone"
    assert html =~ "Detailed private notes here"

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=record")
    assert has_element?(view, "#visits", "Visit 1")
  end

  test "recording a new visit lazily creates a client record and the note", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    assert Professionals.get_client_record_by_user(nutritionist.id, client_user.id) == nil

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    view |> element("button", "New visit") |> render_click()

    html =
      view
      |> form("#new-visit-modal form",
        consultation_note: %{
          visit_number: "1",
          visit_date: "2026-02-01",
          modality: "online",
          body: "First online consult",
          glutes_cm: "96.0",
          arm_cm: "28,5",
          thigh_cm: "55",
          calf_cm: "36.5"
        }
      )
      |> render_submit()

    assert html =~ "Visit recorded."
    assert html =~ "First online consult"

    record = Professionals.get_client_record_by_user(nutritionist.id, client_user.id)
    assert record
    assert [note] = Professionals.list_consultation_notes(record.id)
    assert note.body == "First online consult"
    assert note.modality == "online"
    # Hip (stored as glutes_cm) and the standard sites; a decimal comma is fine.
    assert note.glutes_cm == 96.0
    assert note.arm_cm == 28.5
    assert note.thigh_cm == 55.0
    assert note.calf_cm == 36.5
  end

  test "'Edit details' lazily creates the record and saves the PII fields", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    assert Professionals.get_client_record_by_user(nutritionist.id, client_user.id) == nil

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    view |> element("#edit-client-details") |> render_click()

    record = Professionals.get_client_record_by_user(nutritionist.id, client_user.id)
    assert record
    assert record.user_id == client_user.id

    html =
      view
      |> form("#client-details-form",
        client: %{full_name: "Edited Name", phone: "555-1234", date_of_birth: "1982-05-20"}
      )
      |> render_submit()

    assert html =~ "Client saved."

    updated = Professionals.get_client_record!(nutritionist.id, record.id)
    assert updated.full_name == "Edited Name"
    assert updated.phone == "555-1234"
    assert updated.date_of_birth == ~D[1982-05-20]
    # The required association is untouched by a details edit.
    assert updated.user_id == client_user.id
  end

  test "editing a visit updates its measurements and the page reflects them", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, note} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_number: 1,
        visit_date: ~D[2026-02-01],
        modality: "phone",
        weight_kg: 90.0,
        body: "Original note"
      })

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    html = render_click(view, "edit_visit", %{"id" => to_string(note.id)})
    assert html =~ "Edit visit"

    html =
      view
      |> form("#new-visit-modal form",
        consultation_note: %{weight_kg: "88.5", body: "Corrected note", modality: "online"}
      )
      |> render_submit()

    assert html =~ "Visit updated."
    assert html =~ "Corrected note"
    refute html =~ "Original note"

    assert [saved] = Professionals.list_consultation_notes(record.id)
    assert saved.id == note.id
    assert saved.weight_kg == 88.5
    assert saved.modality == "online"
  end

  test "deleting a visit removes it and refreshes the page", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, note} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_number: 1,
        visit_date: ~D[2026-02-01],
        body: "To be removed"
      })

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    html = render_click(view, "delete_visit", %{"id" => to_string(note.id)})

    assert html =~ "Visit deleted."
    refute html =~ "To be removed"
    assert Professionals.list_consultation_notes(record.id) == []
  end

  test "validate_intake recomputes BMI/BMR/TDEE on a source change, respects an override", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, _record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=record")
    view |> element("button", "Add dietary history") |> render_click()

    sources = %{
      "height_m" => "1.70",
      "weight_kg" => "72",
      "sex" => "female",
      "age" => "34",
      "activity_level" => "moderate"
    }

    # A *source* edit → outputs recompute and show in the form.
    html =
      render_hook(view, "validate_intake", %{
        "_target" => ["intake", "weight_kg"],
        "intake" => sources
      })

    assert html =~ ~s(value="24.9")
    assert html =~ ~s(value="1452")
    assert html =~ ~s(value="#{round(1452 * 1.55)}")

    # An *output* edit (BMR typed) → the typed value is kept, not overwritten.
    html =
      render_hook(view, "validate_intake", %{
        "_target" => ["intake", "bmr_kcal"],
        "intake" => Map.put(sources, "bmr_kcal", "1600")
      })

    assert html =~ ~s(value="1600")
    refute html =~ ~s(value="1452")
  end

  test "assigns conditions from the record tab (lazy record), links to notes, and removes", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, ibs} = Mehungry.Health.create_condition(%{name: "IBS"})
    {:ok, gout} = Mehungry.Health.create_condition(%{name: "Gout"})

    assert Professionals.get_client_record_by_user(nutritionist.id, client_user.id) == nil

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=record")

    # Adding the first condition lazily creates the client record.
    add_condition(view, ibs)

    record = Professionals.get_client_record_by_user(nutritionist.id, client_user.id)
    assert record
    assert [%{name: "IBS"}] = Professionals.list_client_conditions(record.id)

    html = add_condition(view, gout)

    # Both are listed, each offering a notes link scoped to that condition.
    assert html =~ "IBS"
    assert html =~ "Gout"
    assert html =~ "/nutritionist/research/notes?condition_id=#{ibs.id}"
    assert html =~ "/nutritionist/research/notes?condition_id=#{gout.id}"

    # Each pill has a visible, confirmed Remove control.
    assert has_element?(
             view,
             "button[phx-click='remove_condition'][phx-value-id='#{ibs.id}'][data-confirm]",
             "Remove"
           )

    # Remove one by mistake-correction: it goes, the other stays.
    html =
      view
      |> element("button[phx-click='remove_condition'][phx-value-id='#{ibs.id}']")
      |> render_click()

    assert html =~ "Condition removed."
    assert [%{name: "Gout"}] = Professionals.list_client_conditions(record.id)
  end

  test "nutritionist sends a message and it appears in the thread", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=messages")

    html =
      view
      |> form("form[phx-submit='send_message']", %{body: "Hello from your nutritionist"})
      |> render_submit()

    assert html =~ "Hello from your nutritionist"
    assert [msg] = Professionals.list_messages(nutritionist.id, client_user.id)
    assert msg.sender_user_id == nutritionist.id
  end

  test "messages are marked read only when the Messages tab is opened", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, _} =
      Professionals.send_message(nutritionist.id, client_user.id, client_user.id, "Hi doc")

    assert Professionals.count_unread_messages_for(nutritionist.id) == 1

    {:ok, view, html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    # Landing on the Overview is NOT a read receipt — the unread badge shows in
    # the header (and on the Messages tab) instead.
    assert html =~ "1 unread message"
    assert Professionals.count_unread_messages_for(nutritionist.id) == 1

    # Opening the Messages tab is the receipt.
    html = render_patch(view, "/nutritionist/clients/#{client_user.id}?tab=messages")
    assert html =~ "Hi doc"
    assert Professionals.count_unread_messages_for(nutritionist.id) == 0
    refute html =~ "1 unread message"
  end

  test "an incoming message counts as unread until the Messages tab is open", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    # Sit on the Overview (the default tab).
    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    # Off the Messages tab: an incoming message lights the badge, unread stays.
    {:ok, _} =
      Professionals.send_message(nutritionist.id, client_user.id, client_user.id, "Ping")

    html = render(view)
    assert html =~ "1 unread message"
    assert Professionals.count_unread_messages_for(nutritionist.id) == 1

    # Opening the Messages tab clears the backlog…
    html = render_patch(view, "/nutritionist/clients/#{client_user.id}?tab=messages")
    assert html =~ "Ping"
    assert Professionals.count_unread_messages_for(nutritionist.id) == 0

    # …and while it stays open, a new message is read as it arrives.
    {:ok, _} =
      Professionals.send_message(nutritionist.id, client_user.id, client_user.id, "Ping 2")

    html = render(view)
    assert html =~ "Ping 2"
    refute html =~ "unread message"
    assert Professionals.count_unread_messages_for(nutritionist.id) == 0
  end

  test "a visit can be stamped to an appointment, cross-referenced both ways", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    appt =
      Repo.insert!(%Appointment{
        professional_id: nutritionist.id,
        client_id: client_user.id,
        scheduled_at: ~N[2026-03-10 09:00:00],
        title: "Follow-up consult",
        status: "accepted"
      })

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    view |> element("button", "New visit") |> render_click()

    html =
      view
      |> form("#new-visit-modal form",
        consultation_note: %{
          visit_number: "2",
          visit_date: "2026-03-10",
          modality: "in_person",
          appointment_id: "#{appt.id}",
          body: "Reviewed progress"
        }
      )
      |> render_submit()

    # Visit shows its linked appointment …
    assert html =~ "Reviewed progress"
    assert html =~ "Linked appointment"
    assert html =~ "Follow-up consult"
    # … and the appointment history is badged in reverse.
    assert html =~ "Visit note recorded"

    record = Professionals.get_client_record_by_user(nutritionist.id, client_user.id)
    assert [note] = Professionals.list_consultation_notes(record.id)
    assert note.appointment_id == appt.id
  end

  test "picking an appointment in the visit form prefills the visit date", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    appt =
      Repo.insert!(%Appointment{
        professional_id: nutritionist.id,
        client_id: client_user.id,
        scheduled_at: ~N[2026-04-20 14:30:00],
        title: "Initial consult",
        status: "accepted"
      })

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    view |> element("button", "New visit") |> render_click()

    html =
      view
      |> form("#new-visit-modal form")
      |> render_change(%{
        "_target" => ["consultation_note", "appointment_id"],
        "consultation_note" => %{"appointment_id" => "#{appt.id}"}
      })

    assert html =~ ~s(value="2026-04-20")
  end

  test "appointment times and the prefilled visit date use the nutritionist's timezone", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: nutritionist.id,
        specialization: "Clinical",
        timezone: "Europe/Athens"
      })

    # 23:30 UTC on Jan 15 is 01:30 on Jan 16 in Athens.
    appt =
      Repo.insert!(%Appointment{
        professional_id: nutritionist.id,
        client_id: client_user.id,
        scheduled_at: ~N[2026-01-15 23:30:00],
        title: "Late consult",
        status: "accepted"
      })

    {:ok, view, html} = live(conn, "/nutritionist/clients/#{client_user.id}")
    assert html =~ "16 Jan 2026 · 01:30"

    view |> element("button", "New visit") |> render_click()

    html =
      view
      |> form("#new-visit-modal form")
      |> render_change(%{
        "_target" => ["consultation_note", "appointment_id"],
        "consultation_note" => %{"appointment_id" => "#{appt.id}"}
      })

    assert html =~ ~s(value="2026-01-16")
  end

  test "picking an appointment with a meeting link also prefills the online modality", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    appt =
      Repo.insert!(%Appointment{
        professional_id: nutritionist.id,
        client_id: client_user.id,
        scheduled_at: ~N[2026-04-22 10:00:00],
        title: "Online check-in",
        status: "accepted",
        meeting_url: "https://meet.google.com/abc-defg-hij"
      })

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    view |> element("button", "New visit") |> render_click()

    html =
      view
      |> form("#new-visit-modal form")
      |> render_change(%{
        "_target" => ["consultation_note", "appointment_id"],
        "consultation_note" => %{"appointment_id" => "#{appt.id}"}
      })

    assert html =~
             ~r/<option[^>]*selected[^>]*value="online"|<option[^>]*value="online"[^>]*selected/
  end

  test "a new visit is numbered after the highest existing number, not the count", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    # Visit 2 was deleted at some point: numbers on file are 1 and 3.
    for n <- [1, 3] do
      {:ok, _} =
        Professionals.create_consultation_note(%{
          professional_client_id: record.id,
          visit_number: n,
          visit_date: Date.add(~D[2026-01-05], n * 7),
          body: "Visit #{n}"
        })
    end

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    html = view |> element("button", "New visit") |> render_click()

    # count+1 would re-issue a duplicate "Visit 3"; max+1 gives 4.
    assert html =~ ~s(value="4")
  end

  test "the visit form shows the previous visit as reference with last-value hints", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, _} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_number: 1,
        visit_date: ~D[2026-02-02],
        weight_kg: 82.4,
        waist_cm: 94.0,
        body: "Good week overall",
        todo: "Cut evening snacking"
      })

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    html = view |> element("button", "New visit") |> render_click()

    # The reference pane carries the previous measurements, note and to-do…
    assert html =~ "Last visit"
    assert html =~ "Good week overall"
    assert html =~ "Cut evening snacking"
    # …and the measurement inputs carry "last: X" hints.
    assert html =~ "last: 82.4 kg"
    assert html =~ "last: 94 cm"
  end

  test "the summary strip surfaces the last visit's to-do as Next steps", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, _} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_number: 1,
        visit_date: ~D[2026-03-01],
        todo: "Bring blood work to the next session"
      })

    {:ok, _view, html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    assert html =~ "Next steps"
    assert html =~ "Bring blood work to the next session"
  end

  test "setting the goal inline lazily creates the record and intake", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    assert Professionals.get_client_record_by_user(nutritionist.id, client_user.id) == nil

    {:ok, view, html} = live(conn, "/nutritionist/clients/#{client_user.id}")
    assert html =~ "Set a goal"

    render_click(view, "edit_goal", %{})

    html =
      view
      |> form("form[phx-submit='save_goal']", %{goal: "Lose 6 kg by March"})
      |> render_submit()

    assert html =~ "Lose 6 kg by March"

    record = Professionals.get_client_record_by_user(nutritionist.id, client_user.id)
    assert record
    assert Professionals.get_latest_intake(record.id).goal == "Lose 6 kg by March"
  end

  test "editing the goal inline updates the existing intake", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, intake} =
      Professionals.create_intake(%{
        "professional_client_id" => record.id,
        "goal" => "Old goal",
        "weight_kg" => 90.0
      })

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    render_click(view, "edit_goal", %{})

    html =
      view
      |> form("form[phx-submit='save_goal']", %{goal: "Maintain 78 kg"})
      |> render_submit()

    assert html =~ "Maintain 78 kg"

    updated = Professionals.get_latest_intake(record.id)
    assert updated.id == intake.id
    assert updated.goal == "Maintain 78 kg"
    # The rest of the intake is untouched.
    assert updated.weight_kg == 90.0
  end

  test "the calorie target is set inline, leads the Energy card, and clears back to TDEE", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, intake} =
      Professionals.create_intake(%{
        "professional_client_id" => record.id,
        "tdee_kcal" => 2100
      })

    {:ok, view, html} = live(conn, ~p"/nutritionist/clients/#{client_user.id}")
    assert html =~ "kcal TDEE"

    render_click(view, "edit_target", %{})

    html =
      view
      |> form("form[phx-submit='save_target']", %{target_kcal: "1600"})
      |> render_submit()

    assert html =~ "kcal target"
    assert html =~ "−500 kcal"

    updated = Professionals.get_latest_intake(record.id)
    assert updated.id == intake.id
    assert updated.target_kcal == 1600
    # The estimate itself is untouched — the target is a separate prescription.
    assert updated.tdee_kcal == 2100

    assert Mehungry.Professionals.ClientMealContext.calorie_target(
             nutritionist.id,
             client_user.id
           ) == 1600

    # Saving it empty clears the prescription; planning falls back to TDEE.
    render_click(view, "edit_target", %{})

    html =
      view
      |> form("form[phx-submit='save_target']", %{target_kcal: ""})
      |> render_submit()

    assert html =~ "kcal TDEE"
    assert Professionals.get_latest_intake(record.id).target_kcal == nil
  end

  test "the goal type sets the plan range shown on the Energy card", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, intake} =
      Professionals.create_intake(%{
        "professional_client_id" => record.id,
        "tdee_kcal" => 2000
      })

    {:ok, _view, html} = live(conn, ~p"/nutritionist/clients/#{client_user.id}")
    # Unset goal type plans to maintain: within 10% of TDEE.
    assert html =~ "Plan range 1800–2200 kcal"

    {:ok, _} = Professionals.update_intake(intake, %{"goal_type" => "lose"})

    {:ok, _view, html} = live(conn, ~p"/nutritionist/clients/#{client_user.id}")
    assert html =~ "Plan range 1600–1800 kcal"
    assert html =~ "Lose weight"

    assert {:error, changeset} = Professionals.update_intake(intake, %{"goal_type" => "bulk"})
    assert Keyword.has_key?(changeset.errors, :goal_type)
  end

  test "existing intake dietary history is shown on the record tab", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, _intake} =
      Professionals.create_intake(%{
        "professional_client_id" => record.id,
        "goal" => "89 κιλά για αρχή",
        "weight_kg" => 90.0,
        "details" => %{
          "reason_for_visit" => "χάσιμο βάρους",
          "marital_status" => "ελεύθερη",
          "allergies" => "στην υγρασία",
          "sleep" => "καλός, ξεκούραστος",
          "recall_24h" => %{"breakfast" => "brunch: 12:00 ομελέτα"}
        }
      })

    {:ok, _view, html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=record")

    assert html =~ "Dietary History"
    assert html =~ "Reason for visit"
    assert html =~ "χάσιμο βάρους"
    assert html =~ "89 κιλά για αρχή"
    assert html =~ "24-hour recall"
    assert html =~ "brunch: 12:00 ομελέτα"

    # Lifecycle grouping: allergy renders as an always-visible flag chip, the
    # rest inside their collapsible sections (content still in the DOM).
    assert html =~ "στην υγρασία"
    assert html =~ "Lifestyle &amp; eating habits"
    assert html =~ "Story &amp; goals"
    assert html =~ "καλός, ξεκούραστος"
    refute html =~ "Medical background"
  end

  test "progress chart renders once there are >= 2 dated weights", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, _} =
      Professionals.create_intake(%{
        "professional_client_id" => record.id,
        "assessed_on" => "2026-01-10",
        "weight_kg" => 90.0
      })

    {:ok, _} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_date: ~D[2026-02-05],
        weight_kg: 88.5
      })

    {:ok, _view, html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    assert html =~ "Progress trend"
    # The progress dashboard: KPI cards (drive the chart) + a server-rendered SVG trend.
    assert html =~ ~s(phx-click="select_metric")
    assert html =~ "<svg"
    refute html =~ "Not enough data yet"
  end

  test "progress chart shows the empty state with fewer than 2 readings", %{
    conn: conn,
    client_user: client_user
  } do
    {:ok, _view, html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    assert html =~ "Progress trend"
    assert html =~ "Not enough data yet"
    refute html =~ ~s(phx-click="select_metric")
  end

  test "a new visit persists the body-composition measurements", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    view |> element("button", "New visit") |> render_click()

    view
    |> form("#new-visit-modal form",
      consultation_note: %{
        visit_number: "1",
        visit_date: "2026-02-01",
        modality: "in_person",
        weight_kg: "88.0",
        body_fat_percentage: "27.5",
        waist_cm: "82.0",
        muscle_mass_kg: "31.0"
      }
    )
    |> render_submit()

    record = Professionals.get_client_record_by_user(nutritionist.id, client_user.id)
    assert [note] = Professionals.list_consultation_notes(record.id)
    assert note.weight_kg == 88.0
    assert note.body_fat_percentage == 27.5
    assert note.waist_cm == 82.0
    assert note.muscle_mass_kg == 31.0
  end

  test "the progress chart offers a metric selector across available metrics", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    for {date, bf} <- [{~D[2026-01-10], 30.0}, {~D[2026-02-10], 28.0}] do
      {:ok, _} =
        Professionals.create_consultation_note(%{
          professional_client_id: record.id,
          visit_date: date,
          weight_kg: 88.0,
          body_fat_percentage: bf
        })
    end

    {:ok, view, html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    # Both weight and body fat have >= 2 points, so both appear in the selector.
    assert html =~ "Weight"
    assert html =~ "Body fat"

    # Switching metric rebuilds the chart without error.
    html = render_click(view, "select_metric", %{"metric" => "body_fat_percentage"})
    assert html =~ "<svg"
    assert html =~ "Body fat (%)"
  end

  test "adding dietary history inline lazily creates the record and intake", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    assert Professionals.get_client_record_by_user(nutritionist.id, client_user.id) == nil

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=record")

    view |> element("button", "Add dietary history") |> render_click()

    html =
      view
      |> form("#intake-form",
        intake: %{
          goal: "χάσιμο βάρους",
          details: %{
            reason_for_visit: "νέο ξεκίνημα",
            recall_24h: %{breakfast: "ομελέτα με λαχανικά"}
          }
        }
      )
      |> render_submit()

    assert html =~ "Dietary history saved."
    assert html =~ "νέο ξεκίνημα"

    record = Professionals.get_client_record_by_user(nutritionist.id, client_user.id)
    assert record
    intake = Professionals.get_latest_intake(record.id)
    assert intake.goal == "χάσιμο βάρους"
    assert intake.details["reason_for_visit"] == "νέο ξεκίνημα"
    assert intake.details["recall_24h"]["breakfast"] == "ομελέτα με λαχανικά"
  end

  # ── Phase 2: tabbed IA, session ribbon, plan preview, onboarding-beside-intake ──

  test "the client file opens on Overview and the tab bar switches sections", %{
    conn: conn,
    client_user: client_user
  } do
    {:ok, view, html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    # Default tab is Overview: the summary strip is there, the clinical record
    # and planning panels are not.
    assert html =~ "Progress trend"
    refute html =~ "Dietary History"
    refute html =~ "Open the plan"

    # Record tab reveals the clinical file.
    html = render_patch(view, "/nutritionist/clients/#{client_user.id}?tab=record")
    assert html =~ "Dietary History"
    refute html =~ "Open the plan"

    # Planning tab reveals the plan/AI tools.
    html = render_patch(view, "/nutritionist/clients/#{client_user.id}?tab=planning")
    # One status line; the week is built on the Plan (8-H).
    assert html =~ "plan-status"
    assert html =~ "Open the plan"
  end

  test "an unknown tab falls back to Overview", %{conn: conn, client_user: client_user} do
    {:ok, _view, html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=bogus")
    assert html =~ "Progress trend"
  end

  test "the session ribbon highlights an imminent appointment with a Log visit action", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    soon =
      NaiveDateTime.utc_now()
      |> NaiveDateTime.truncate(:second)
      |> NaiveDateTime.add(2 * 3600, :second)

    Repo.insert!(%Appointment{
      professional_id: nutritionist.id,
      client_id: client_user.id,
      scheduled_at: soon,
      title: "Follow-up consult",
      status: "accepted"
    })

    {:ok, _view, html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    assert html =~ "Follow-up consult"
    assert html =~ "Log visit"
  end

  test "no session ribbon when the next appointment is beyond the window", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    far =
      NaiveDateTime.utc_now()
      |> NaiveDateTime.truncate(:second)
      |> NaiveDateTime.add(10 * 24 * 3600, :second)

    Repo.insert!(%Appointment{
      professional_id: nutritionist.id,
      client_id: client_user.id,
      scheduled_at: far,
      title: "Distant consult",
      status: "accepted"
    })

    {:ok, _view, html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    # No ribbon (its "Log visit" button is absent); the appointment still shows
    # in the appointment-history list, which is expected.
    refute html =~ "Log visit"
  end

  test "onboarding answers sit beside the intake form while editing", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, question} =
      Mehungry.Onboarding.create_question(%{
        scope: "user",
        prompt_en: "What brings you here?",
        question_type: "value",
        value_kind: "text"
      })

    {:ok, _} =
      Mehungry.Onboarding.upsert_answers(
        "user",
        client_user.id,
        %{to_string(question.id) => %{"value_text" => "I keep regaining weight"}},
        [question]
      )

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=record")

    html = view |> element("button", "Add dietary history") |> render_click()

    # The form and the client's own words render together, with a copy affordance.
    assert html =~ "Client&#39;s onboarding answers"
    assert html =~ "What brings you here?"
    assert html =~ "I keep regaining weight"
    assert html =~ ~s(phx-hook="Copy")
  end

  # ── Phase 3: re-assessment, printable record, AI resume ──────────────────────

  test "a new assessment creates a second intake prefilled from the latest", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, _intake} =
      Professionals.create_intake(%{
        "professional_client_id" => record.id,
        "assessed_on" => "2026-01-10",
        "goal" => "Baseline goal",
        "weight_kg" => 90.0
      })

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=record")

    # "New assessment" opens the form prefilled from the latest.
    html = view |> element("button", "New assessment") |> render_click()
    assert html =~ ~s(value="Baseline goal")
    assert html =~ ~s(value="90.0")

    # Saving (with an adjusted goal) creates a SECOND assessment; the first is kept.
    view
    |> form("#intake-form", intake: %{goal: "Updated goal", weight_kg: "88"})
    |> render_submit()

    intakes = Professionals.list_intakes(record.id)
    assert length(intakes) == 2
    assert Enum.map(intakes, & &1.goal) |> Enum.sort() == ["Baseline goal", "Updated goal"]
  end

  test "past assessments are viewable read-only via the history switcher", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, old} =
      Professionals.create_intake(%{
        "professional_client_id" => record.id,
        "assessed_on" => "2026-01-10",
        "goal" => "Old goal"
      })

    {:ok, _new} =
      Professionals.create_intake(%{
        "professional_client_id" => record.id,
        "assessed_on" => "2026-06-10",
        "goal" => "New goal"
      })

    {:ok, view, html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=record")

    # Both assessment dates are offered; the latest shows by default.
    assert html =~ "10 Jan 2026"
    assert html =~ "10 Jun 2026"
    assert html =~ "New goal"

    # Switching to the older one shows it read-only.
    html = render_click(view, "select_assessment", %{"id" => to_string(old.id)})
    assert html =~ "Old goal"
    assert html =~ "Viewing a past assessment"
  end

  test "the AI assistant resumes its running state after a re-mount", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    # A draft is already in flight (Oban is in :manual test mode, so the job
    # stays queued).
    {:ok, _job} =
      Mehungry.ObanWorkers.NutritionistAgentWorker.start(%{
        professional_id: nutritionist.id,
        client_id: client_user.id,
        client_name: "Platform Client",
        preferences: "low-carb"
      })

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=planning")

    assert has_element?(view, "#plan-status-state", "AI drafting")
  end

  test "editing the goal after browsing an older assessment writes to the latest, not the browsed row",
       %{
         conn: conn,
         nutritionist: nutritionist,
         client_user: client_user
       } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, old} =
      Professionals.create_intake(%{
        "professional_client_id" => record.id,
        "assessed_on" => "2026-01-10",
        "goal" => "Old goal"
      })

    {:ok, latest} =
      Professionals.create_intake(%{
        "professional_client_id" => record.id,
        "assessed_on" => "2026-06-10",
        "goal" => "Latest goal"
      })

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=record")

    # Browse the older assessment (points the Record-tab focus at it), then edit
    # the goal from the Overview strip.
    render_click(view, "select_assessment", %{"id" => to_string(old.id)})
    render_patch(view, "/nutritionist/clients/#{client_user.id}?tab=overview")
    render_click(view, "edit_goal", %{})

    view
    |> form("form[phx-submit='save_goal']", %{goal: "Edited goal"})
    |> render_submit()

    # The LATEST got the edit; the browsed historical row is untouched.
    assert Professionals.get_latest_intake(record.id).goal == "Edited goal"
    assert Mehungry.Repo.reload(old).goal == "Old goal"
  end

  test "a new assessment prefills from the latest even after browsing an older one", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, old} =
      Professionals.create_intake(%{
        "professional_client_id" => record.id,
        "assessed_on" => "2026-01-10",
        "goal" => "Old goal"
      })

    {:ok, _latest} =
      Professionals.create_intake(%{
        "professional_client_id" => record.id,
        "assessed_on" => "2026-06-10",
        "goal" => "Latest goal"
      })

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=record")

    render_click(view, "select_assessment", %{"id" => to_string(old.id)})
    html = render_click(view, "new_assessment", %{})

    # Seeded from the latest, not the browsed historical row.
    assert html =~ ~s(value="Latest goal")
    refute html =~ ~s(value="Old goal")
  end

  test "the disconnected render does not fire the read receipt", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, _} =
      Professionals.send_message(nutritionist.id, client_user.id, client_user.id, "Hi doc")

    assert Professionals.count_unread_messages_for(nutritionist.id) == 1

    # A plain GET renders the LiveView disconnected (no live socket) — this must
    # NOT mark the thread read, even on the Messages tab.
    conn = get(conn, "/nutritionist/clients/#{client_user.id}?tab=messages")
    assert html_response(conn, 200) =~ "Hi doc"
    assert Professionals.count_unread_messages_for(nutritionist.id) == 1
  end

  test "the record page offers a print action", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, _view, html} = live(conn, "/nutritionist/records/#{record.id}")

    assert html =~ "Print / Save as PDF"
    assert html =~ "window.print()"
    # The print styles (assets/css/app.css) key off this id.
    assert html =~ ~s(id="printable")
  end

  test "the printed record has a letterhead, visit measurements and no internal address", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, _profile} =
      Professionals.create_professional_profile(%{
        user_id: nutritionist.id,
        specialization: "Clinical Dietitian",
        display_name: "Maria Papadaki",
        registration_body: "ΠΣΔΔ",
        registration_number: "1234"
      })

    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client",
        date_of_birth: ~D[1990-05-20],
        email: "managed-abc@clients.m3hungry.invalid",
        phone: "6900000000"
      })

    {:ok, _} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_number: 2,
        visit_date: ~D[2026-03-01],
        weight_kg: 80.0,
        waist_cm: 92.0,
        body: "Fewer sugary drinks"
      })

    {:ok, view, html} = live(conn, "/nutritionist/records/#{record.id}")

    # No logo uploaded: the letterhead is text only (C-10).
    refute has_element?(view, ".letterhead-logo")

    assert html =~ "Maria Papadaki"
    assert html =~ "Registered with ΠΣΔΔ · 1234"
    assert html =~ "Born 20 May 1990"
    assert html =~ "Printed on"
    assert html =~ "Visit 2"
    assert html =~ "Weight 80 kg"
    assert html =~ "Waist 92 cm"
    assert html =~ "6900000000"
    refute html =~ "m3hungry.invalid"
    refute html =~ "m3hungry client"

    # With a logo uploaded, it opens the letterhead.
    logo = Mehungry.Storage.public_url("practice_logos/a.png")
    profile = Professionals.get_professional_profile(nutritionist.id)
    {:ok, _} = Professionals.update_professional_profile(profile, %{logo_url: logo})

    {:ok, view, _html} = live(conn, "/nutritionist/records/#{record.id}")
    assert has_element?(view, ".record-letterhead .letterhead-logo img[src='#{logo}']")
  end

  # ── Summary strip agrees with the trend (worklist P1-02) ──────────────────────

  test "the summary shows current figures, ignores a future-dated visit and keeps next steps",
       %{conn: conn, nutritionist: nutritionist, client_user: client_user} do
    today = Date.utc_today()

    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Platform Client"
      })

    {:ok, _intake} =
      Professionals.create_intake(%{
        "professional_client_id" => record.id,
        "assessed_on" => Date.to_iso8601(Date.add(today, -60)),
        "height_m" => "1.70",
        "sex" => "female",
        "age" => "34",
        "weight_kg" => "89"
      })

    # The visit that agreed the next steps…
    {:ok, _} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_number: 1,
        visit_date: Date.add(today, -30),
        weight_kg: 85.0,
        todo: "Cut sugary drinks"
      })

    # …then a measurement-only visit, which must not wipe them.
    measured_on = Date.add(today, -2)

    {:ok, _} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_number: 2,
        visit_date: measured_on,
        weight_kg: 80.0
      })

    # A legacy row dated ahead (now rejected by the changeset): never "last".
    future_on = Date.add(today, 10)

    Repo.insert!(%Professionals.ConsultationNote{
      professional_client_id: record.id,
      visit_number: 3,
      visit_date: future_on,
      weight_kg: 70.0
    })

    {:ok, _view, html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    # BMI from the latest weight (80 kg), the same figure the trend ends on —
    # not the intake's 89 kg BMI.
    assert html =~ to_string(Professionals.Anthropometrics.bmi(1.70, 80.0))
    refute html =~ ">#{Professionals.Anthropometrics.bmi(1.70, 89.0)}<"

    # 80 kg at 1.70 m is BMI 27.7: the WHO class is named next to it, and the
    # readings behind the trend can be read as a table (worklist 3-C 2).
    assert html =~ "Overweight"
    assert html =~ "Show as table"

    # The "Last visit" card is the real last meeting; the future row stays in
    # the visit list but doesn't take its place.
    [_, card] = String.split(html, "Last visit", parts: 2)
    [last_visit_card, next_steps_card] = String.split(card, "Next steps", parts: 2)
    assert last_visit_card =~ Calendar.strftime(measured_on, "%-d %b %Y")
    refute last_visit_card =~ Calendar.strftime(future_on, "%-d %b %Y")
    assert next_steps_card =~ "Cut sugary drinks"
  end

  test "appointments are split into upcoming and past", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    for {title, at} <- [
          {"Next check-in", ~N[2099-05-01 09:00:00]},
          {"First consult", ~N[2025-05-01 09:00:00]}
        ] do
      Repo.insert!(%Appointment{
        professional_id: nutritionist.id,
        client_id: client_user.id,
        scheduled_at: at,
        title: title,
        status: "accepted"
      })
    end

    {:ok, _view, html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    [_, after_upcoming] = String.split(html, "Upcoming", parts: 2)
    [upcoming_part, past_part] = String.split(after_upcoming, "Past", parts: 2)
    assert upcoming_part =~ "Next check-in"
    refute upcoming_part =~ "First consult"
    assert past_part =~ "First consult"
  end

  test "appointments that are not confirmed show their status (C-1)", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    for {status, at} <- [
          {"accepted", ~N[2025-05-01 09:00:00]},
          {"no_show", ~N[2025-05-08 09:00:00]},
          {"cancelled", ~N[2025-05-15 09:00:00]}
        ] do
      Repo.insert!(%Appointment{
        professional_id: nutritionist.id,
        client_id: client_user.id,
        scheduled_at: at,
        title: "Session",
        status: status
      })
    end

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}")

    assert has_element?(view, "[data-appointment-status=no_show]", "No-show")
    assert has_element?(view, "[data-appointment-status=cancelled]", "Cancelled")
    refute has_element?(view, "[data-appointment-status=accepted]")
  end

  # ── Send questionnaire (worklist P1-05) ──────────────────────────────────────

  test "an unanswered questionnaire can be sent to the client from the Record tab", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, _} =
      Mehungry.Onboarding.create_question(%{
        scope: "client",
        professional_id: nutritionist.id,
        prompt_en: "Any food allergies?",
        question_type: "value",
        value_kind: "text",
        active: true
      })

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=record")

    assert has_element?(view, "#questionnaire-request", "hasn't been answered yet")

    html = render_click(view, "send_questionnaire")
    assert html =~ "Questionnaire sent"

    assert [_job] =
             all_enqueued(
               worker: Mehungry.ObanWorkers.ClientConnectionMailerWorker,
               args: %{
                 "kind" => "questionnaire",
                 "professional_id" => nutritionist.id,
                 "client_id" => client_user.id
               }
             )
  end

  test "a malformed client id is 'not found', not a crash", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/nutritionist/clients"}}} =
             live(conn, "/nutritionist/clients/not-a-number")
  end

  # ── AI draft review (worklist P1-09) ─────────────────────────────────────────

  test "the draft review shows each day's calories, links recipes, and can undo a removal", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    recipe =
      nutritionist
      |> Mehungry.FoodFixtures.recipe_fixture(%{title: "Lentil soup"})
      |> Ecto.Changeset.change(servings: 4, nutrients: %{"Energy" => %{"amount" => 1200.0}})
      |> Repo.update!()

    draft =
      Repo.insert!(%Professionals.PlanDraft{
        professional_id: nutritionist.id,
        client_id: client_user.id,
        start_date: Date.add(Date.utc_today(), 7),
        status: "pending",
        entries: [
          %{
            "day_index" => 1,
            "meal_type" => "lunch",
            "items" => [%{"recipe_id" => recipe.id, "servings" => 2}]
          },
          %{
            "day_index" => 1,
            "meal_type" => "dinner",
            "items" => [%{"recipe_id" => recipe.id, "servings" => 1}]
          }
        ]
      })

    # The draft is reviewed on the Plan, on its week (5-J).
    {:ok, view, _html} =
      live(
        conn,
        "/nutritionist/clients/#{client_user.id}/plan/#{Date.to_iso8601(draft.start_date)}"
      )

    review = view |> element("#plan-draft-review") |> render()

    # 2 + 1 portions of a 4-serving, 1,200 kcal recipe.
    assert review =~ "900 kcal"
    assert review =~ ~s(href="/en/browse/#{recipe.id}")
    # One planned day of a week: the gate lists what's missing and Approve
    # becomes an explicit "approve anyway" (5-A).
    assert review =~ "no Breakfast"
    assert review =~ "nothing planned"
    assert review =~ "Approve anyway"
    refute review =~ "Approve and add to calendar"

    view
    |> element(~s|#plan-draft-review button[phx-click="draft_remove_entry"][phx-value-index="1"]|)
    |> render_click()

    assert view |> element("#plan-draft-review") |> render() =~ "600 kcal"
    assert has_element?(view, "#plan-draft-undo")

    view |> element("#plan-draft-undo button") |> render_click()

    assert view |> element("#plan-draft-review") |> render() =~ "900 kcal"
    refute has_element?(view, "#plan-draft-undo")
    assert length(Repo.get!(Professionals.PlanDraft, draft.id).entries) == 2
  end

  test "messaging a client with no login says they can't read it yet", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, %{user: managed}} = Professionals.create_managed_client(nutritionist.id, "Offline Olga")

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{managed.id}?tab=messages")
    assert has_element?(view, "#messages-no-login")

    # A client with their own login gets no such warning.
    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=messages")
    refute has_element?(view, "#messages-no-login")
  end

  # ── Macro targets (outside review C-8) ───────────────────────────────────────

  describe "macro targets" do
    setup %{nutritionist: nutritionist, client_user: client_user} do
      {:ok, record} =
        Professionals.create_client_record(%{
          professional_id: nutritionist.id,
          user_id: client_user.id,
          full_name: "Platform Client"
        })

      {:ok, intake} =
        Professionals.create_intake(%{
          "professional_client_id" => record.id,
          "tdee_kcal" => 2100,
          "weight_kg" => 70.0
        })

      %{record: record, intake: intake}
    end

    defp save_energy(view, params) do
      render_click(view, "edit_target", %{})
      view |> form("#energy-target-form", params) |> render_submit()
    end

    test "the Energy card saves the split with the kcal target and shows it in grams", %{
      conn: conn,
      client_user: client_user,
      record: record
    } do
      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client_user.id}")
      refute has_element?(view, "#macro-targets")

      save_energy(view, %{
        target_kcal: "1800",
        target_protein_pct: "25",
        target_carbs_pct: "45",
        target_fat_pct: "30"
      })

      shown = view |> element("#macro-targets") |> render()
      assert shown =~ "P 25% · C 45% · F 30%"
      assert shown =~ "113 · 203 · 60 g at 1800 kcal"

      saved = Professionals.get_latest_intake(record.id)
      assert {saved.target_kcal, saved.target_protein_pct} == {1800, 25}
      assert {saved.target_carbs_pct, saved.target_fat_pct} == {45, 30}

      # A page opened before the deploy sends only the kcal: the split stays.
      render_click(view, "save_target", %{"target_kcal" => "1700"})
      saved = Professionals.get_latest_intake(record.id)
      assert {saved.target_kcal, saved.target_protein_pct} == {1700, 25}

      # Emptying all three clears the split; the kcal target stays.
      save_energy(view, %{
        target_kcal: "1700",
        target_protein_pct: "",
        target_carbs_pct: "",
        target_fat_pct: ""
      })

      refute has_element?(view, "#macro-targets")
      saved = Professionals.get_latest_intake(record.id)
      assert {saved.target_kcal, saved.target_protein_pct} == {1700, nil}
    end

    test "percentages that do not add up to 100 are refused, with their own message", %{
      conn: conn,
      client_user: client_user,
      record: record
    } do
      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client_user.id}")

      html =
        save_energy(view, %{
          target_kcal: "1800",
          target_protein_pct: "30",
          target_carbs_pct: "45",
          target_fat_pct: "30"
        })

      assert html =~ "The three percentages must be between 1 and 98 and add up to 100."
      saved = Professionals.get_latest_intake(record.id)
      assert {saved.target_kcal, saved.target_protein_pct} == {nil, nil}

      # One missing is refused the same way.
      html =
        view
        |> form("#energy-target-form", %{target_kcal: "1800", target_protein_pct: "30"})
        |> render_submit()

      assert html =~ "The three percentages must be between 1 and 98"

      # A bad kcal keeps its own message.
      html = render_click(view, "save_target", %{"target_kcal" => "-5"})
      assert html =~ "Enter a calorie target between 1 and 20,000 kcal."
    end

    test "without a calorie range only the percentages are shown", %{
      conn: conn,
      client_user: client_user,
      intake: intake
    } do
      {:ok, _} =
        Professionals.update_intake(intake, %{
          "tdee_kcal" => nil,
          "bmr_kcal" => nil,
          "weight_kg" => nil,
          "target_protein_pct" => 20,
          "target_carbs_pct" => 50,
          "target_fat_pct" => 30
        })

      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client_user.id}")

      assert Professionals.get_latest_intake(intake.professional_client_id).tdee_kcal == nil
      assert view |> element("#macro-targets") |> render() =~ "P 20% · C 50% · F 30%"
      refute render(view) =~ "g at"
    end

    test "the intake form saves and validates the split; a new assessment carries it", %{
      conn: conn,
      client_user: client_user,
      record: record
    } do
      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=record")
      view |> element("button", "New assessment") |> render_click()

      html =
        view
        |> form("#intake-form",
          intake: %{target_protein_pct: "30", target_carbs_pct: "50", target_fat_pct: "30"}
        )
        |> render_submit()

      assert html =~ "the three percentages must add up to 100"
      assert length(Professionals.list_intakes(record.id)) == 1

      view
      |> form("#intake-form",
        intake: %{target_protein_pct: "20", target_carbs_pct: "50", target_fat_pct: "30"}
      )
      |> render_submit()

      assert %{target_protein_pct: 20, target_carbs_pct: 50, target_fat_pct: 30} =
               Professionals.get_latest_intake(record.id)

      html = view |> element("button", "New assessment") |> render_click()
      assert html =~ ~s(name="intake[target_carbs_pct]")
      assert html =~ ~r/name="intake\[target_carbs_pct\]"[^>]*value="50"/
    end

    test "a protein target above the file's protein limit is said", %{
      conn: conn,
      client_user: client_user,
      record: record,
      intake: intake
    } do
      {:ok, _} =
        Professionals.update_intake(intake, %{
          "target_kcal" => 1800,
          "target_protein_pct" => 25,
          "target_carbs_pct" => 45,
          "target_fat_pct" => 30
        })

      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client_user.id}")
      refute has_element?(view, "#macro-limit-warning")

      # CKD: 0.55–0.6 g/kg at 70 kg is 39–42 g; the target comes to 113 g.
      {:ok, _} =
        Professionals.set_nutrient_limits(record, %{
          "protein_g_per_kg_min" => "0.55",
          "protein_g_per_kg_max" => "0.6"
        })

      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client_user.id}")

      assert view |> element("#macro-limit-warning") |> render() =~
               "The protein target (113 g) is above this file&#39;s protein limit (39–42 g)."
    end
  end

  # The condition picker is a search box (5-F): type the name, click the match.
  defp add_condition(view, condition) do
    view |> form("#condition-picker form", %{q: condition.name}) |> render_change()

    view
    |> element("#condition-matches button[phx-value-condition_id='#{condition.id}']")
    |> render_click()
  end

  # ── Questionnaire state on the file (outside review D-6) ─────────────────────

  describe "questionnaire sent / answered" do
    setup %{nutritionist: nutritionist} do
      {:ok, question} =
        Mehungry.Onboarding.create_question(%{
          scope: "client",
          professional_id: nutritionist.id,
          prompt_en: "Any food allergies?",
          question_type: "value",
          value_kind: "text",
          active: true
        })

      %{question: question}
    end

    test "sent with the invitation: the date shows, survives a reload, no resend for a day", %{
      conn: conn,
      nutritionist: nutritionist
    } do
      invited = Mehungry.AccountsFixtures.user_fixture()

      {:ok, inv} =
        Professionals.invite_client_by_id(nutritionist.id, invited.id, nil, questionnaire: true)

      {:ok, _} = Professionals.accept_invitation(inv.id, invited.id)

      for _ <- 1..2 do
        {:ok, view, _html} = live(conn, "/nutritionist/clients/#{invited.id}?tab=record")

        assert has_element?(view, "#questionnaire-request", "Questionnaire sent on")
        assert has_element?(view, "#questionnaire-request", "no answers yet")
        refute has_element?(view, "#questionnaire-request button")

        # A crafted resend inside the day sends nothing.
        render_click(view, "send_questionnaire")
      end

      assert [] =
               all_enqueued(
                 worker: Mehungry.ObanWorkers.ClientConnectionMailerWorker,
                 args: %{"kind" => "questionnaire"}
               )
    end

    test "sent more than a day ago: it can be sent again", %{
      conn: conn,
      nutritionist: nutritionist
    } do
      invited = Mehungry.AccountsFixtures.user_fixture()

      {:ok, inv} =
        Professionals.invite_client_by_id(nutritionist.id, invited.id, nil, questionnaire: true)

      {:ok, _} = Professionals.accept_invitation(inv.id, invited.id)

      inv
      |> Ecto.Changeset.change(
        questionnaire_requested_at:
          DateTime.utc_now() |> DateTime.add(-3 * 86_400) |> DateTime.truncate(:second)
      )
      |> Repo.update!()

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{invited.id}?tab=record")

      assert has_element?(view, "#questionnaire-request button", "Send again")

      view |> element("#questionnaire-request button") |> render_click()

      # Just sent: the button gives way to "Sent" until tomorrow.
      refute has_element?(view, "#questionnaire-request button")
      assert has_element?(view, "#questionnaire-request", "Sent")

      assert [_job] =
               all_enqueued(
                 worker: Mehungry.ObanWorkers.ClientConnectionMailerWorker,
                 args: %{"kind" => "questionnaire", "client_id" => invited.id}
               )
    end

    test "the answers panel says how many are answered", %{
      conn: conn,
      nutritionist: nutritionist,
      client_user: client_user,
      question: question
    } do
      {:ok, second} =
        Mehungry.Onboarding.create_question(%{
          scope: "client",
          professional_id: nutritionist.id,
          prompt_en: "Usual breakfast?",
          question_type: "value",
          value_kind: "text",
          active: true
        })

      {:ok, record} = Professionals.ensure_client_record(nutritionist.id, client_user)

      Mehungry.Onboarding.upsert_answers(
        "professional_client",
        record.id,
        %{to_string(question.id) => %{"value_text" => "Peanuts"}},
        [question, second]
      )

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=record")
      assert render(view) =~ "1 of 2 answered"
      refute has_element?(view, "#questionnaire-request")

      Mehungry.Onboarding.upsert_answers(
        "professional_client",
        record.id,
        %{
          to_string(question.id) => %{"value_text" => "Peanuts"},
          to_string(second.id) => %{"value_text" => "Oats"}
        },
        [question, second]
      )

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client_user.id}?tab=record")
      assert render(view) =~ "All answered"
    end

    test "another nutritionist cannot open the file or send its questionnaire", %{
      conn: conn,
      client_user: client_user
    } do
      other = Mehungry.AccountsFixtures.user_fixture()
      {:ok, _} = Subscriptions.upsert_subscription(other.id, %{tier: "pro", status: "active"})

      assert {:error, {:redirect, %{to: "/nutritionist/clients"}}} =
               conn
               |> log_in_user(other)
               |> live("/nutritionist/clients/#{client_user.id}?tab=record")
    end
  end
end
