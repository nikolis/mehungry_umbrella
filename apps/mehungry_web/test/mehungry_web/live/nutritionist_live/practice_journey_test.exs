defmodule MehungryWeb.NutritionistLive.PracticeJourneyTest do
  @moduledoc """
  One nutritionist and one client, followed through a whole practice on the
  platform, each step driven through the screen the person would really use.

  The per-screen tests next to this file cover each page in depth. This test
  covers the seams between them: what one side does must show up on the other
  side's screen, in order —

    1. the nutritionist publishes a profile with weekly availability;
    2. a member of the public finds it in the directory and requests a slot;
    3. the nutritionist accepts (with a video link) and the client is emailed;
    4. the nutritionist invites the booker from the appointment itself; the
       client is emailed and accepts on their hub;
    5. the client gives the health-data consent and fills the nutritionist's
       questionnaire, before the nutritionist has started a file;
    6. the nutritionist keeps the client file (details, dietary history,
       conditions, a visit tied to the appointment, a second visit);
    7. both sides exchange messages;
    8. the nutritionist drafts a week with AI, approves it, and the meals
       reach the client's calendar;
    9. the client sees their recorded progress;
    10. the client books a follow-up from the hub and later cancels it;
    11. the client disconnects and the nutritionist loses access to the file.

  Paid consultations are out of scope here (online payment is switched off).
  """
  # async: false — the scripted AI client is set through global application env.
  use MehungryWeb.ConnCase, async: false
  use Oban.Testing, repo: Mehungry.Repo

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions
  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures, only: [recipe_fixture: 2]

  alias Mehungry.{History, Onboarding, Professionals, Repo, Subscriptions}
  alias Mehungry.AI.{EmbeddingClientStub, ScriptedClient}
  alias Mehungry.Food.Recipe
  alias Mehungry.ObanWorkers.{AppointmentMailerWorker, NutritionistAgentWorker}
  alias Mehungry.Professionals.PlanDrafts

  @meeting_url "https://meet.example.com/first-consult"

  setup do
    nutritionist = user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(nutritionist.id)

    client = user_fixture()
    client = Repo.update!(Ecto.Changeset.change(client, name: "Katerina Journey"))

    # Past the consumer onboarding wizard, so /profile and /calendar open.
    client.id
    |> Mehungry.Accounts.get_user_profile_by_user_id()
    |> Mehungry.Accounts.update_user_profile(%{onboarding_level: 1})

    # The admin's default client question, which each nutritionist's own set is
    # copied from on first use.
    {:ok, _} =
      Onboarding.create_question(%{
        "scope" => "client_default",
        "prompt_en" => "Reason for visit",
        "question_type" => "value"
      })

    {:ok, condition} = Mehungry.Health.create_condition(%{name: "Journey IBS"})

    on_exit(&ScriptedClient.reset/0)

    %{nutritionist: nutritionist, client: client, condition: condition}
  end

  test "a nutritionist runs a whole practice with one client, end to end", ctx do
    %{nutritionist: nutritionist, client: client, condition: condition} = ctx
    pro_conn = log_in_user(build_conn(), nutritionist)
    client_conn = log_in_user(build_conn(), client)

    # ── 1. The nutritionist sets up: public profile + weekly availability ──────
    {:ok, _view, html} = live(pro_conn, "/nutritionist")
    assert html =~ "Set up your practice"

    {:ok, view, _html} = live(pro_conn, "/nutritionist/profile")

    view
    |> form("form[phx-submit='save']",
      professional_profile: %{
        display_name: "Dr. Journey Nutri",
        specialization: "Clinical dietitian",
        # The directory lists a profile with a stated credential (5-I).
        degree: "BSc Nutrition and Dietetics",
        bio: "Twenty years helping people with digestive conditions eat well.",
        city: "Athens",
        specialties: ["digestion"],
        languages: ["el", "en"],
        is_public: "true"
      }
    )
    |> render_submit()

    # Hours and timezone are on their own page (5-K).
    {:ok, view, _html} = live(pro_conn, "/nutritionist/availability")

    view
    |> form("form[phx-submit='save']",
      # UTC keeps the slot arithmetic below identical to stored times.
      professional_profile: %{timezone: "Etc/UTC"}
    )
    |> render_submit(%{
      "availability" =>
        for(
          dow <- 0..6,
          into: %{},
          do:
            {to_string(dow),
             %{
               "enabled" => "true",
               "windows" => %{"0" => %{"start" => "09:00", "end" => "11:00"}}
             }}
        )
    })

    profile = Professionals.get_professional_profile(nutritionist.id)
    assert profile.is_public
    assert profile.slug
    assert profile.specialties == ["digestion"]
    assert length(Professionals.list_availabilities(nutritionist.id)) == 7

    # ── 2. A member of the public finds the profile and requests a slot ────────
    {:ok, _view, html} = live(build_conn(), "/en/nutritionists")
    assert html =~ "Dr. Journey Nutri"

    {:ok, view, html} = live(client_conn, "/en/nutritionists/#{profile.slug}")
    assert html =~ "Twenty years helping people"

    today = Date.utc_today()
    [slot | _] = Professionals.available_slots(nutritionist.id, today, Date.add(today, 30))
    html = book(view, slot, "First visit — bloating after meals")
    assert html =~ "Request sent!"

    first_appt = appointment(nutritionist, client, slot)
    assert first_appt.status == "requested"

    # The nutritionist is told by email.
    assert_enqueued(
      worker: AppointmentMailerWorker,
      args: %{"kind" => "requested", "appointment_id" => first_appt.id}
    )

    run_mailer_jobs()
    assert_email_sent(fn email -> assert recipient?(email, nutritionist) end)

    # ── 3. The nutritionist sees the request and accepts it with a video link ──
    {:ok, view, html} = live(pro_conn, "/nutritionist/appointments")
    assert html =~ "Katerina Journey"
    assert html =~ "First visit — bloating after meals"

    html =
      view
      |> form("form[phx-submit='accept_appointment']")
      |> render_submit(%{"meeting_url" => @meeting_url})

    assert html =~ "Appointment accepted"
    first_appt = Repo.reload!(first_appt)
    assert first_appt.status == "accepted"
    assert first_appt.meeting_url == @meeting_url

    # The client is emailed the confirmation, with the video link.
    run_mailer_jobs()

    assert_email_sent(fn email ->
      assert recipient?(email, client)
      assert email_text(email) =~ @meeting_url
    end)

    # ── 4. The nutritionist invites the booker; the client accepts on the hub ──
    # The booker is not a client yet; their appointment says so and offers the
    # invitation right there.
    html = render_click(view, "edit_appointment", %{"id" => to_string(first_appt.id)})
    assert html =~ "not yet your client"
    refute html =~ "Log measurement"

    html =
      view
      |> element("button[phx-click=invite_booker][phx-value-id='#{first_appt.id}']")
      |> render_click()

    assert html =~ "Invitation sent"

    # The client hears about it without opening the app: an email with a link to
    # answer, and an entry in their notifications.
    run_mailer_jobs()

    assert_email_sent(fn email ->
      assert recipient?(email, client)
      assert email.subject =~ "Dr. Journey Nutri"
      assert email_text(email) =~ "/my-nutritionist"
    end)

    assert "invitation" in notification_types(client)

    {:ok, client_hub, html} = live(client_conn, "/en/my-nutritionist")
    assert html =~ "invited you to connect"
    [invitation] = Professionals.list_pending_invitations_for_client(client.id)

    html = render_click(client_hub, "accept_invitation", %{"id" => to_string(invitation.id)})
    assert html =~ "You now have a nutritionist!"
    assert html =~ "Dr. Journey Nutri"
    # The appointment booked before connecting is on the hub, confirmed, with
    # its video link.
    assert html =~ "Confirmed"
    assert html =~ "Join video call"
    assert html =~ @meeting_url

    assert Professionals.get_assignment(nutritionist.id, client.id)

    {:ok, _view, html} = live(pro_conn, "/nutritionist/clients")
    assert html =~ "Katerina Journey"

    # ── 5. The client fills the questionnaire, before any file exists ──────────
    # The hub offers it straight away — the nutritionist has not started a file.
    assert Professionals.get_client_record_by_user(nutritionist.id, client.id) == nil
    {:ok, _view, html} = live(client_conn, "/en/my-nutritionist")
    assert html =~ "Fill in the questionnaire"

    {:ok, view, html} = live(client_conn, "/en/nutritionist-onboarding/#{nutritionist.id}")
    # Health data: the client is asked for consent before any question.
    assert html =~ "Your consent for health data"
    refute html =~ "Reason for visit"
    html = render_click(view, "grant_clinical_consent")
    assert html =~ "Reason for visit"
    [question] = Onboarding.list_active_questions("client", nutritionist.id)

    view
    |> form("form", %{
      "answers" => %{to_string(question.id) => %{"value_text" => "Bloating and fatigue"}}
    })
    |> render_submit()

    # ── 6. The nutritionist opens the file: personal details ───────────────────
    {:ok, view, _html} = live(pro_conn, "/nutritionist/clients/#{client.id}")
    view |> element("#edit-client-details") |> render_click()

    html =
      view
      |> form("#client-details-form",
        client: %{full_name: "Katerina Journey", phone: "6900000000", date_of_birth: "1988-03-14"}
      )
      |> render_submit()

    assert html =~ "Client saved."
    record = Professionals.get_client_record_by_user(nutritionist.id, client.id)
    assert record.phone == "6900000000"

    # ── 7. Dietary history, condition, and the visit tied to the appointment ───
    {:ok, view, html} = live(pro_conn, "/nutritionist/clients/#{client.id}?tab=record")
    # The client's questionnaire answer is on the file.
    assert html =~ "Bloating and fatigue"

    view |> element("button", "Add dietary history") |> render_click()

    html =
      view
      |> form("#intake-form",
        intake: %{
          sex: "female",
          age: "38",
          height_m: "1.65",
          weight_kg: "74",
          goal: "Settle digestion, lose 6 kg",
          details: %{reason_for_visit: "Bloating after meals"}
        }
      )
      |> render_submit()

    assert html =~ "Dietary history saved."
    intake = Professionals.get_latest_intake(record.id)
    assert intake.goal == "Settle digestion, lose 6 kg"
    # BMI is worked out from the height and weight entered.
    assert_in_delta intake.bmi, 27.2, 0.1

    html = add_condition(view, condition)

    assert html =~ "Journey IBS"
    assert [%{name: "Journey IBS"}] = Professionals.list_client_conditions(record.id)

    {:ok, view, _html} = live(pro_conn, "/nutritionist/clients/#{client.id}")
    view |> element("button", "New visit") |> render_click()

    html =
      view
      |> form("#new-visit-modal form",
        consultation_note: %{
          visit_number: "1",
          visit_date: Date.to_iso8601(Date.add(today, -28)),
          modality: "online",
          appointment_id: "#{first_appt.id}",
          weight_kg: "74",
          waist_cm: "88",
          body: "First consult. Start low-FODMAP trial.",
          todo: "Keep a symptom diary for two weeks"
        }
      )
      |> render_submit()

    assert html =~ "Visit recorded."
    assert html =~ "Linked appointment"
    assert html =~ "Keep a symptom diary for two weeks"

    view |> element("button", "New visit") |> render_click()

    html =
      view
      |> form("#new-visit-modal form",
        consultation_note: %{
          visit_number: "2",
          visit_date: Date.to_iso8601(today),
          modality: "in_person",
          weight_kg: "72.5",
          waist_cm: "86",
          body: "Symptoms improving."
        }
      )
      |> render_submit()

    assert html =~ "Visit recorded."
    assert [_, _] = Professionals.list_consultation_notes(record.id)
    # Two dated weights are enough for the progress trend on the file.
    assert length(Professionals.weight_history(record.id)) >= 2

    # ── 8. Messages, both ways ─────────────────────────────────────────────────
    {:ok, pro_thread, _html} = live(pro_conn, "/nutritionist/clients/#{client.id}?tab=messages")

    pro_thread
    |> form("form[phx-submit='send_message']", %{body: "Welcome — your plan is on the way."})
    |> render_submit()

    # The client's hub, still open from earlier, shows it without a reload —
    # and a thread that is open on screen counts as read.
    assert render(client_hub) =~ "Welcome — your plan is on the way."
    assert Professionals.count_unread_messages_for(client.id) == 0

    {:ok, view, html} = live(client_conn, "/en/my-nutritionist")
    assert html =~ "Welcome — your plan is on the way."

    view
    |> form("form[phx-submit='send_message']", %{body: "Thank you! Can I have oats?"})
    |> render_submit()

    # The reply lands on the nutritionist's open thread the same way.
    assert render(pro_thread) =~ "Thank you! Can I have oats?"
    assert Professionals.unread_counts_by_client(nutritionist.id) == %{}

    assert [%{sender_user_id: pro_id}, %{sender_user_id: client_id}] =
             Professionals.list_messages(nutritionist.id, client.id)

    assert {pro_id, client_id} == {nutritionist.id, client.id}

    # Each side also gets a notification, for when the page is not open.
    assert "message" in notification_types(client)
    assert "message" in notification_types(nutritionist)

    # ── 9. AI draft → review → approve → the client's calendar ─────────────────
    recipe = searchable_recipe(nutritionist, "journey lentil bowl")
    script_plan(recipe, [{today, "Lunch"}, {today, "Dinner"}])

    # The AI draft is started and reviewed on the client's Plan (5-J).
    {:ok, view, _html} = live(pro_conn, "/nutritionist/clients/#{client.id}/plan")

    view
    |> form("#ai-plan-form", %{prompt: "low-FODMAP, no onion"})
    |> render_submit()

    # The draft runs as a background job.
    assert render(view) =~ "Planning…"
    assert_enqueued(worker: NutritionistAgentWorker, args: %{"client_id" => client.id})

    run_draft_job()

    draft = PlanDrafts.get_pending(nutritionist.id, client.id)
    assert draft, "the AI run should leave a draft waiting for review"
    # Nothing reaches the client before the nutritionist approves.
    assert week_meals(client.id, today) == []

    html = render(view)
    assert html =~ "plan-draft-review"
    assert html =~ "journey lentil bowl"

    # A two-meal draft leaves days short of a full plan, so Approve is gated:
    # a plain approve is refused, an explicit "approve anyway" goes through (5-A).
    assert has_element?(view, "#plan-draft-issues")
    html = render_click(view, "draft_approve", %{"id" => to_string(draft.id)})
    assert html =~ "need a look before this draft can be approved"
    assert week_meals(client.id, today) == []

    html = view |> element("#plan-draft-approve") |> render_click()
    assert html =~ "added to the client"
    assert length(week_meals(client.id, today)) == 2
    assert week_meals(nutritionist.id, today) == []

    {:ok, _view, html} =
      client_conn
      |> Phoenix.LiveViewTest.put_connect_params(%{"viewport" => %{"width" => 1280}})
      |> live("/en/calendar")

    assert html =~ "journey lentil bowl"

    # ── 10. The client sees the progress their nutritionist recorded ───────────
    {:ok, _view, html} = live(client_conn, "/en/profile?tab=progress")
    assert html =~ "My progress"
    assert html =~ "Weight"
    assert html =~ "<svg"
    assert html =~ "Your nutritionist now tracks your progress"

    # Consent can be withdrawn as easily as it was given — the recorded
    # measurements then disappear from the client's screen until they agree again.
    {:ok, view, html} = live(client_conn, "/en/my-nutritionist")
    assert html =~ "You agreed to share health data"
    render_click(view, "withdraw_clinical_consent")

    {:ok, view, html} = live(client_conn, "/en/profile?tab=progress")
    assert html =~ "Your consent for health data"
    refute html =~ ~s(phx-click="toggle_series")
    html = render_click(view, "grant_clinical_consent")
    assert html =~ ~s(phx-click="toggle_series")

    # ── 11. Follow-up: booked from the hub, accepted, then cancelled ───────────
    {:ok, view, html} = live(client_conn, "/en/my-nutritionist")
    assert html =~ "Book a session"

    [next_slot | _] = Professionals.available_slots(nutritionist.id, today, Date.add(today, 30))
    refute next_slot == slot
    html = book(view, next_slot, "")
    assert html =~ "Request sent!"

    follow_up = appointment(nutritionist, client, next_slot)

    {:ok, view, _html} = live(pro_conn, "/nutritionist/appointments")
    render_click(view, "accept_appointment", %{"appointment_id" => to_string(follow_up.id)})
    assert Repo.reload!(follow_up).status == "accepted"

    run_mailer_jobs()
    flush_emails()

    {:ok, view, _html} = live(client_conn, "/en/my-nutritionist")
    html = render_click(view, "cancel", %{"id" => to_string(follow_up.id)})
    assert html =~ "Appointment cancelled"
    # A free session: no talk of refunds (2026-12-12).
    assert html =~ "Your nutritionist has been told"
    refute html =~ "No refund applies"
    assert Repo.reload!(follow_up).status == "cancelled"

    # The nutritionist is told, and the slot is bookable again.
    run_mailer_jobs()
    assert_email_sent(fn email -> assert recipient?(email, nutritionist) end)
    assert next_slot in Professionals.available_slots(nutritionist.id, today, Date.add(today, 30))

    # ── 12. The dashboard checklist is done but for the optional two-step login
    # (D-9), so it is one folded line pointing at it ─────────────────────────────
    {:ok, view, _html} = live(pro_conn, "/nutritionist")
    refute has_element?(view, "#setup-checklist[open]")
    assert has_element?(view, ~s(#setup-next-step[href="/users/settings#two-factor"]))

    # ── 13. The client disconnects; the nutritionist loses access to the file ──
    {:ok, view, _html} = live(client_conn, "/en/my-nutritionist")
    html = render_click(view, "unlink_nutritionist")
    assert html =~ "not connected to a nutritionist yet"

    assert {:error, {kind, _}} = live(pro_conn, "/nutritionist/clients/#{client.id}")
    assert kind in [:redirect, :live_redirect]

    {:ok, _view, html} = live(pro_conn, "/nutritionist/clients")
    refute html =~ "Katerina Journey"
  end

  # ── Helpers ──────────────────────────────────────────────────────────────────

  # The booking wizard is a LiveComponent, so it is driven through the DOM.
  defp book(view, slot, notes) do
    date = slot |> NaiveDateTime.to_date() |> Date.to_iso8601()

    view
    |> element(~s|button[phx-click="select_booking_date"][phx-value-date="#{date}"]|)
    |> render_click()

    view
    |> element(
      ~s|button[phx-click="select_booking_slot"][phx-value-at="#{NaiveDateTime.to_iso8601(slot)}"]|
    )
    |> render_click()

    view
    |> element(~s|form[phx-submit="confirm_booking"]|)
    |> render_submit(%{"notes" => notes})
  end

  defp appointment(nutritionist, client, slot) do
    Repo.get_by!(Professionals.Appointment,
      professional_id: nutritionist.id,
      client_id: client.id,
      scheduled_at: slot
    )
  end

  defp run_mailer_jobs, do: Oban.drain_queue(queue: :mailers)

  defp notification_types(user),
    do: user.id |> Mehungry.Notifications.list() |> Enum.map(& &1.type)

  # Runs the queued draft the way the queue would, leaving aside the unrelated
  # recipe jobs (translation, meal roles) the fixture recipe put on the same queue.
  defp run_draft_job do
    worker = inspect(NutritionistAgentWorker)
    Repo.delete_all(from(j in Oban.Job, where: j.queue == "ai_agents" and j.worker != ^worker))
    assert %{success: 1, failure: 0} = Oban.drain_queue(queue: :ai_agents)
  end

  defp flush_emails do
    receive do
      {:email, _} -> flush_emails()
    after
      0 -> :ok
    end
  end

  defp recipient?(email, user),
    do: Enum.any?(email.to, fn {_name, addr} -> addr == user.email end)

  defp email_text(email) do
    attachments = Enum.map_join(email.attachments, "\n", &to_string(&1.data))
    Enum.join([email.text_body, email.html_body, attachments], "\n")
  end

  defp week_meals(user_id, date) do
    monday = Date.beginning_of_week(date)
    History.list_calendar_user_meals(user_id, monday, Date.add(monday, 6))
  end

  # A recipe the planner's vector search can find.
  defp searchable_recipe(owner, title) do
    recipe = recipe_fixture(owner, %{title: title, servings: 2})

    Repo.update_all(
      from(r in Recipe, where: r.id == ^recipe.id),
      set: [embedding: Pgvector.new(EmbeddingClientStub.vector(title))]
    )

    recipe
  end

  # The model searches (so the recipe is "offered"), submits the cells, then ends.
  defp script_plan(recipe, cells) do
    entries =
      Enum.map(cells, fn {date, slot} ->
        %{
          "date" => Date.to_string(date),
          "slot" => slot,
          "recipe_id" => recipe.id,
          "cooking_portions" => 2
        }
      end)

    ScriptedClient.script([
      ScriptedClient.tool_use("search_recipes", %{"query" => recipe.title}),
      ScriptedClient.tool_use("submit_plan", %{"entries" => entries, "rationale" => "A note."}),
      ScriptedClient.end_turn("Done.")
    ])
  end

  # The condition picker is a search box (5-F): type the name, click the match.
  defp add_condition(view, condition) do
    view |> form("#condition-picker form", %{q: condition.name}) |> render_change()

    view
    |> element("#condition-matches button[phx-value-condition_id='#{condition.id}']")
    |> render_click()
  end
end
