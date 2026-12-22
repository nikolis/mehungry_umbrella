defmodule MehungryWeb.NutritionistLive.ClientDetail do
  use MehungryWeb, :live_view

  import MehungryWeb.NutritionistLive.ClientDetailComponents

  require Logger

  alias Mehungry.Professionals
  alias Mehungry.Professionals.{ConsultationNote, ClientIntake}

  @energy_source_fields ~w(height_m weight_kg sex age activity_level)
  alias Mehungry.Accounts
  alias Mehungry.Health
  alias Mehungry.History
  alias Mehungry.Plans, as: PlansCtx
  alias Mehungry.Professionals.Anthropometrics
  alias MehungryWeb.ClientNames
  alias MehungryWeb.DraftKeeper
  alias Mehungry.Progress
  alias Mehungry.AI.Agents.MealPlanCore
  alias Mehungry.ObanWorkers.NutritionistAgentWorker

  alias MehungryWeb.NutritionistLive.{
    AiDraftStatus,
    ClientTimeline,
    PlanAdherence,
    PlanDraftReview,
    PlanHistory
  }

  alias MehungryWeb.NutritionistLive.ClientAccessLog
  alias MehungryWeb.NutritionistLive.ClientDocuments
  alias MehungryWeb.NutritionistLive.ClientLabs
  alias MehungryWeb.MeasurementChart
  alias Mehungry.Professionals.ResearchNotes

  @impl true
  def mount(%{"id" => client_id}, _session, socket) do
    professional_id = socket.assigns.current_user.id
    # A malformed id is just "not found", not a crash.
    client_id_int = parse_id(client_id) || -1

    case Professionals.get_assignment(professional_id, client_id_int) do
      nil ->
        # A past client (P2-04): their file is kept read-only on the record page.
        case Professionals.get_client_record_by_user(professional_id, client_id_int) do
          nil ->
            {:ok,
             socket
             |> put_flash(:error, gettext("Client not found."))
             |> redirect(to: "/nutritionist/clients")}

          record ->
            {:ok,
             socket
             |> put_flash(
               :info,
               gettext("%{name} is no longer your client. Their file is read-only.",
                 name: record.full_name
               )
             )
             |> push_navigate(to: ~p"/nutritionist/records/#{record.id}")}
        end

      _assignment ->
        # The file's access log (D-8); once per clock hour.
        Professionals.log_client_access(professional_id, client_id_int, "opened")

        if connected?(socket) do
          Phoenix.PubSub.subscribe(
            Mehungry.PubSub,
            NutritionistAgentWorker.topic(professional_id)
          )

          Professionals.subscribe_to_messages(professional_id)

          # The client stops sharing a photo (or the link ends) — D-4.
          Phoenix.PubSub.subscribe(Mehungry.PubSub, Progress.photo_shares_topic(professional_id))

          # Start the liveness loop (as the client calendar does): a run killed
          # without a PubSub event would otherwise read "drafting…" forever.
          # Each tick is free unless a draft is running.
          Process.send_after(self(), :ai_liveness, 15_000)
        end

        client = Accounts.get_user!(client_id_int)

        appointments =
          Professionals.list_appointments_for_professional_client(professional_id, client_id_int)

        record = Professionals.get_client_record_by_user(professional_id, client_id_int)

        # Deliberately NOT marked read here: opening the client file to check a
        # weight must not tell the client "seen". The thread is marked read only
        # when the nutritionist actually opens the Messages tab (handle_params).
        unread_count =
          Professionals.count_unread_in_thread(professional_id, client_id_int, professional_id)

        # Where this client's latest AI draft run stands — drafting, or failed
        # and why — from the job table, so a run that ended while the page was
        # closed is still reported on the Planning tab (7-D).
        ai_status = AiDraftStatus.load(professional_id, client_id_int)
        ai_running? = match?(%{state: :running}, ai_status)

        {:ok,
         socket
         |> assign(:client, client)
         |> assign(:client_id, client_id_int)
         |> assign(:appointments, appointments)
         |> assign_packages()
         |> assign(
           :package_services,
           professional_id
           |> Professionals.list_services()
           |> Enum.filter(&(&1.kind == "package"))
         )
         # The client's own zone, when their profile's country gives it (10-D).
         |> assign(:client_tz, Professionals.client_zones([client_id_int])[client_id_int])
         |> assign(:next_session, next_session(appointments))
         # Data only one tab shows is loaded when that tab first opens
         # (`ensure_tab_data/2`); nil = not loaded yet.
         |> assign(:messages, nil)
         |> assign(:ratings, nil)
         |> assign(:meal_plans, nil)
         # The weeks sent to this client (D-5), read with the Plan tab.
         |> assign(plan_history: [], plan_history_open: nil, plan_history_limit: 20)
         # Planned meals marked eaten (D-3), read with the Plan tab.
         |> assign(:plan_adherence, nil)
         |> assign(:timeline, nil)
         # The access log (D-8) is read only when asked for.
         |> assign(:access_log, nil)
         # Progress photos the client shared (D-4): signed URLs, so read only on
         # the live socket, never the dead render.
         |> assign(:shared_photos, [])
         |> assign(:shared_photo, nil)
         |> then(&if(connected?(&1), do: load_shared_photos(&1), else: &1))
         |> assign(:onboarding_answers, nil)
         |> assign(:questionnaire_request, nil)
         |> assign(:clinician_questions, nil)
         |> assign(:clinician_answers, %{})
         |> assign(:all_conditions, nil)
         |> assign(:claim_link, nil)
         |> assign(
           :page_title,
           gettext("Client: %{name}", name: MehungryWeb.ClientNames.name(client, record))
         )
         |> assign(:ai_running, ai_running?)
         |> assign(:ai_status, ai_status)
         |> PlanDraftReview.assign_draft()
         |> assign(:record, record)
         # Documents on the file (D-1), read with the Record tab.
         |> ClientDocuments.allow()
         # Lab values (D-2), read with the Record tab.
         |> ClientLabs.init()
         |> assign(:questionnaire_progress, nil)
         |> assign(:onboarding_locale, Gettext.get_locale(MehungryWeb.Gettext))
         |> assign_conditions(record)
         |> assign(:condition_query, "")
         |> assign(:show_visit_form, false)
         |> assign(:visit_form, nil)
         |> assign(:editing_visit, nil)
         |> assign(:show_client_form, false)
         |> assign(:client_form, nil)
         |> assign(:intake_editing?, false)
         |> assign(:intake_form, nil)
         |> assign(:message_body, "")
         # Where a research note was just put as a draft (P2-10): "message",
         # "plan" or nil — drives the "put it in your own words" reminder.
         |> assign(:note_inserted, nil)
         |> assign(:unread_count, unread_count)
         |> assign(:messages_visible?, false)
         |> assign(:tab, "overview")
         |> assign(:goal_editing?, false)
         |> assign(:target_editing?, false)
         |> assign(:reference_visit, nil)
         |> assign(:plan_week, nil)
         |> load_intake()
         |> load_visits()
         |> load_weight_history()
         |> assign(:food_reminded?, false)
         |> assign(:consent_requested?, false)
         |> assign(:allergies_editing?, false)
         |> assign_food_safety()
         |> assign_summary()}
    end
  end

  @valid_tabs ~w(overview record messages planning timeline)

  # The client file is organised into tabs (`?tab=`), each a distinct job:
  # overview (today's work), record (the clinical file), messages, planning,
  # timeline (everything in one list, read-only — D-10).
  # Opening the Messages tab is the read receipt — the one honest signal that
  # the nutritionist actually looked at the thread (never fired just by loading
  # the file on another tab).
  @impl true
  def handle_params(params, uri, socket) do
    tab = if params["tab"] in @valid_tabs, do: params["tab"], else: "overview"

    socket =
      socket
      |> assign_plan_week(params["week"])
      |> apply_tab(tab)
      |> open_visit_for_appointment(params["log_visit"])
      |> log_shared_photos_view()

    {:noreply, drop_log_visit(socket, params, uri)}
  end

  # The shared photos are on the Overview: showing them is logged (D-4, D-8),
  # at most once an hour, and only on the live socket.
  defp log_shared_photos_view(%{assigns: %{tab: "overview", shared_photos: [_ | _]}} = socket) do
    if connected?(socket), do: log_shared_photos_viewed(socket)
    socket
  end

  defp log_shared_photos_view(socket), do: socket

  defp log_shared_photos_viewed(socket) do
    Professionals.log_client_access(
      socket.assigns.current_user.id,
      socket.assigns.client_id,
      "viewed_shared_photos"
    )
  end

  # Once read, `log_visit` leaves the address, so a reconnect or reload does not
  # open the form again (or reopen a visit already saved).
  defp drop_log_visit(socket, %{"log_visit" => _}, uri) do
    if connected?(socket), do: patch_without_log_visit(socket, uri), else: socket
  end

  defp drop_log_visit(socket, _params, _uri), do: socket

  defp patch_without_log_visit(socket, uri) do
    %URI{path: path, query: query} = URI.parse(uri)
    rest = query |> URI.decode_query() |> Map.delete("log_visit")
    to = if rest == %{}, do: path, else: path <> "?" <> URI.encode_query(rest)
    push_patch(socket, to: to, replace: true)
  end

  # "Log visit" on a Today session (5-E): `?log_visit=<appointment id>` opens the
  # visit form for that meeting — the note already logged for it, else a new one
  # dated and linked to it. Only this client's appointments count (the list is
  # scoped to this professional and client), so a forged id does nothing.
  defp open_visit_for_appointment(socket, nil), do: socket

  defp open_visit_for_appointment(socket, id) do
    with {appt_id, ""} <- Integer.parse(id),
         %{} = appt <- Enum.find(socket.assigns.appointments, &(&1.id == appt_id)) do
      case Enum.find(socket.assigns.visits, &(&1.appointment_id == appt_id)) do
        nil ->
          changeset =
            %ConsultationNote{
              visit_number: next_visit_number(socket.assigns.visits),
              visit_date: MehungryWeb.LocalTime.local_date(appt.scheduled_at, socket.assigns.tz),
              modality: "in_person"
            }
            |> Professionals.change_consultation_note(%{appointment_id: appt.id})
            |> prefill_modality(appt)

          socket
          |> assign(:show_visit_form, true)
          |> assign(:editing_visit, nil)
          |> assign(:reference_visit, reference_visit(socket.assigns.visits, nil))
          |> assign_visit_form(changeset)

        note ->
          socket
          |> assign(:show_visit_form, true)
          |> assign(:editing_visit, note)
          |> assign(:reference_visit, reference_visit(socket.assigns.visits, note))
          |> assign_visit_form(Professionals.change_consultation_note(note))
      end
    else
      _ -> socket
    end
  end

  # ── Planning: the Plan panel's week (worklist P2-05) ──────────────────────────

  # The week the Plan panel shows and fills (`?week=` Monday). Without one: the
  # pending AI draft's week, else this week in the nutritionist's timezone.
  defp assign_plan_week(socket, week_param) do
    week =
      case week_param && Date.from_iso8601(week_param) do
        {:ok, date} -> Date.beginning_of_week(date)
        _ -> default_plan_week(socket)
      end

    if week == socket.assigns.plan_week, do: socket, else: load_plan_week(socket, week)
  end

  defp default_plan_week(socket) do
    case socket.assigns[:plan_draft] do
      %{start_date: %Date{} = start} -> Date.beginning_of_week(start)
      _ -> Date.beginning_of_week(MehungryWeb.LocalTime.today(socket.assigns[:tz]))
    end
  end

  # The week the Plan tab's status line describes (8-H): its meals, whether it
  # was sent, and the client's calorie range.
  defp load_plan_week(socket, week) do
    %{current_user: %{id: professional_id}, client_id: client_id} = socket.assigns
    # Without the client's health-data consent, only the meals this
    # nutritionist planned and the client never changed.
    %{opts: scope} = Professionals.client_calendar_scope(professional_id, client_id)

    days =
      History.week_summary(client_id, week, Gettext.get_locale(MehungryWeb.Gettext), scope)

    planned? = Enum.any?(days, &(&1.items != []))

    socket
    |> assign(:plan_week, week)
    |> assign(:plan_days, days)
    |> assign(
      :plan_delivery,
      if(planned?,
        do: Mehungry.Professionals.PlanDrafts.delivery(professional_id, client_id, week)
      )
    )
    |> assign(:plan_band, Professionals.client_calorie_band(professional_id, client_id))
  end

  defp reload_plan_week(socket),
    do: socket |> assign(:plan_week, nil) |> load_plan_week(socket.assigns.plan_week)

  # Opening the Messages tab is the read receipt — but only on a live socket,
  # never the disconnected HTTP render / link-prefetch / reconnect reload, or it
  # would mark the thread "seen" with no real presence. The write is also skipped
  # when nothing is unread.
  defp apply_tab(socket, "messages") do
    socket =
      socket
      |> ensure_tab_data("messages")
      |> assign(tab: "messages", messages_visible?: true)

    if connected?(socket) and socket.assigns.unread_count > 0 do
      professional_id = socket.assigns.current_user.id
      Professionals.mark_thread_read(professional_id, socket.assigns.client_id, professional_id)
      assign(socket, :unread_count, 0)
    else
      socket
    end
  end

  # The Timeline is read again each time its tab opens, so a visit saved a
  # moment ago on another tab is there. It lists the day's messages without
  # opening the thread, so it is not a read receipt (D-10).
  defp apply_tab(socket, "timeline") do
    socket = assign(socket, tab: "timeline", messages_visible?: false)
    if connected?(socket), do: ClientTimeline.assign_timeline(socket), else: socket
  end

  defp apply_tab(socket, tab),
    do: socket |> ensure_tab_data(tab) |> assign(tab: tab, messages_visible?: false)

  # What only one tab shows, read the first time that tab opens (the Overview,
  # the default, needs none of it). Each stays loaded for the life of the page;
  # the handlers that change it re-read it themselves.
  defp ensure_tab_data(%{assigns: %{messages: nil}} = socket, "messages") do
    %{current_user: %{id: professional_id}, client_id: client_id} = socket.assigns
    assign(socket, :messages, Professionals.list_messages(professional_id, client_id))
  end

  defp ensure_tab_data(%{assigns: %{meal_plans: nil}} = socket, "planning") do
    client_id = socket.assigns.client_id

    socket
    |> assign(:meal_plans, PlansCtx.list_meal_plans_for_user(client_id))
    |> assign(:ratings, Professionals.list_ratings_for_client(client_id))
    |> PlanHistory.assign_history()
    |> PlanAdherence.assign_adherence()
  end

  defp ensure_tab_data(%{assigns: %{clinician_questions: nil}} = socket, "record") do
    %{current_user: %{id: professional_id}, client_id: client_id, record: record} =
      socket.assigns

    socket
    |> ClientDocuments.assign_documents()
    |> ClientLabs.assign_labs()
    |> assign(:onboarding_answers, onboarding_answers(client_id, record))
    # Whether to offer "Send questionnaire": nil once they've started it.
    |> assign(
      :questionnaire_request,
      Professionals.questionnaire_request(professional_id, client_id)
    )
    # Sent / answered, kept in the database so it survives a reload (D-6).
    |> assign(
      :questionnaire_progress,
      Professionals.questionnaire_progress(professional_id, client_id)
    )
    |> assign_clinician_questions()
    # Clinical, each once, the common ones first (5-F).
    |> assign(
      :all_conditions,
      Health.list_client_conditions_options()
      |> MehungryWeb.ConditionNames.localize()
      |> Health.ClinicalConditions.for_picker()
    )
  end

  defp ensure_tab_data(socket, _tab), do: socket

  # ── AI Assist events ──────────────────────────────────────────────────────────

  # Review of the stored AI draft (remove a meal / approve / discard).
  @impl true
  def handle_event(event, params, socket)
      when event in ["draft_remove_entry", "draft_undo_remove", "draft_approve", "draft_discard"] do
    {socket, outcome} = PlanDraftReview.handle_event(event, params, socket)
    # An approved draft is now on the calendar: show it in the Plan panel, and
    # in the weeks sent.
    {:noreply,
     if(outcome == :approved,
       do: socket |> reload_plan_week() |> PlanHistory.assign_history(),
       else: socket
     )}
  end

  # The weeks sent to this client: read one, reopen one as a draft (D-5).
  def handle_event("plan_history_" <> _ = event, params, socket),
    do: {:noreply, PlanHistory.handle_event(event, params, socket)}

  def handle_event("timeline_" <> _ = event, params, socket),
    do: {:noreply, ClientTimeline.handle_event(event, params, socket)}

  def handle_event("access_log_" <> _ = event, params, socket),
    do: {:noreply, ClientAccessLog.handle_event(event, params, socket)}

  # Documents on the file (D-1).
  def handle_event("documents_" <> _ = event, params, socket),
    do: {:noreply, ClientDocuments.handle_event(event, params, socket)}

  # Lab values (D-2).
  def handle_event("labs_" <> _ = event, params, socket),
    do: {:noreply, ClientLabs.handle_event(event, params, socket)}

  # ── Progress photos the client shared (D-4) ──────────────────────────────────

  # The id comes from the page; `Progress` re-checks the assignment, the
  # consent and the share for this professional and client.
  def handle_event("open_shared_photo", %{"id" => id}, socket) do
    %{current_user: %{id: professional_id}, client_id: client_id} = socket.assigns

    result =
      case parse_id(id) do
        nil ->
          {:error, :not_found}

        photo_id ->
          Progress.shared_photo_url_for_professional(professional_id, client_id, photo_id)
      end

    case result do
      {:ok, url} ->
        socket = load_shared_photos(socket)
        log_shared_photos_viewed(socket)
        photo = Enum.find(socket.assigns.shared_photos, &(&1.id == parse_id(id)))
        {:noreply, assign(socket, :shared_photo, photo && %{photo | url: url})}

      {:error, _} ->
        {:noreply,
         socket
         |> load_shared_photos()
         |> put_flash(:error, gettext("This photo is no longer shared."))}
    end
  end

  def handle_event("close_shared_photo", _params, socket),
    do: {:noreply, assign(socket, :shared_photo, nil)}

  # ── Messages ────────────────────────────────────────────────────────────────────

  @impl true
  def handle_event("send_message", %{"body" => body}, socket) do
    professional_id = socket.assigns.current_user.id
    client_id = socket.assigns.client_id

    case Professionals.send_message(professional_id, client_id, professional_id, body) do
      {:ok, message} ->
        {:noreply,
         socket
         |> assign(:messages, append_message(socket.assigns.messages, message))
         |> assign(:message_body, "")}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, gettext("Message can't be empty."))}
    end
  end

  # ── Health conditions (structured client↔condition link) ────────────────────────

  @impl true
  def handle_event("add_condition", %{"condition_id" => ""}, socket), do: {:noreply, socket}

  def handle_event("save_clinician_answers", params, socket) do
    case ensure_record(socket) do
      {:ok, socket, record} ->
        {:ok, _} =
          Mehungry.Onboarding.upsert_answers(
            "professional_client",
            record.id,
            Map.get(params, "answers", %{}),
            socket.assigns.clinician_questions
          )

        {:noreply,
         socket
         |> assign_clinician_questions()
         |> put_flash(:info, gettext("Saved. The client doesn't see these."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not save. Please try again."))}
    end
  end

  def handle_event("condition_search", %{"q" => q}, socket),
    do: {:noreply, assign(socket, :condition_query, String.slice(q, 0, 80))}

  def handle_event("add_condition", %{"condition_id" => condition_id}, socket) do
    # A condition attaches to the client record; create it lazily if this is the
    # first thing recorded for the client.
    case ensure_record(socket) do
      {:ok, socket, record} ->
        Professionals.add_client_condition(record.id, condition_id)

        {:noreply,
         socket
         |> assign_conditions(record)
         |> refresh_pregnancy()
         |> assign(:condition_query, "")
         |> put_flash(:info, gettext("Condition added."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not add the condition."))}
    end
  end

  # The client's dietary phase (P2-05): AI drafts leave out what it excludes.
  def handle_event("set_dietary_phase", %{"phase" => phase}, socket) do
    phase = if phase == "", do: nil, else: phase

    with {:ok, socket, record} <- ensure_record(socket),
         {:ok, record} <- Professionals.set_dietary_phase(record, phase) do
      {:noreply,
       socket
       |> assign(:record, record)
       # The summary shows the phase (the pregnancy card's GDM button, 8-G).
       |> assign_summary()
       |> assign_food_safety()
       |> PlanDraftReview.assign_draft()
       |> put_flash(:info, gettext("Dietary phase saved. New AI drafts follow it."))}
    else
      _ -> {:noreply, put_flash(socket, :error, gettext("Could not save the dietary phase."))}
    end
  end

  # The pregnancy card's "Apply the GDM phase" (8-G).
  def handle_event("apply_gdm_phase", _params, socket) do
    handle_event("set_dietary_phase", %{"phase" => "gestational_diabetes"}, socket)
  end

  def handle_event("save_nutrient_limits", %{"limits" => params}, socket) do
    with {:ok, socket, record} <- ensure_record(socket),
         {:ok, record} <- Professionals.set_nutrient_limits(record, params) do
      {:noreply,
       socket
       |> assign(:record, record)
       |> put_flash(
         :info,
         gettext("Limits saved. AI drafts aim within them; the Plan flags days over.")
       )}
    else
      _ -> {:noreply, put_flash(socket, :error, gettext("Could not save the limits."))}
    end
  end

  def handle_event("remove_condition", %{"id" => condition_id}, socket) do
    case socket.assigns.record do
      nil ->
        {:noreply, socket}

      record ->
        Professionals.remove_client_condition(record.id, condition_id)

        {:noreply,
         socket
         |> assign_conditions(record)
         |> refresh_pregnancy()
         |> put_flash(:info, gettext("Condition removed."))}
    end
  end

  # A saved research note goes into a message or the AI plan brief only when the
  # nutritionist picks it (P2-10), and only as an editable draft — nothing is
  # sent. The reminder asks them to put it in their own words first.
  def handle_event("use_note", %{"id" => id, "to" => to}, socket)
      when to in ["message", "plan"] do
    case ResearchNotes.get_note(socket.assigns.current_user.id, id) do
      nil ->
        {:noreply, socket}

      %{} = note when to == "plan" ->
        # The AI brief is on the Plan (5-J): open it there with the note in.
        brief = append_draft("", String.trim(note.body || ""), "plan") |> String.slice(0, 1000)

        {:noreply,
         push_navigate(socket,
           to: ~p"/nutritionist/clients/#{socket.assigns.client_id}/plan?#{[brief: brief]}"
         )}

      note ->
        text = String.trim(note.body || "")

        {:noreply,
         socket
         |> assign(:message_body, append_draft(socket.assigns[:message_body], text, to))
         |> assign(:note_inserted, to)
         |> push_patch(to: ~p"/nutritionist/clients/#{socket.assigns.client_id}?tab=messages")}
    end
  end

  def handle_event("dismiss_note_hint", _params, socket),
    do: {:noreply, assign(socket, :note_inserted, nil)}

  # ── Client details (record PII) ─────────────────────────────────────────────────

  # Edit the record's PII in place, creating the record first if needed — the
  # platform user is implied by the client being viewed, so there is no picker.
  @impl true
  def handle_event("edit_client_details", _params, socket) do
    case ensure_record(socket) do
      {:ok, socket, record} ->
        {:noreply,
         socket
         |> assign(:show_client_form, true)
         |> assign(
           :client_form,
           to_form(
             Professionals.change_client_record(
               without_placeholder(record),
               name_prefill(socket.assigns.client, record)
             ),
             as: :client
           )
         )}

      {:error, reason} ->
        Logger.error("Could not open client record: #{inspect(reason)}")

        {:noreply,
         put_flash(socket, :error, gettext("Could not open the record. Please try again."))}
    end
  end

  @impl true
  def handle_event("validate_client_details", %{"client" => params}, socket) do
    changeset =
      socket.assigns.record
      |> Professionals.change_client_record(params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :client_form, to_form(changeset, as: :client))}
  end

  @impl true
  def handle_event("save_client_details", %{"client" => params}, socket) do
    case Professionals.update_client_record(socket.assigns.record, params) do
      {:ok, record} ->
        {:noreply,
         socket
         |> assign(:record, record)
         |> assign(:show_client_form, false)
         |> put_flash(:info, gettext("Client saved."))}

      {:error, changeset} ->
        {:noreply, assign(socket, :client_form, to_form(changeset, as: :client))}
    end
  end

  @impl true
  def handle_event("cancel_client_details", _params, socket) do
    {:noreply, assign(socket, :show_client_form, false)}
  end

  # ── Assign a saved plan to THIS client's calendar ───────────────────────────────

  # ── Visit (consultation note) events ────────────────────────────────────────────

  @impl true
  def handle_event("new_visit", _params, socket) do
    changeset =
      Professionals.change_consultation_note(%ConsultationNote{
        visit_number: next_visit_number(socket.assigns.visits),
        visit_date: MehungryWeb.LocalTime.today(socket.assigns.tz),
        modality: "in_person"
      })

    {:noreply,
     socket
     |> assign(:show_visit_form, true)
     |> assign(:editing_visit, nil)
     |> assign(:reference_visit, reference_visit(socket.assigns.visits, nil))
     |> assign_visit_form(changeset)}
  end

  # Reopen an existing visit in the same modal, prefilled. The note is looked up
  # in the already-loaded (ownership-scoped) list, so a forged id is a no-op.
  @impl true
  def handle_event("edit_visit", %{"id" => id}, socket) do
    case find_visit(socket, id) do
      nil ->
        {:noreply, socket}

      note ->
        {:noreply,
         socket
         |> assign(:show_visit_form, true)
         |> assign(:editing_visit, note)
         |> assign(:reference_visit, reference_visit(socket.assigns.visits, note))
         |> assign_visit_form(Professionals.change_consultation_note(note))}
    end
  end

  @impl true
  def handle_event("delete_visit", %{"id" => id}, socket) do
    case find_visit(socket, id) do
      nil ->
        {:noreply, socket}

      note ->
        {:ok, _} = Professionals.delete_consultation_note(note)

        {:noreply,
         socket
         |> load_visits()
         |> load_weight_history()
         |> assign_summary()
         |> put_flash(:info, gettext("Visit deleted."))}
    end
  end

  @impl true
  def handle_event("cancel_visit", _params, socket) do
    {:noreply, socket |> assign(:show_visit_form, false) |> assign(:editing_visit, nil)}
  end

  @impl true
  def handle_event("validate_visit", %{"consultation_note" => params} = payload, socket) do
    changeset =
      (socket.assigns.editing_visit || %ConsultationNote{})
      |> Professionals.change_consultation_note(params)
      |> Map.put(:action, :validate)
      |> prefill_from_appointment(
        payload["_target"],
        socket.assigns.appointments,
        socket.assigns.tz
      )

    {:noreply, assign_visit_form(socket, changeset)}
  end

  @impl true
  def handle_event("send_questionnaire", _params, socket) do
    %{current_user: %{id: professional_id}, client_id: client_id} = socket.assigns

    # One a day at most: each one is a notification and an email to the client.
    if socket.assigns.questionnaire_request &&
         not questionnaire_sent_recently?(socket.assigns.questionnaire_progress) do
      Professionals.request_questionnaire(professional_id, client_id)

      {:noreply,
       socket
       |> assign(
         :questionnaire_progress,
         Professionals.questionnaire_progress(professional_id, client_id)
       )
       |> put_flash(:info, gettext("Questionnaire sent — they'll get an email with the link."))}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("save_visit", %{"consultation_note" => params}, socket) do
    case socket.assigns.editing_visit do
      nil -> create_visit(params, socket)
      note -> update_visit(note, params, socket)
    end
  end

  # ── Progress dashboard ──────────────────────────────────────────────────────────

  @impl true
  def handle_event("select_metric", %{"metric" => metric}, socket) do
    context = socket.assigns.measurement_context

    {:noreply,
     socket
     |> assign(:selected_metric, metric)
     |> assign(
       :progress_chart_svg,
       MeasurementChart.chart_svg(socket.assigns.measurement_history, metric, context)
     )
     |> assign(
       :progress_table,
       MeasurementChart.table_rows(socket.assigns.measurement_history, metric)
     )
     |> assign(:progress_legend, MeasurementChart.legend_items(context, metric))
     # One metric selection drives the page — the shared journal (when present)
     # follows it where its data allows.
     |> load_shared_journal()}
  end

  # ── Intake (dietary history) events ─────────────────────────────────────────────

  @impl true
  # "Fill in the pregnancy details" (9-A): the intake form opens with what the
  # client said already in it — weeks, or breastfeeding — to check and save.
  def handle_event("fill_reported_pregnancy", _params, socket) do
    case {ensure_record(socket), socket.assigns.reported_pregnancy} do
      {{:ok, socket, record}, %{} = reported} ->
        intake = socket.assigns.latest_intake || %ClientIntake{professional_client_id: record.id}

        prefill =
          case reported do
            %{status: "breastfeeding"} -> %{"breastfeeding" => "true"}
            %{weeks: w} when is_integer(w) -> %{"pregnancy_weeks" => w}
            _ -> %{}
          end

        {:noreply,
         socket
         |> assign(:intake, intake)
         |> assign(:selected_intake_id, intake.id)
         |> assign(:intake_editing?, true)
         |> assign(
           :intake_form,
           to_form(Professionals.change_intake(intake, prefill), as: :intake)
         )
         |> to_record_tab()}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("dismiss_reported_pregnancy", _params, socket) do
    with %{record: %{} = record, reported_pregnancy: %{key: key}} <- socket.assigns,
         {:ok, record} <- Professionals.dismiss_reported_pregnancy(record, key) do
      {:noreply, socket |> assign(:record, record) |> refresh_pregnancy()}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("edit_intake", _params, socket) do
    case ensure_record(socket) do
      {:ok, socket, record} ->
        # Edit always targets the latest assessment, never a browsed historical
        # row — so the form (which reads `@intake`) is pointed back at it.
        intake = socket.assigns.latest_intake || %ClientIntake{professional_client_id: record.id}

        {:noreply,
         socket
         |> assign(:intake, intake)
         |> assign(:selected_intake_id, intake.id)
         |> assign(:intake_editing?, true)
         |> assign(:intake_form, to_form(new_intake_changeset(intake, record), as: :intake))
         |> to_record_tab()}

      {:error, reason} ->
        Logger.error("Could not start editing intake: #{inspect(reason)}")

        {:noreply,
         put_flash(socket, :error, gettext("Could not start editing. Please try again."))}
    end
  end

  @impl true
  def handle_event("validate_intake", %{"intake" => params} = payload, socket) do
    changeset =
      (socket.assigns.intake || %ClientIntake{})
      |> Professionals.change_intake(params)
      |> Map.put(:action, :validate)
      |> recompute_energy(payload["_target"])

    {:noreply, assign(socket, :intake_form, to_form(changeset, as: :intake))}
  end

  # Start a NEW assessment: a fresh intake dated today, prefilled from the latest
  # so the nutritionist adjusts what changed rather than re-entering a stable
  # history. `@intake` has no id → `save_intake` creates a second assessment,
  # keeping the prior one as history.
  @impl true
  def handle_event("new_assessment", _params, socket) do
    case ensure_record(socket) do
      {:ok, socket, record} ->
        fresh = prefilled_assessment(socket.assigns.latest_intake, record)

        {:noreply,
         socket
         |> assign(:intake, fresh)
         |> assign(:selected_intake_id, nil)
         |> assign(:intake_editing?, true)
         |> assign(:intake_form, to_form(Professionals.change_intake(fresh), as: :intake))}

      {:error, reason} ->
        Logger.error("Could not start a new assessment: #{inspect(reason)}")

        {:noreply,
         put_flash(socket, :error, gettext("Could not start a new assessment. Please try again."))}
    end
  end

  # View a past assessment read-only (only the latest is editable).
  @impl true
  def handle_event("select_assessment", %{"id" => id}, socket) do
    id = parse_id(id)

    case Enum.find(socket.assigns.intakes, &(&1.id == id)) do
      nil ->
        {:noreply, socket}

      intake ->
        {:noreply,
         socket
         |> assign(:intake_editing?, false)
         |> assign(:intake, intake)
         |> assign(:selected_intake_id, id)}
    end
  end

  @impl true
  def handle_event("cancel_intake", _params, socket) do
    {:noreply, socket |> assign(:intake_editing?, false) |> load_intake()}
  end

  @impl true
  def handle_event("save_intake", %{"intake" => params}, socket) do
    case ensure_record(socket) do
      {:ok, socket, record} ->
        attrs = Map.put(params, "professional_client_id", record.id)

        result =
          case socket.assigns.intake do
            %ClientIntake{id: id} when not is_nil(id) ->
              Professionals.update_intake(socket.assigns.intake, attrs)

            _ ->
              Professionals.create_intake(attrs)
          end

        case result do
          {:ok, _intake} ->
            {:noreply,
             socket
             |> DraftKeeper.clear(intake_draft_key(socket.assigns))
             |> assign(:intake_editing?, false)
             # Ticking gestational diabetes on the intake links the GDM
             # condition (create_intake/update_intake): show its chip now,
             # not after a reload.
             |> assign_conditions(record)
             |> load_intake()
             |> load_weight_history()
             |> assign_summary()
             |> assign_food_safety()
             |> PlanDraftReview.assign_draft()
             |> put_flash(:info, gettext("Dietary history saved."))}

          {:error, changeset} ->
            {:noreply, assign(socket, :intake_form, to_form(changeset, as: :intake))}
        end

      {:error, reason} ->
        Logger.error("Could not save dietary history: #{inspect(reason)}")

        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Could not save the dietary history. Please try again.")
         )}
    end
  end

  # ── Inline goal edit (summary strip) ────────────────────────────────────────────

  # The goal is one sentence — editing it inline on its summary card beats
  # opening the whole 40-field intake form. Saves onto the latest intake,
  # lazily creating the record (and a goal-only intake) on first use.
  @impl true
  def handle_event("edit_goal", _params, socket) do
    {:noreply, assign(socket, :goal_editing?, true)}
  end

  @impl true
  def handle_event("cancel_goal", _params, socket) do
    {:noreply, assign(socket, :goal_editing?, false)}
  end

  @impl true
  # ── Food & safety card (the client's food preferences + your notes) ─────────

  def handle_event("remind_food_prefs", _params, socket) do
    Professionals.request_food_preferences(
      socket.assigns.current_user.id,
      socket.assigns.client_id
    )

    {:noreply, assign(socket, :food_reminded?, true)}
  end

  # The link a client with no login yet opens to take over their account (5-D).
  # Earlier links keep working until they claim.
  def handle_event("get_claim_link", _params, socket), do: claim_link(socket, [])

  # A link that went to the wrong person: every earlier link stops working and
  # a fresh one is shown.
  def handle_event("reset_claim_links", _params, socket) do
    case claim_link(socket, revoke: true) do
      {:noreply, %{assigns: %{claim_link: link}} = socket} when is_binary(link) ->
        {:noreply,
         put_flash(socket, :info, gettext("Earlier links no longer work. Here is a new one."))}

      other ->
        other
    end
  end

  def handle_event("request_consent", _params, socket) do
    case Professionals.request_clinical_consent(
           socket.assigns.current_user.id,
           socket.assigns.client_id
         ) do
      {:error, :already_granted} ->
        {:noreply, socket |> assign_food_safety() |> PlanAdherence.assign_adherence()}

      {:error, :recently_requested} ->
        {:noreply, assign(socket, :consent_requested?, true)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not send the request."))}

      _ ->
        {:noreply, assign(socket, :consent_requested?, true)}
    end
  end

  def handle_event("edit_allergies", _params, socket),
    do: {:noreply, assign(socket, :allergies_editing?, true)}

  def handle_event("cancel_allergies", _params, socket),
    do: {:noreply, assign(socket, :allergies_editing?, false)}

  def handle_event("save_allergies", params, socket) do
    allergies = Map.get(params, "allergies", %{})

    with {:ok, socket, record} <- ensure_record(socket),
         {:ok, record} <- Professionals.set_client_allergies(record, allergies) do
      {:noreply,
       socket
       |> assign(:record, record)
       |> assign(:allergies_editing?, false)
       |> assign_food_safety()
       |> PlanDraftReview.assign_draft()
       |> put_flash(:info, gettext("Allergies saved. AI drafts keep them out."))}
    else
      _ -> {:noreply, put_flash(socket, :error, gettext("Could not save the allergies."))}
    end
  end

  # 6-A: a suggestion from free text or the client's answers, confirmed or dismissed.
  def handle_event("confirm_allergy", %{"key" => key} = params, socket),
    do:
      allergy_suggestion(
        socket,
        &Professionals.confirm_allergy_suggestion(&1, key, params["text"]),
        gettext("Added to the allergies you recorded.")
      )

  def handle_event("dismiss_allergy", %{"key" => key}, socket),
    do:
      allergy_suggestion(
        socket,
        &Professionals.dismiss_allergy_suggestion(&1, key),
        gettext("Suggestion dismissed. AI drafts no longer keep it out.")
      )

  def handle_event("restore_allergy", %{"key" => key}, socket),
    do:
      allergy_suggestion(
        socket,
        &Professionals.restore_allergy_suggestion(&1, key),
        gettext("Suggestion restored. AI drafts keep it out again.")
      )

  def handle_event("add_food_note", %{"food_note" => params}, socket) do
    attrs =
      case params["target"] do
        id when id in [nil, ""] -> %{"kind" => "note", "text" => params["text"]}
        "avoid_hard" -> %{"kind" => "avoid", "strength" => "hard", "text" => params["text"]}
        "avoid_soft" -> %{"kind" => "avoid", "strength" => "soft", "text" => params["text"]}
        id -> %{"kind" => "limit", "preference_food_id" => id, "text" => params["text"]}
      end

    case Professionals.add_client_food_note(
           socket.assigns.current_user.id,
           socket.assigns.client_id,
           attrs
         ) do
      {:ok, _note} ->
        {:noreply,
         socket
         |> assign(
           :record,
           Professionals.get_client_record_by_user(
             socket.assigns.current_user.id,
             socket.assigns.client_id
           )
         )
         |> assign_food_safety()
         # What the draft review checks may have changed (5-B).
         |> PlanDraftReview.assign_draft()}

      {:error, _} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Write a note, pick a food to limit, or name the foods to avoid.")
         )}
    end
  end

  def handle_event("delete_food_note", %{"id" => id}, socket) do
    Professionals.delete_client_food_note(socket.assigns.current_user.id, parse_id(id) || -1)
    {:noreply, assign_food_safety(socket)}
  end

  # Packages (C-4). The context checks the service and the client are the
  # signed-in nutritionist's own; ids from the browser choose nothing else.
  def handle_event("add_package", params, socket) do
    case Professionals.add_client_package(
           socket.assigns.current_user.id,
           socket.assigns.client_id,
           Map.take(params, ["professional_service_id", "sessions_total"])
         ) do
      {:ok, _package} ->
        {:noreply, socket |> reload_packages() |> put_flash(:info, gettext("Package added."))}

      {:error, %Ecto.Changeset{}} ->
        {:noreply,
         put_flash(socket, :error, gettext("Enter the number of sessions, from 1 to 200."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Package not found."))}
    end
  end

  def handle_event("remove_package", %{"id" => id}, socket) do
    case Professionals.remove_client_package(socket.assigns.current_user.id, id) do
      {:ok, _package} ->
        {:noreply, socket |> reload_packages() |> put_flash(:info, gettext("Package removed."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Package not found."))}
    end
  end

  def handle_event("save_goal", %{"goal" => goal}, socket) do
    with {:ok, socket, record} <- ensure_record(socket),
         {:ok, _intake} <- upsert_goal(socket.assigns.latest_intake, record, goal) do
      {:noreply,
       socket
       |> assign(:goal_editing?, false)
       |> load_intake()
       |> assign_summary()
       |> put_flash(:info, gettext("Goal saved."))}
    else
      {:error, reason} ->
        Logger.error("Could not save goal: #{inspect(reason)}")

        {:noreply,
         put_flash(socket, :error, gettext("Could not save the goal. Please try again."))}
    end
  end

  # ── Inline calorie-target edit (summary strip) ──────────────────────────────────

  # The prescribed daily target, set only when the nutritionist chooses to differ
  # from the estimated TDEE. Same inline pattern as the goal; saving it blank
  # clears the prescription, so planning falls back to TDEE.
  @impl true
  def handle_event("edit_target", _params, socket) do
    {:noreply, assign(socket, :target_editing?, true)}
  end

  @impl true
  def handle_event("cancel_target", _params, socket) do
    {:noreply, assign(socket, :target_editing?, false)}
  end

  @impl true
  def handle_event("save_target", %{"target_kcal" => _} = params, socket) do
    # The macro split (C-8) saves with the kcal target. A page opened before the
    # deploy sends only `target_kcal`; the split is then left as it is.
    attrs = Map.take(params, ~w(target_kcal target_protein_pct target_carbs_pct target_fat_pct))

    with {:ok, socket, record} <- ensure_record(socket),
         {:ok, _intake} <- upsert_intake(socket.assigns.latest_intake, record, attrs) do
      {:noreply,
       socket
       |> assign(:target_editing?, false)
       |> load_intake()
       |> assign_summary()
       |> put_flash(:info, gettext("Calorie target saved."))}
    else
      {:error, %Ecto.Changeset{errors: errors}} ->
        message =
          if Enum.any?(
               [:target_protein_pct, :target_carbs_pct, :target_fat_pct],
               &Keyword.has_key?(errors, &1)
             ),
             do: gettext("The three percentages must be between 1 and 98 and add up to 100."),
             else: gettext("Enter a calorie target between 1 and 20,000 kcal.")

        {:noreply, put_flash(socket, :error, message)}

      {:error, reason} ->
        Logger.error("Could not save calorie target: #{inspect(reason)}")

        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Could not save the calorie target. Please try again.")
         )}
    end
  end

  defp upsert_goal(intake, record, goal), do: upsert_intake(intake, record, %{"goal" => goal})

  # One-field write onto the latest intake, creating a minimal intake when the
  # client has none yet.
  defp upsert_intake(%ClientIntake{id: id} = intake, _record, attrs) when not is_nil(id),
    do: Professionals.update_intake(intake, attrs)

  defp upsert_intake(_intake, record, attrs),
    do: Professionals.create_intake(Map.put(attrs, "professional_client_id", record.id))

  defp create_visit(params, socket) do
    case ensure_record(socket) do
      {:ok, socket, record} ->
        attrs = Map.put(params, "professional_client_id", record.id)

        case Professionals.create_consultation_note(attrs) do
          {:ok, _note} ->
            {:noreply,
             socket
             |> close_visit_form()
             |> put_flash(:info, gettext("Visit recorded."))}

          {:error, changeset} ->
            {:noreply, assign_visit_form(socket, changeset)}
        end

      {:error, reason} ->
        Logger.error("Could not save visit: #{inspect(reason)}")

        {:noreply,
         put_flash(socket, :error, gettext("Could not save the visit. Please try again."))}
    end
  end

  defp update_visit(note, params, socket) do
    case Professionals.update_consultation_note(note, params) do
      {:ok, _note} ->
        {:noreply,
         socket
         |> close_visit_form()
         |> put_flash(:info, gettext("Visit updated."))}

      {:error, changeset} ->
        {:noreply, assign_visit_form(socket, changeset)}
    end
  end

  # Only reached after a successful save, so the visit's kept draft goes too.
  defp close_visit_form(socket) do
    socket
    |> DraftKeeper.clear(visit_draft_key(socket.assigns))
    |> assign(:show_visit_form, false)
    |> assign(:editing_visit, nil)
    |> load_visits()
    |> load_weight_history()
    |> assign_summary()
  end

  defp find_visit(socket, id) do
    id = parse_id(id)
    Enum.find(socket.assigns.visits, &(&1.id == id))
  end

  # Highest existing number + 1, not count + 1 — deleting a middle visit must
  # never produce a duplicate "Visit N" (the numbers are the nutritionist's own
  # vocabulary: "as we discussed in visit 3…").
  defp next_visit_number(visits) do
    visits
    |> Enum.map(& &1.visit_number)
    |> Enum.reject(&is_nil/1)
    |> Enum.max(fn -> 0 end)
    |> Kernel.+(1)
  end

  # The visit shown as reference beside the form: the latest visit when
  # creating, the latest *earlier* visit when editing — the comparison is
  # against what came before, never the visit being edited.
  defp reference_visit(visits, nil), do: newest_visit(visits)

  defp reference_visit(visits, editing) do
    edited_date = editing.visit_date || ~D[9999-12-31]

    visits
    |> Enum.reject(&(&1.id == editing.id))
    |> Enum.filter(&(Date.compare(&1.visit_date || ~D[0001-01-01], edited_date) != :gt))
    |> newest_visit()
  end

  # Lazily create the client's ProfessionalClient record on the first visit.
  defp allergy_suggestion(socket, update, message) do
    with {:ok, socket, record} <- ensure_record(socket),
         {:ok, record} <- update.(record) do
      {:noreply,
       socket
       |> assign(:record, record)
       |> assign_food_safety()
       |> PlanDraftReview.assign_draft()
       |> put_flash(:info, message)}
    else
      _ -> {:noreply, put_flash(socket, :error, gettext("Could not save the allergies."))}
    end
  end

  # An older file may hold a login-less client's internal stand-in address; the
  # edit form shows it as empty (6-D).
  # A file named by an email (9-F): the name field starts from the account —
  # its name or the alias on its profile — else empty, never the email.
  defp name_prefill(client, record) do
    if ClientNames.missing?(client, record) do
      profile = Mehungry.Accounts.get_user_profile_by_user_id(client.id)
      alias_name = profile && profile.alias

      %{"full_name" => if(is_binary(alias_name) and alias_name != "", do: alias_name, else: "")}
    else
      %{}
    end
  end

  defp without_placeholder(%{email: email} = record) do
    if Mehungry.Accounts.placeholder_email?(email), do: %{record | email: nil}, else: record
  end

  defp ensure_record(%{assigns: %{record: nil}} = socket) do
    case Professionals.ensure_client_record(socket.assigns.current_user.id, socket.assigns.client) do
      {:ok, record} -> {:ok, assign(socket, :record, record), record}
      {:error, changeset} -> {:error, changeset}
    end
  end

  defp ensure_record(socket), do: {:ok, socket, socket.assigns.record}

  # The client's own food answers are shown (and used by AI drafts) only with
  # their health-data consent; the nutritionist's notes are theirs either way.
  defp assign_food_safety(socket) do
    client_id = socket.assigns.client_id
    consent? = MehungryWeb.ClinicalConsent.granted?(client_id)
    summary = if consent?, do: Accounts.food_preferences_summary(client_id)

    condition_avoids =
      if summary && summary.love != [] do
        Enum.map(socket.assigns.conditions, fn c ->
          {c.name,
           c.id |> Health.ingredients_for_condition("avoid") |> Enum.map(& &1.ingredient.name)}
        end)
      else
        []
      end

    socket
    |> assign(:food_consent?, consent?)
    |> assign(:food_summary, summary)
    |> assign(
      :food_allergies,
      Professionals.client_allergies(socket.assigns.current_user.id, client_id)
    )
    |> assign(
      :food_notes,
      Professionals.list_client_food_notes(socket.assigns.record && socket.assigns.record.id)
    )
    |> assign(
      :food_conflicts,
      summary
      |> MehungryWeb.FoodPreferencesComponents.conflicts(condition_avoids)
      |> add_phase_conflicts(summary, socket.assigns.record)
    )
  end

  # A loved food the client's dietary phase leaves out (P2-06): flagged like a
  # condition conflict, since AI drafts will no longer offer it.
  defp add_phase_conflicts(conflicts, nil, _record), do: conflicts
  defp add_phase_conflicts(conflicts, _summary, nil), do: conflicts
  defp add_phase_conflicts(conflicts, _summary, %{dietary_phase: nil}), do: conflicts

  defp add_phase_conflicts(conflicts, summary, %{dietary_phase: phase}) do
    label = dietary_phase_label(phase)

    for food <- summary.love,
        Enum.any?(
          [food.label_en | food.match_terms],
          &Mehungry.Professionals.DietaryPhase.excludes?(phase, &1)
        ),
        reduce: conflicts do
      acc -> Map.update(acc, food.id, [label], &Enum.uniq(&1 ++ [label]))
    end
  end

  defp client_conditions(nil), do: []

  defp client_conditions(record),
    do:
      record.id |> Professionals.list_client_conditions() |> MehungryWeb.ConditionNames.localize()

  # The client's conditions plus the nutritionist's own saved findings for
  # them (P2-10).
  # What the client said in the questionnaire about pregnancy (9-A), while the
  # file doesn't record it yet — shown as a suggestion to fill it in.
  defp unrecorded_pregnancy(nil, _intake), do: nil

  defp unrecorded_pregnancy(record, intake) do
    case Professionals.reported_pregnancy(record.id) do
      %{status: "breastfeeding"} = reported ->
        if intake && intake.breastfeeding, do: nil, else: reported

      %{status: "pregnant"} = reported ->
        recorded? =
          intake &&
            (is_integer(intake.pregnancy_weeks) or intake.pregnancy_trimester in [1, 2, 3] or
               not is_nil(intake.due_date))

        if recorded?, do: nil, else: reported

      _ ->
        nil
    end
  end

  # The intake form lives on the Record tab: opened from the Overview's
  # Pregnancy card or a suggestion, the page goes there (9-A).
  defp to_record_tab(%{assigns: %{tab: "record"}} = socket), do: socket

  defp to_record_tab(socket),
    do: push_patch(socket, to: ~p"/nutritionist/clients/#{socket.assigns.client_id}?tab=record")

  # A gestational-diabetes condition switches pregnancy mode on or off (9-A):
  # the summary, energy and chart are recomputed from the re-read intake.
  defp refresh_pregnancy(socket) do
    socket
    |> load_intake()
    |> load_weight_history()
    |> assign_summary()
  end

  defp assign_conditions(socket, record) do
    conditions = client_conditions(record)

    notes =
      ResearchNotes.list_for_user_and_conditions(
        socket.assigns.current_user.id,
        Enum.map(conditions, & &1.id)
      )

    papers =
      Mehungry.Professionals.SavedPapers.list_for_user_and_conditions(
        socket.assigns.current_user.id,
        Enum.map(conditions, & &1.id)
      )

    socket
    |> assign(:conditions, conditions)
    |> assign(:research_notes, notes)
    |> assign(:research_papers, papers)
  end

  # The message is a textarea; the plan brief is a one-line input.
  defp append_draft(current, text, to) do
    text = if to == "plan", do: String.replace(text, ~r/\s+/, " "), else: text
    separator = if to == "plan", do: " ", else: "\n\n"

    case String.trim(current || "") do
      "" -> text
      existing -> existing <> separator <> text
    end
  end

  defp load_visits(socket) do
    visits =
      case socket.assigns.record do
        nil -> []
        record -> Enum.reverse(Professionals.list_consultation_notes(record.id))
      end

    noted_ids =
      for v <- visits, v.appointment_id, into: MapSet.new(), do: v.appointment_id

    socket
    |> assign(:visits, visits)
    |> assign(:noted_appointment_ids, noted_ids)
    |> reload_labs()
  end

  # Once the lab values are loaded (D-2), a visit added, edited or deleted
  # re-reads them, so a value's visit number or link is never stale.
  defp reload_labs(%{assigns: %{lab_values: values}} = socket) when is_list(values),
    do: ClientLabs.assign_labs(socket)

  defp reload_labs(socket), do: socket

  # When the nutritionist picks an appointment this visit corresponds to, stamp
  # the visit date (and modality, when the appointment implies one) from it —
  # only on the appointment-field change, so an edited value is never clobbered.
  # Appointments are already scoped to this professional+client, so only a
  # legitimately-owned appointment can be linked.
  defp prefill_from_appointment(
         changeset,
         ["consultation_note", "appointment_id"],
         appointments,
         tz
       ) do
    with id when not is_nil(id) <- Ecto.Changeset.get_field(changeset, :appointment_id),
         %{scheduled_at: %NaiveDateTime{} = at} = appt <- Enum.find(appointments, &(&1.id == id)) do
      changeset
      |> Ecto.Changeset.put_change(:visit_date, MehungryWeb.LocalTime.local_date(at, tz))
      |> prefill_modality(appt)
    else
      _ -> changeset
    end
  end

  defp prefill_from_appointment(changeset, _target, _appointments, _tz), do: changeset

  # An appointment carrying a meeting link is an online consult.
  defp prefill_modality(changeset, %{meeting_url: url}) when is_binary(url) and url != "",
    do: Ecto.Changeset.put_change(changeset, :modality, "online")

  defp prefill_modality(changeset, _appointment), do: changeset

  defp assign_visit_form(socket, changeset),
    do: assign(socket, :visit_form, to_form(changeset))

  # Loads every assessment (newest first) and selects the latest for display.
  # The summary/progress still read `@intake` (the latest); `@intakes` drives the
  # assessment-history switcher.
  defp load_intake(socket) do
    intakes =
      case socket.assigns.record do
        nil -> []
        record -> Professionals.list_intakes(record.id)
      end

    latest =
      intakes
      |> List.first()
      |> Professionals.with_pregnancy_signal(socket.assigns.record && socket.assigns.record.id)

    socket
    |> assign(:intakes, intakes)
    |> assign(:reported_pregnancy, unrecorded_pregnancy(socket.assigns.record, latest))
    # `@latest_intake` is the current clinical picture — it drives the Overview
    # (summary, inline goal, new-assessment prefill) and never changes to a
    # browsed historical row. `@intake` is the display/edit focus on the Record
    # tab (defaults to latest; `select_assessment` points it at an older one).
    |> assign(:latest_intake, latest)
    |> assign(:intake, latest)
    |> assign(:selected_intake_id, latest && latest.id)
  end

  # Loads the client's full body-measurement history + intake reference values and
  # builds the progress dashboard (KPI cards for every metric + the detail chart
  # for the selected one). See `MehungryWeb.MeasurementChart`.
  defp load_weight_history(socket) do
    {history, context} =
      case socket.assigns.record do
        nil ->
          {[], %{}}

        record ->
          # Points dated after today (logged ahead of an upcoming appointment)
          # stay out of the cards and the trend until their day comes.
          today = Mehungry.Time.local_today(socket.assigns.tz)

          {record.id
           |> Professionals.measurement_history()
           |> Enum.reject(&future?(&1.date, today)), Professionals.measurement_context(record.id)}
      end

    available = MeasurementChart.available_metrics(history)
    selected = MeasurementChart.pick_metric(socket.assigns[:selected_metric], available)

    socket
    |> assign(:measurement_history, history)
    |> assign(:measurement_context, context)
    |> assign(:available_metrics, available)
    |> assign(:selected_metric, selected)
    |> assign(:progress_cards, MeasurementChart.cards(history, context))
    |> assign(:progress_chart_svg, MeasurementChart.chart_svg(history, selected, context))
    |> assign(:progress_table, MeasurementChart.table_rows(history, selected))
    |> assign(:progress_legend, MeasurementChart.legend_items(context, selected))
    |> load_shared_journal()
  end

  # The client's own self-tracked journal — visible only when they opted to
  # share a period with this nutritionist. Read-only: no write surface here.
  # `Progress.shared_history_for_professional/2` verifies the assignment, so a
  # stale client id can never surface another client's journal.
  defp load_shared_journal(socket) do
    shared =
      Progress.shared_history_for_professional(
        socket.assigns.current_user.id,
        socket.assigns.client.id
      )

    case shared do
      nil ->
        socket
        |> assign(:shared_journal, nil)
        |> assign(:shared_cards, [])
        |> assign(:shared_selected, nil)
        |> assign(:shared_chart_svg, nil)
        |> assign(:shared_table, [])
        |> assign(:shared_legend, [])

      %{period: period, history: history, context: context} ->
        available = MeasurementChart.available_metrics(history)
        selected = MeasurementChart.pick_metric(socket.assigns[:selected_metric], available)
        sources = if period.kind == "self", do: [:self], else: [:intake, :visit]

        socket
        |> assign(:shared_journal, shared)
        |> assign(:shared_cards, MeasurementChart.cards(history, context))
        |> assign(:shared_selected, selected)
        |> assign(:shared_chart_svg, MeasurementChart.chart_svg(history, selected, context))
        |> assign(:shared_table, MeasurementChart.table_rows(history, selected))
        |> assign(:shared_legend, MeasurementChart.legend_items(context, selected, sources))
    end
  end

  # The progress photos the client chose to share (D-4). `Progress` checks the
  # assignment, the consent and each share on every read.
  defp load_shared_photos(socket) do
    photos =
      Progress.shared_photos_for_professional(
        socket.assigns.current_user.id,
        socket.assigns.client_id
      )

    open = socket.assigns[:shared_photo]

    socket
    |> assign(:shared_photos, photos)
    |> assign(
      :shared_photo,
      if(open && Enum.any?(photos, &(&1.id == open.id)), do: open)
    )
  end

  # The at-a-glance summary strip — derived purely from already-loaded assigns, no
  # new queries. Call after anything that changes intake / visits / measurements.
  defp assign_summary(socket) do
    a = socket.assigns
    today = Mehungry.Time.local_today(a.tz)
    # A visit dated after today (a measurement logged ahead of an upcoming
    # appointment) is not the "last visit" and must not hide what was agreed.
    past_visits = Enum.reject(a.visits, &future?(&1.visit_date, today))
    last_visit = newest_visit(past_visits)
    # The latest assessment — never a historical row browsed on the Record tab
    # (that is `@intake`) — with weight / BMI / BMR / TDEE brought up to date
    # from the newest measured visit, so the cards agree with the trend.
    current = Anthropometrics.current(a.latest_intake, past_visits, today)

    summary = %{
      goal: current && current.goal,
      weight_card: Enum.find(a.progress_cards, &(&1.key == "weight_kg")),
      ideal_weight_kg: current && current.ideal_weight_kg,
      bmi: current && current.bmi,
      bmi_band: MeasurementChart.band(a.measurement_context, "bmi"),
      last_visit: last_visit,
      # The agreed follow-ups — the single most useful pre-session fact, so it
      # earns a card. A measurement-only visit doesn't wipe them: they come from
      # the newest visit that recorded any.
      next_steps: past_visits |> Enum.filter(&filled?(&1.todo)) |> newest_visit() |> todo(),
      intake: current,
      # A recorded pregnancy (8-G): weeks, gain against IOM 2009, GDM.
      pregnancy:
        current &&
          Mehungry.Professionals.Pregnancy.status(current, current.weight_kg, today),
      dietary_phase: a.record && a.record.dietary_phase,
      # Under 18 (8-F): BMI-for-age, not the adult classes.
      growth:
        Mehungry.Professionals.Paediatrics.growth(
          current,
          a.record && a.record.date_of_birth,
          today
        )
    }

    assign(socket, :summary, summary)
  end

  defp newest_visit([]), do: nil

  defp newest_visit(visits),
    do: Enum.max_by(visits, &(&1.visit_date || ~D[0001-01-01]), Date, fn -> nil end)

  # One kept draft per client per visit (or "new") / per intake row (or "new").
  defp visit_draft_key(%{client_id: client_id, editing_visit: visit}),
    do: DraftKeeper.key("visit", client_id, visit && visit.id)

  defp intake_draft_key(%{client_id: client_id, intake: intake}),
    do: DraftKeeper.key("intake", client_id, intake && intake.id)

  defp parse_id(id) do
    case Integer.parse(to_string(id)) do
      {int, ""} -> int
      _ -> nil
    end
  end

  defp future?(%Date{} = date, today), do: Date.compare(date, today) == :gt
  defp future?(_date, _today), do: false

  defp filled?(text), do: is_binary(text) and String.trim(text) != ""

  defp todo(%{todo: todo}), do: todo
  defp todo(nil), do: nil

  # The appointment the session ribbon highlights: the soonest accepted one
  # that is still ahead and within the next ~48h — "you have Maria shortly".
  # Derived from the already-loaded appointment list, no extra query.
  @session_window_hours 48
  # The client's live packages with this nutritionist (C-4).
  defp assign_packages(socket) do
    assign(
      socket,
      :packages,
      Professionals.client_package_balances(
        socket.assigns.current_user.id,
        socket.assigns.client_id
      )
    )
  end

  # A package added or removed changes which sessions read "From package".
  defp reload_packages(socket) do
    socket
    |> assign(
      :appointments,
      Professionals.list_appointments_for_professional_client(
        socket.assigns.current_user.id,
        socket.assigns.client_id
      )
    )
    |> assign_packages()
  end

  defp next_session(appointments) do
    now = NaiveDateTime.utc_now()
    horizon = NaiveDateTime.add(now, @session_window_hours * 3600, :second)

    appointments
    |> Enum.filter(fn a ->
      a.status in ["accepted", "confirmed"] and
        match?(%NaiveDateTime{}, a.scheduled_at) and
        NaiveDateTime.compare(a.scheduled_at, now) != :lt and
        NaiveDateTime.compare(a.scheduled_at, horizon) != :gt
    end)
    |> Enum.min_by(& &1.scheduled_at, NaiveDateTime, fn -> nil end)
  end

  # ── PubSub messages ───────────────────────────────────────────────────────────

  # The topic is per professional, so only this client's run is acted on.
  @impl true
  def handle_info({:nutritionist_agent, client_id, event}, socket) do
    if client_id == socket.assigns.client_id do
      {:noreply, handle_ai_event(socket, event)}
    else
      {:noreply, socket}
    end
  end

  # A draft that is hard-killed (the worker's timeout, a deploy) broadcasts
  # nothing, so while one is shown as running the Oban job is re-checked. A dead
  # job is confirmed once more a moment later — its own {:done, _}/{:error, _}
  # may still be in flight — before the page gives up on it.
  def handle_info(:ai_status_refresh, socket) do
    status = AiDraftStatus.load(socket.assigns.current_user.id, socket.assigns.client_id)
    {:noreply, if(status, do: assign(socket, :ai_status, status), else: socket)}
  end

  def handle_info(:ai_liveness, socket) do
    Process.send_after(self(), :ai_liveness, 15_000)
    if ai_draft_dead?(socket), do: Process.send_after(self(), :ai_liveness_confirm, 3_000)
    {:noreply, socket}
  end

  def handle_info(:ai_liveness_confirm, socket) do
    if ai_draft_dead?(socket) do
      {:noreply, handle_ai_event(socket, {:error, MealPlanCore.error_message(:crashed)})}
    else
      {:noreply, socket}
    end
  end

  # A new message in this thread: append it, then mark it read only if the
  # Messages tab is the one currently open — otherwise it counts as unread and
  # lights the badge (the client's read receipt stays honest).
  def handle_info({:assignment_message, %{client_id: cid} = message}, socket) do
    professional_id = socket.assigns.current_user.id

    cond do
      cid != socket.assigns.client_id ->
        {:noreply, socket}

      message.sender_user_id == professional_id ->
        # Echo of the nutritionist's own send (already appended optimistically).
        {:noreply, assign(socket, :messages, append_message(socket.assigns.messages, message))}

      # The thread isn't loaded (Messages never opened): re-count rather than
      # add one, so a message that raced the mount count isn't counted twice.
      is_nil(socket.assigns.messages) ->
        {:noreply,
         assign(
           socket,
           :unread_count,
           Professionals.count_unread_in_thread(professional_id, cid, professional_id)
         )}

      socket.assigns.messages_visible? ->
        Professionals.mark_thread_read(professional_id, cid, professional_id)
        {:noreply, assign(socket, :messages, append_message(socket.assigns.messages, message))}

      # Already in the list — it was counted at mount (a message that raced the
      # subscribe/count window); appending is a no-op and must NOT re-increment.
      Enum.any?(socket.assigns.messages, &(&1.id == message.id)) ->
        {:noreply, socket}

      true ->
        {:noreply,
         socket
         |> assign(:messages, socket.assigns.messages ++ [message])
         |> update(:unread_count, &(&1 + 1))}
    end
  end

  # The client shared or stopped sharing a photo, or the link ended (D-4).
  def handle_info({:progress_photo_shares_changed, cid}, socket) do
    if cid == socket.assigns.client_id,
      do: {:noreply, load_shared_photos(socket)},
      else: {:noreply, socket}
  end

  def handle_info(_msg, socket), do: {:noreply, socket}

  # Append a message unless it's already in the list (the sender appends
  # optimistically and then also receives its own broadcast echo).
  defp append_message(nil, _message), do: nil

  defp append_message(messages, message) do
    if Enum.any?(messages, &(&1.id == message.id)), do: messages, else: messages ++ [message]
  end

  # Recompute BMI/BMR/TDEE only when a *source* input changed; editing an output
  # directly leaves it as typed (the override path).
  defp recompute_energy(changeset, target) do
    if target && List.last(target) in @energy_source_fields do
      derived =
        Anthropometrics.compute(%{
          height_m: Ecto.Changeset.get_field(changeset, :height_m),
          weight_kg: Ecto.Changeset.get_field(changeset, :weight_kg),
          sex: Ecto.Changeset.get_field(changeset, :sex),
          age: Ecto.Changeset.get_field(changeset, :age),
          activity_level: Ecto.Changeset.get_field(changeset, :activity_level)
        })

      Enum.reduce(derived, changeset, fn {field, value}, acc ->
        Ecto.Changeset.put_change(acc, field, value)
      end)
    else
      changeset
    end
  end

  # A fresh assessment carried forward from the latest: a new row (id nil) dated
  # today, copying the stable picture (anthropometrics, goal, questionnaire) so
  # the nutritionist edits the deltas. No prior intake → a blank one.
  defp prefilled_assessment(nil, record),
    do: %ClientIntake{professional_client_id: record.id, assessed_on: Date.utc_today()}

  defp prefilled_assessment(%ClientIntake{} = latest, record) do
    %ClientIntake{
      professional_client_id: record.id,
      assessed_on: Date.utc_today(),
      height_m: latest.height_m,
      weight_kg: latest.weight_kg,
      bmi: latest.bmi,
      usual_weight_kg: latest.usual_weight_kg,
      ideal_weight_kg: latest.ideal_weight_kg,
      adjusted_weight_kg: latest.adjusted_weight_kg,
      bmr_kcal: latest.bmr_kcal,
      tdee_kcal: latest.tdee_kcal,
      target_kcal: latest.target_kcal,
      target_protein_pct: latest.target_protein_pct,
      target_carbs_pct: latest.target_carbs_pct,
      target_fat_pct: latest.target_fat_pct,
      sex: latest.sex,
      age: latest.age,
      activity_level: latest.activity_level,
      goal: latest.goal,
      goal_type: latest.goal_type,
      details: latest.details || %{},
      # The pregnancy carries forward, its weeks moved on to today (8-G).
      pregnancy_weeks: Mehungry.Professionals.Pregnancy.current_weeks(latest, Date.utc_today()),
      pregnancy_trimester: latest.pregnancy_trimester,
      pre_pregnancy_weight_kg: latest.pre_pregnancy_weight_kg,
      gestational_diabetes: latest.gestational_diabetes,
      breastfeeding: latest.breastfeeding
    }
  end

  # New intake: prefill `age` from the client record's date of birth when known.
  defp new_intake_changeset(%ClientIntake{id: nil} = intake, record) do
    case {intake.age, client_age(record)} do
      {nil, age} when is_integer(age) -> Professionals.change_intake(intake, %{"age" => age})
      _ -> Professionals.change_intake(intake)
    end
  end

  defp new_intake_changeset(intake, _record), do: Professionals.change_intake(intake)

  defp client_age(%{date_of_birth: %Date{} = dob}) do
    today = Date.utc_today()
    had_birthday? = Date.compare(replace_year(dob, today.year), today) != :gt
    age = today.year - dob.year - if(had_birthday?, do: 0, else: 1)
    if age > 0, do: age
  end

  defp client_age(_), do: nil

  defp replace_year(%Date{month: 2, day: 29} = dob, year) do
    case Date.new(year, 2, 29) do
      {:ok, date} -> date
      {:error, _} -> %Date{dob | year: year, day: 28}
    end
  end

  defp replace_year(%Date{} = dob, year), do: %Date{dob | year: year}

  # ── render ────────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <main class="max-w-6xl">
      <.client_header
        client={@client}
        client_name={ClientNames.name(@client, @record)}
        nameless={ClientNames.missing?(@client, @record)}
        claim_link={@claim_link}
        client_id={@client_id}
        unread_count={@unread_count}
        conditions={@conditions}
        dietary_phase={@record && @record.dietary_phase}
        next_step={next_step(assigns)}
        plan_href={plan_href(@client_id, @plan_week)}
      />

      <.client_tabs tab={@tab} client_id={@client_id} unread_count={@unread_count} />

      <!-- ── Overview: today's work ────────────────────────────────────────── -->
      <div :if={@tab == "overview"}>
        <.session_ribbon
          next_session={@next_session}
          summary={@summary}
          client_id={@client_id}
          tz={@tz}
          client_tz={@client_tz}
        />

        <.reported_pregnancy :if={@reported_pregnancy} reported={@reported_pregnancy} />

        <.client_summary
          summary={@summary}
          goal_editing?={@goal_editing?}
          target_editing?={@target_editing?}
          nutrient_limits={(@record && @record.nutrient_limits) || %{}}
        />

        <MehungryWeb.FoodPreferencesComponents.summary_card
          summary={@food_summary}
          consent?={@food_consent?}
          notes={@food_notes}
          conflicts={@food_conflicts}
          reminded?={@food_reminded?}
          allergies={@food_allergies}
          allergies_editing?={@allergies_editing?}
          consent_requested?={@consent_requested?}
          can_consent?={not Accounts.managed_unclaimed?(@client)}
          client_name={ClientNames.name_or(@client, @record, nil)}
          locale={@onboarding_locale}
        />

        <.progress_panel
          progress_cards={@progress_cards}
          selected_metric={@selected_metric}
          progress_chart_svg={@progress_chart_svg}
          progress_table={@progress_table}
          progress_legend={@progress_legend}
          record={@record}
        />

        <.shared_journal_panel
          shared_journal={@shared_journal}
          shared_cards={@shared_cards}
          shared_selected={@shared_selected}
          shared_chart_svg={@shared_chart_svg}
          shared_table={@shared_table}
          shared_legend={@shared_legend}
        />

        <.shared_photos_panel photos={@shared_photos} open={@shared_photo} />

        <.research_panel
          conditions={@conditions}
          notes={@research_notes}
          papers={@research_papers}
          client_id={@client_id}
        />

        <%!-- The visits live on the Record tab (6-H); here, the latest one. --%>
        <.latest_visit visits={@visits} client_id={@client_id} />

        <.packages_panel packages={@packages} package_services={@package_services} />

        <.appointment_history
          appointments={@appointments}
          noted_appointment_ids={@noted_appointment_ids}
          tz={@tz}
          package_ids={Enum.map(@packages, & &1.id)}
        />
      </div>

      <!-- ── Record: the clinical file ─────────────────────────────────────── -->
      <div :if={@tab == "record"}>
        <.visits_panel visits={@visits} record={@record} />
        <.intake_panel
          record={@record}
          intake={@intake}
          draft_key={intake_draft_key(%{client_id: @client_id, intake: @intake})}
          intakes={@intakes}
          selected_intake_id={@selected_intake_id}
          intake_editing?={@intake_editing?}
          intake_form={@intake_form}
          conditions={@conditions}
          all_conditions={@all_conditions}
          condition_query={@condition_query}
          onboarding_answers={@onboarding_answers}
          onboarding_locale={@onboarding_locale}
          allergies={@food_allergies}
        />
        <ClientDocuments.documents_panel
          :if={not @intake_editing? and @documents != nil}
          documents={@documents}
          upload={@uploads.client_document}
          form={@document_form}
        />
        <ClientLabs.labs_panel
          :if={not @intake_editing? and @lab_values != nil}
          values={@lab_values}
          adult_ranges?={@lab_adult_ranges?}
          selected={@lab_selected}
          form={@lab_form}
          errors={@lab_errors}
          visits={@visits}
        />
        <.questionnaire_request_card
          :if={not @intake_editing? and @questionnaire_request != nil}
          progress={@questionnaire_progress}
          tz={@tz}
          can_email?={not Mehungry.Accounts.managed_unclaimed?(@client)}
        />
        <.onboarding_answers_panel
          :if={not @intake_editing?}
          progress={@questionnaire_progress}
          onboarding_answers={@onboarding_answers}
          onboarding_locale={@onboarding_locale}
        />
        <.clinician_questions_panel
          :if={not @intake_editing? and @clinician_questions != []}
          questions={@clinician_questions}
          answers={@clinician_answers}
          locale={@onboarding_locale}
        />
      </div>

      <!-- ── Messages ──────────────────────────────────────────────────────── -->
      <div :if={@tab == "messages"}>
        <.note_draft_hint :if={@note_inserted == "message"} id="note-hint-message" />
        <.messages_panel
          messages={@messages}
          current_user_id={@current_user.id}
          message_body={@message_body}
          client_name={ClientNames.name(@client, @record)}
          unread_count={@unread_count}
          tz={@tz}
          no_login?={Mehungry.Accounts.managed_unclaimed?(@client)}
        />
      </div>

      <!-- ── Plan: where the week stands; the work is on the Plan page (8-H) ── -->
      <div :if={@tab == "planning"}>
        <.note_draft_hint :if={@note_inserted == "plan"} id="note-hint-plan" />
        <.plan_status
          client_id={@client_id}
          week={@plan_week}
          state={plan_state(assigns)}
          meal_count={plan_meal_count(@plan_days)}
          delivery={@plan_delivery}
          band={@plan_band}
          tz={@tz}
        />
        <PlanAdherence.adherence
          adherence={@plan_adherence}
          no_login?={Mehungry.Accounts.managed_unclaimed?(@client)}
          requested?={@consent_requested?}
        />
        <%!-- Only when there is something to show (P1-09). --%>
        <PlanHistory.history
          plans={@plan_history}
          open={@plan_history_open}
          limit={@plan_history_limit}
          draft={@plan_draft}
          tz={@tz}
        />
        <.meal_plan_history :if={@meal_plans != []} meal_plans={@meal_plans} />
        <.ratings_panel :if={@ratings != []} ratings={@ratings} />
      </div>

      <!-- ── Timeline: everything in one list, read-only (D-10) ────────────── -->
      <ClientTimeline.timeline
        :if={@tab == "timeline"}
        timeline={@timeline}
        client_id={@client_id}
        current_user_id={@current_user.id}
        tz={@tz}
      />
      <!-- Who opened or changed the file (D-8), read on demand. -->
      <ClientAccessLog.access_log
        :if={@tab == "timeline"}
        access_log={@access_log}
        current_user_id={@current_user.id}
        tz={@tz}
        class="mt-4"
      />

      <.visit_form_modal
        :if={@show_visit_form}
        visit_form={@visit_form}
        appointments={@appointments}
        tz={@tz}
        draft_key={visit_draft_key(%{client_id: @client_id, editing_visit: @editing_visit})}
        editing={@editing_visit != nil}
        reference_visit={@reference_visit}
      />

      <.client_details_modal :if={@show_client_form} client_form={@client_form} />
    </main>
    """
  end

  # ── The plan's state, and the file's one next step (8-H) ─────────────────────

  defp plan_meal_count(days), do: days |> Enum.map(&length(&1.items)) |> Enum.sum()

  # Where the week stands, in the order a nutritionist acts on it.
  defp plan_state(assigns) do
    meals = plan_meal_count(assigns.plan_days)

    cond do
      match?(%{state: :running}, assigns.ai_status) ->
        :drafting

      assigns.plan_draft ->
        :draft

      # A failed run only on the week it was for (10-D).
      match?(%{state: :failed}, assigns.ai_status) and
          AiDraftStatus.for_week?(assigns.ai_status, assigns.plan_week || Date.utc_today()) ->
        :failed

      meals > 0 and assigns.plan_delivery != nil ->
        :sent

      meals > 0 ->
        :planned

      true ->
        :empty
    end
  end

  # The page's one primary button, from the client's state: send their link,
  # log the first visit (no visit and no assessment yet), review a draft, send
  # the week — else open the plan.
  # 9-F adds: no name → add it; allergies the client reported → confirm them;
  # no visit and nothing booked → book the first one.
  defp next_step(assigns) do
    no_visit? = assigns.visits == [] and assigns.intakes == []

    cond do
      Accounts.managed_unclaimed?(assigns.client) and is_nil(assigns.claim_link) -> :send_link
      ClientNames.missing?(assigns.client, assigns.record) -> :add_name
      client_reported_pending?(assigns[:food_allergies]) -> :confirm_allergies
      no_visit? and upcoming_appointment(assigns) == nil -> :book_visit
      no_visit? -> :log_visit
      assigns.plan_draft -> :review_draft
      plan_state(assigns) == :planned -> :send_plan
      true -> :open_plan
    end
  end

  # An allergy the client reported that the nutritionist hasn't confirmed yet.
  defp client_reported_pending?(%{suggestions: suggestions}) when is_list(suggestions),
    do: Enum.any?(suggestions, &(:client in (&1[:sources] || [])))

  defp client_reported_pending?(_), do: false

  defp upcoming_appointment(assigns) do
    now = NaiveDateTime.utc_now()

    Enum.find(assigns[:appointments] || [], fn a ->
      a.status in ["accepted", "requested"] and NaiveDateTime.compare(a.scheduled_at, now) == :gt
    end)
  end

  defp plan_href(client_id, %Date{} = week),
    do: ~p"/nutritionist/clients/#{client_id}/plan/#{Date.to_iso8601(week)}"

  defp plan_href(client_id, _week), do: ~p"/nutritionist/clients/#{client_id}/plan"

  # ── AI Assist helpers ─────────────────────────────────────────────────────────

  defp ai_draft_dead?(socket) do
    socket.assigns.ai_running and
      not NutritionistAgentWorker.running?(
        socket.assigns.current_user.id,
        socket.assigns.client_id
      )
  end

  defp handle_ai_event(socket, {:started, _client_name}) do
    socket
    |> assign(:ai_running, true)
    |> assign(:ai_status, %{state: :running})
  end

  defp handle_ai_event(socket, {:step, _label}), do: socket

  # The draft is stored for review, not on the calendar: show the review panel.
  defp handle_ai_event(socket, {:done, _summary}) do
    socket
    |> assign(:ai_running, false)
    |> assign(:ai_status, nil)
    |> PlanDraftReview.assign_draft()
  end

  # The event's text is the worker's English one; the banner words it in the
  # workspace language from the job row, read a moment later (7-D).
  defp handle_ai_event(socket, {:error, _message}) do
    Process.send_after(self(), :ai_status_refresh, 1_500)

    socket
    |> assign(:ai_running, false)
    |> assign(:ai_status, AiDraftStatus.failed_now())
  end

  # What the client told us before the first session: their answers to the
  # platform's sign-up questions, then their answers to this nutritionist's own
  # questionnaire (kept against the client file, so only once a file exists).
  # What the client answered — the nutritionist's own (clinician-only) answers
  # are in their own panel (5-F).
  defp onboarding_answers(client_user_id, record) do
    own =
      if record,
        do:
          record.id
          |> Mehungry.Onboarding.answers_for_client()
          |> Enum.reject(fn {q, _a} -> q && Mehungry.Onboarding.Question.clinician_only?(q) end),
        else: []

    Mehungry.Onboarding.answers_for_user(client_user_id) ++ own
  end

  # The nutritionist's own questionnaire items (5-F): never asked of the client,
  # filled in here.
  defp assign_clinician_questions(socket) do
    professional_id = socket.assigns.current_user.id

    # The nutritionist's questions (seeded from the template on first use),
    # active and clinician-only, in their order.
    questions =
      professional_id
      |> Mehungry.Onboarding.ensure_client_questions()
      |> Enum.filter(&(&1.active and Mehungry.Onboarding.Question.clinician_only?(&1)))

    answers =
      case socket.assigns.record do
        nil -> %{}
        record -> Mehungry.Onboarding.get_answers("professional_client", record.id)
      end

    assign(socket, clinician_questions: questions, clinician_answers: answers)
  end

  defp claim_link(socket, opts) do
    case Professionals.regenerate_claim_token(
           socket.assigns.current_user.id,
           socket.assigns.client_id,
           opts
         ) do
      {:ok, token} ->
        {:noreply, assign(socket, :claim_link, MehungryWeb.Endpoint.url() <> "/claim/" <> token)}

      _ ->
        {:noreply, put_flash(socket, :error, gettext("Could not make a link for this client."))}
    end
  end
end
