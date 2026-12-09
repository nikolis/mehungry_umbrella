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
  alias Mehungry.MealBlueprints
  alias Mehungry.Professionals.Anthropometrics
  alias MehungryWeb.ClientNames
  alias MehungryWeb.DraftKeeper
  alias Mehungry.Progress
  alias Mehungry.AI.Agents.MealPlanCore
  alias Mehungry.ObanWorkers.NutritionistAgentWorker
  alias MehungryWeb.NutritionistLive.PlanDraftReview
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
        if connected?(socket) do
          Phoenix.PubSub.subscribe(
            Mehungry.PubSub,
            NutritionistAgentWorker.topic(professional_id)
          )

          Professionals.subscribe_to_messages(professional_id)
        end

        client = Accounts.get_user!(client_id_int)

        appointments =
          Professionals.list_appointments_for_professional_client(professional_id, client_id_int)

        ratings = Professionals.list_ratings_for_client(client_id_int)
        meal_plans = PlansCtx.list_meal_plans_for_user(client_id_int)
        record = Professionals.get_client_record_by_user(professional_id, client_id_int)

        # Deliberately NOT marked read here: opening the client file to check a
        # weight must not tell the client "seen". The thread is marked read only
        # when the nutritionist actually opens the Messages tab (handle_params).
        messages = Professionals.list_messages(professional_id, client_id_int)

        unread_count =
          Professionals.count_unread_in_thread(professional_id, client_id_int, professional_id)

        # Re-mounting mid-draft (e.g. a reconnect) should resume the running
        # state, not flash the idle form.
        ai_running? = NutritionistAgentWorker.running?(professional_id, client_id_int)

        {:ok,
         socket
         |> assign(:client, client)
         |> assign(:client_id, client_id_int)
         |> assign(:appointments, appointments)
         |> assign(:next_session, next_session(appointments))
         |> assign(:ratings, ratings)
         |> assign(:meal_plans, meal_plans)
         |> assign(:claim_link, nil)
         |> assign(
           :page_title,
           gettext("Client: %{name}",
             name:
               MehungryWeb.ClientNames.name(
                 client,
                 Professionals.get_client_record_by_user(
                   socket.assigns.current_user.id,
                   client.id
                 )
               )
           )
         )
         |> assign(:ai_running, ai_running?)
         |> assign(:ai_steps, if(ai_running?, do: [gettext("Drafting in progress…")], else: []))
         |> assign(:ai_result, nil)
         # A run that failed while this page was closed or reconnecting still
         # says so (5-A), instead of the idle form as if nothing happened.
         |> assign(
           :ai_error,
           if(ai_running?,
             do: nil,
             else: NutritionistAgentWorker.last_failure(professional_id, client_id_int)
           )
         )
         |> assign(:ai_preferences, "")
         # The request parked while the nutritionist picks fill-gaps vs replace.
         |> assign(:ai_pending, nil)
         |> PlanDraftReview.assign_draft()
         |> assign(:record, record)
         |> assign(:onboarding_answers, onboarding_answers(client_id_int, record))
         # Whether to offer "Send questionnaire": nil once they've started it.
         |> assign(
           :questionnaire_request,
           Professionals.questionnaire_request(professional_id, client_id_int)
         )
         |> assign(:questionnaire_sent?, false)
         |> assign(:onboarding_locale, Gettext.get_locale(MehungryWeb.Gettext))
         |> assign_clinician_questions()
         |> assign_conditions(record)
         # Clinical, each once, the common ones first (5-F).
         |> assign(
           :all_conditions,
           Health.list_client_conditions_options()
           |> MehungryWeb.ConditionNames.localize()
           |> Health.ClinicalConditions.for_picker()
         )
         |> assign(:condition_query, "")
         |> assign(:show_visit_form, false)
         |> assign(:visit_form, nil)
         |> assign(:editing_visit, nil)
         |> assign(:show_client_form, false)
         |> assign(:client_form, nil)
         |> assign(:intake_editing?, false)
         |> assign(:intake_form, nil)
         |> assign(:plan_options, load_plan_options(professional_id))
         |> assign(:assign_plan_form, new_assign_plan_form())
         |> assign(:assign_confirm_msg, nil)
         |> assign(:messages, messages)
         |> assign(:message_body, "")
         # Where a research note was just put as a draft (P2-10): "message",
         # "plan" or nil — drives the "put it in your own words" reminder.
         |> assign(:note_inserted, nil)
         # Daily exchanges (Phase 4): the plan being edited, and a saved tick.
         |> assign(:exchange_plan, (record && record.exchange_plan) || %{})
         |> assign(:exchange_meals, (record && record.exchange_meals) || %{})
         |> assign(:exchange_saved?, false)
         |> assign(:unread_count, unread_count)
         |> assign(:messages_visible?, false)
         |> assign(:tab, "overview")
         |> assign(:goal_editing?, false)
         |> assign(:target_editing?, false)
         |> assign(:reference_visit, nil)
         |> assign(:plan_preview, nil)
         |> assign(:plan_week, nil)
         |> assign(:plan_method, nil)
         |> assign(:copy_pending, nil)
         |> load_intake()
         |> load_visits()
         |> load_weight_history()
         |> assign_plan_preview(Date.utc_today())
         |> assign(:food_reminded?, false)
         |> assign(:consent_requested?, false)
         |> assign(:allergies_editing?, false)
         |> assign_food_safety()
         |> assign_summary()}
    end
  end

  @valid_tabs ~w(overview record messages planning)

  # The client file is organised into tabs (`?tab=`), each a distinct job:
  # overview (today's work), record (the clinical file), messages, planning.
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

    {:noreply, drop_log_visit(socket, params, uri)}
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

  defp load_plan_week(socket, week) do
    client_id = socket.assigns.client_id

    previous_count =
      History.list_user_meals_in_range(client_id, Date.add(week, -7), Date.add(week, -1))
      |> length()

    start = Enum.max([week, Date.utc_today()], Date)

    socket
    |> assign(:plan_week, week)
    |> assign(:plan_days, History.week_summary(client_id, week))
    |> assign(:plan_previous_count, previous_count)
    |> assign(:copy_pending, nil)
    |> assign(
      :plan_method,
      socket.assigns.plan_method || default_plan_method(socket, previous_count)
    )
    |> assign(
      :assign_plan_form,
      to_form(%{"plan_id" => "", "start_date" => Date.to_iso8601(start)}, as: :assign)
    )
    |> assign(:plan_preview, nil)
    |> assign_plan_preview(start)
  end

  # Open on the quickest way to fill a week: repeat last week if there is one,
  # else a saved template, else the AI.
  defp default_plan_method(socket, previous_count) do
    cond do
      previous_count > 0 -> "copy"
      socket.assigns.plan_options != [] -> "template"
      true -> "ai"
    end
  end

  defp reload_plan_week(socket),
    do: socket |> assign(:plan_week, nil) |> load_plan_week(socket.assigns.plan_week)

  # Opening the Messages tab is the read receipt — but only on a live socket,
  # never the disconnected HTTP render / link-prefetch / reconnect reload, or it
  # would mark the thread "seen" with no real presence. The write is also skipped
  # when nothing is unread.
  defp apply_tab(socket, "messages") do
    socket = assign(socket, tab: "messages", messages_visible?: true)

    if connected?(socket) and socket.assigns.unread_count > 0 do
      professional_id = socket.assigns.current_user.id
      Professionals.mark_thread_read(professional_id, socket.assigns.client_id, professional_id)
      assign(socket, :unread_count, 0)
    else
      socket
    end
  end

  defp apply_tab(socket, tab), do: assign(socket, tab: tab, messages_visible?: false)

  # ── AI Assist events ──────────────────────────────────────────────────────────

  # `NutritionistMealPlanAgent` drafts the chosen week onto the client's calendar
  # as an Oban job (leaving this page does not cancel it). When that week already
  # has meals the nutritionist first chooses fill-gaps vs replace.
  @impl true
  def handle_event("ai_assist", %{"preferences" => prefs} = params, socket) do
    start_date = ai_week_start(params["week"])

    request = %{
      preferences: prefs,
      start_date: start_date,
      existing: NutritionistAgentWorker.existing_meal_count(socket.assigns.client_id, start_date)
    }

    socket = assign(socket, :ai_preferences, prefs)

    if request.existing > 0 do
      {:noreply, assign(socket, :ai_pending, request)}
    else
      {:noreply, start_ai_assist(socket, request, :fill_gaps)}
    end
  end

  # The nutritionist's answer to "this week already has meals".
  @impl true
  def handle_event("ai_assist_mode", %{"mode" => mode}, socket) do
    case socket.assigns.ai_pending do
      nil ->
        {:noreply, socket}

      request ->
        mode = Mehungry.AI.MealPlanGenerator.parse_mode(mode)
        {:noreply, start_ai_assist(socket, request, mode)}
    end
  end

  @impl true
  def handle_event("ai_assist_cancel", _params, socket) do
    {:noreply, assign(socket, :ai_pending, nil)}
  end

  @impl true
  def handle_event("plan_method", %{"method" => method}, socket)
      when method in ~w(copy template ai) do
    {:noreply, socket |> assign(:plan_method, method) |> assign(:copy_pending, nil)}
  end

  # Copy last week: straight away onto an empty week; onto a week with meals
  # only after the nutritionist picks fill-gaps or replace.
  @impl true
  def handle_event("copy_week", _params, socket) do
    week = socket.assigns.plan_week
    existing = Enum.sum(Enum.map(socket.assigns.plan_days, &length(&1.items)))

    if existing > 0,
      do: {:noreply, assign(socket, :copy_pending, existing)},
      else: {:noreply, copy_previous_week(socket, week, :fill_gaps)}
  end

  @impl true
  def handle_event("copy_week_mode", %{"mode" => mode}, socket) do
    mode = Mehungry.AI.MealPlanGenerator.parse_mode(mode)
    {:noreply, copy_previous_week(socket, socket.assigns.plan_week, mode)}
  end

  @impl true
  def handle_event("copy_week_cancel", _params, socket) do
    {:noreply, assign(socket, :copy_pending, nil)}
  end

  @impl true
  def handle_event("ai_dismiss", _params, socket) do
    {:noreply,
     socket
     |> assign(:ai_running, false)
     |> assign(:ai_steps, [])
     |> assign(:ai_result, nil)
     |> assign(:ai_error, nil)}
  end

  # Review of the stored AI draft (remove a meal / approve / discard).
  @impl true
  def handle_event(event, params, socket)
      when event in ["draft_remove_entry", "draft_undo_remove", "draft_approve", "draft_discard"] do
    {socket, outcome} = PlanDraftReview.handle_event(event, params, socket)
    # An approved draft is now on the calendar: show it in the Plan panel.
    {:noreply, if(outcome == :approved, do: reload_plan_week(socket), else: socket)}
  end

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
         |> assign(:condition_query, "")
         |> put_flash(:info, gettext("Condition added."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not add the condition."))}
    end
  end

  # The client's dietary phase (P2-05): AI drafts leave out what it excludes.
  # Daily exchanges (worklist Phase 4): totals follow the inputs as typed;
  # saving stores them on the client file (created if needed).
  def handle_event("preview_exchange_plan", %{"exchange" => params}, socket) do
    {plan, meals} = Mehungry.Food.Exchanges.normalize_split(params)

    {:noreply,
     socket
     |> assign(:exchange_plan, plan)
     |> assign(:exchange_meals, meals)
     |> assign(:exchange_saved?, false)}
  end

  def handle_event("save_exchange_plan", %{"exchange" => params}, socket) do
    with {:ok, socket, record} <- ensure_record(socket),
         {:ok, record} <- Professionals.set_exchange_plan(record, params) do
      {:noreply,
       socket
       |> assign(:record, record)
       |> assign(:exchange_plan, record.exchange_plan)
       |> assign(:exchange_meals, record.exchange_meals)
       |> assign(:exchange_saved?, true)}
    else
      _ -> {:noreply, put_flash(socket, :error, gettext("Could not save the exchanges."))}
    end
  end

  def handle_event("set_dietary_phase", %{"phase" => phase}, socket) do
    phase = if phase == "", do: nil, else: phase

    with {:ok, socket, record} <- ensure_record(socket),
         {:ok, record} <- Professionals.set_dietary_phase(record, phase) do
      {:noreply,
       socket
       |> assign(:record, record)
       |> assign_food_safety()
       |> PlanDraftReview.assign_draft()
       |> put_flash(:info, gettext("Dietary phase saved. New AI drafts follow it."))}
    else
      _ -> {:noreply, put_flash(socket, :error, gettext("Could not save the dietary phase."))}
    end
  end

  def handle_event("remove_condition", %{"id" => condition_id}, socket) do
    case socket.assigns.record do
      nil ->
        {:noreply, socket}

      record ->
        Professionals.remove_client_condition(record.id, condition_id)
        {:noreply, assign_conditions(socket, record)}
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
           to_form(Professionals.change_client_record(without_placeholder(record)), as: :client)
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

  # As the chosen plan/week changes, recompute two previews: the destructive
  # confirm (only when that week already has meals to replace) and the 7-day
  # meal digest, so the nutritionist sees what they're about to lay down before
  # a replace — not a blind pick.
  @impl true
  def handle_event("preview_assign", %{"assign" => params}, socket) do
    {:noreply,
     socket
     |> assign(:assign_plan_form, to_form(params, as: :assign))
     |> assign_plan_preview(params["start_date"])
     |> assign_plan_digest(params["plan_id"])}
  end

  @impl true
  def handle_event("assign_plan", %{"assign" => params}, socket) do
    professional_id = socket.assigns.current_user.id
    client = socket.assigns.client

    with {plan_id, ""} <- Integer.parse(params["plan_id"] || ""),
         {:ok, start_date} <- Date.from_iso8601(params["start_date"] || ""),
         :ok <- not_in_past(start_date),
         %_{} = plan <- safe_get_plan(professional_id, plan_id) do
      {:ok, created, skipped, deleted} =
        MealBlueprints.import_plan_to_calendar(client.id, plan, start_date,
          added_by: socket.assigns.current_user.id
        )

      {:noreply,
       socket
       |> reload_plan_week()
       |> put_flash(:info, assign_plan_message(created, skipped, deleted, client))}
    else
      {:error, :past} ->
        {:noreply, put_flash(socket, :error, gettext("The start date can't be in the past."))}

      _ ->
        {:noreply, put_flash(socket, :error, gettext("Pick a plan and a valid start date."))}
    end
  end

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
    if socket.assigns.questionnaire_request do
      Professionals.request_questionnaire(
        socket.assigns.current_user.id,
        socket.assigns.client_id
      )

      {:noreply,
       socket
       |> assign(:questionnaire_sent?, true)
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
         |> assign(:intake_form, to_form(new_intake_changeset(intake, record), as: :intake))}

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
      {:error, :already_granted} -> {:noreply, assign_food_safety(socket)}
      {:error, :recently_requested} -> {:noreply, assign(socket, :consent_requested?, true)}
      {:error, _} -> {:noreply, put_flash(socket, :error, gettext("Could not send the request."))}
      _ -> {:noreply, assign(socket, :consent_requested?, true)}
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

  def handle_event("add_food_note", %{"food_note" => params}, socket) do
    attrs =
      case params["target"] do
        id when id in [nil, ""] -> %{"kind" => "note", "text" => params["text"]}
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
        {:noreply, put_flash(socket, :error, gettext("Write a note, or pick a food to limit."))}
    end
  end

  def handle_event("delete_food_note", %{"id" => id}, socket) do
    Professionals.delete_client_food_note(socket.assigns.current_user.id, parse_id(id) || -1)
    {:noreply, assign_food_safety(socket)}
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
  def handle_event("save_target", %{"target_kcal" => target}, socket) do
    with {:ok, socket, record} <- ensure_record(socket),
         {:ok, _intake} <-
           upsert_intake(socket.assigns.latest_intake, record, %{"target_kcal" => target}) do
      {:noreply,
       socket
       |> assign(:target_editing?, false)
       |> load_intake()
       |> assign_summary()
       |> put_flash(:info, gettext("Calorie target saved."))}
    else
      {:error, %Ecto.Changeset{}} ->
        {:noreply,
         put_flash(socket, :error, gettext("Enter a calorie target between 1 and 20,000 kcal."))}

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
  defp assign_conditions(socket, record) do
    conditions = client_conditions(record)

    notes =
      ResearchNotes.list_for_user_and_conditions(
        socket.assigns.current_user.id,
        Enum.map(conditions, & &1.id)
      )

    socket
    |> assign(:conditions, conditions)
    |> assign(:research_notes, notes)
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
  end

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

  # Select options for every importable (status "completed") plan the
  # nutritionist owns, labelled "Blueprint — Plan", newest plan first.
  defp load_plan_options(professional_id) do
    for bp <- MealBlueprints.list_blueprints_for_user(professional_id),
        plan <- MealBlueprints.list_plans_for_blueprint(professional_id, bp.id),
        plan.status == "completed" do
      {"#{bp.name} — #{plan.name}", plan.id}
    end
  end

  defp new_assign_plan_form do
    to_form(%{"plan_id" => "", "start_date" => Date.to_iso8601(Date.utc_today())}, as: :assign)
  end

  # Owner-scoped plan fetch — `get_plan!/2` raises if the plan isn't this
  # professional's, so a nutritionist can only push their own plans.
  defp safe_get_plan(professional_id, plan_id) do
    MealBlueprints.get_plan!(professional_id, plan_id)
  rescue
    Ecto.NoResultsError -> nil
  end

  # Reject a start date in the past, mirroring the guard the client calendar
  # enforces for manually-added meals.
  defp not_in_past(date) do
    if Date.compare(date, Date.utc_today()) == :lt, do: {:error, :past}, else: :ok
  end

  # The destructive-confirm message for the "Add to calendar" button, or nil when
  # the target week has no meals to replace (so the button submits straight away).
  defp assign_plan_preview(socket, start_date) do
    msg =
      case parse_date(start_date) do
        {:ok, date} ->
          count =
            History.list_user_meals_in_range(socket.assigns.client_id, date, Date.add(date, 6))
            |> length()

          if count > 0 do
            ngettext(
              "This replaces %{count} meal already on that week. Continue?",
              "This replaces %{count} meals already on that week. Continue?",
              count,
              count: count
            )
          end

        :error ->
          nil
      end

    assign(socket, :assign_confirm_msg, msg)
  end

  # The 7-day meal digest for the chosen plan — `[%{day, items: [%{meal_type,
  # title}]}]` — so the nutritionist sees what a plan lays down before replacing
  # a week. Owner-scoped (`safe_get_plan`); nil clears the preview.
  defp assign_plan_digest(socket, plan_id) do
    professional_id = socket.assigns.current_user.id

    digest =
      with {id, ""} <- Integer.parse(plan_id || ""),
           %_{} = plan <- safe_get_plan(professional_id, id) do
        build_plan_digest(plan.id)
      else
        _ -> nil
      end

    assign(socket, :plan_preview, digest)
  end

  defp build_plan_digest(plan_id) do
    MealBlueprints.list_plan_meals(plan_id)
    |> Enum.group_by(& &1.day_index)
    |> Enum.sort_by(fn {day, _meals} -> day end)
    |> Enum.map(fn {day, meals} ->
      %{day: day, items: Enum.map(meals, &%{meal_type: &1.meal_type, title: plan_meal_title(&1)})}
    end)
  end

  defp plan_meal_title(%{recipe: %{title: title}}) when is_binary(title), do: title

  defp plan_meal_title(%{ingredients: [%{ingredient: %{name: name}} | _]}) when is_binary(name),
    do: name

  defp plan_meal_title(_), do: gettext("—")

  defp parse_date(%Date{} = date), do: {:ok, date}
  defp parse_date(str) when is_binary(str), do: Date.from_iso8601(str)
  defp parse_date(_), do: :error

  defp assign_plan_message(created, skipped, deleted, client) do
    whose = ClientNames.name(client)

    [
      gettext("Added %{created} meals to %{whose}'s calendar", created: created, whose: whose),
      deleted > 0 &&
        ngettext(
          ", replacing %{count} existing meal that week",
          ", replacing %{count} existing meals that week",
          deleted,
          count: deleted
        ),
      skipped > 0 && gettext(" (%{skipped} skipped)", skipped: skipped),
      "."
    ]
    |> Enum.reject(&(&1 == false))
    |> Enum.join()
  end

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

    latest = List.first(intakes)

    socket
    |> assign(:intakes, intakes)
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
    |> assign(:progress_cards, MeasurementChart.cards(history))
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
        |> assign(:shared_cards, MeasurementChart.cards(history))
        |> assign(:shared_selected, selected)
        |> assign(:shared_chart_svg, MeasurementChart.chart_svg(history, selected, context))
        |> assign(:shared_table, MeasurementChart.table_rows(history, selected))
        |> assign(:shared_legend, MeasurementChart.legend_items(context, selected, sources))
    end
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
      intake: current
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

  def handle_info(_msg, socket), do: {:noreply, socket}

  # Append a message unless it's already in the list (the sender appends
  # optimistically and then also receives its own broadcast echo).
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
      sex: latest.sex,
      age: latest.age,
      activity_level: latest.activity_level,
      goal: latest.goal,
      goal_type: latest.goal_type,
      details: latest.details || %{}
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
    <main class="max-w-6xl mx-auto">
      <.client_header
        client={@client}
        client_name={ClientNames.name(@client, @record)}
        claim_link={@claim_link}
        client_id={@client_id}
        unread_count={@unread_count}
        conditions={@conditions}
        dietary_phase={@record && @record.dietary_phase}
      />

      <.client_tabs tab={@tab} client_id={@client_id} unread_count={@unread_count} />

      <!-- ── Overview: today's work ────────────────────────────────────────── -->
      <div :if={@tab == "overview"}>
        <.session_ribbon
          next_session={@next_session}
          summary={@summary}
          client_id={@client_id}
          tz={@tz}
        />

        <.client_summary
          summary={@summary}
          goal_editing?={@goal_editing?}
          target_editing?={@target_editing?}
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
          client_name={@client.name}
          locale={@onboarding_locale}
        />

        <.progress_panel
          progress_cards={@progress_cards}
          selected_metric={@selected_metric}
          progress_chart_svg={@progress_chart_svg}
          progress_table={@progress_table}
          progress_legend={@progress_legend}
        />

        <.shared_journal_panel
          shared_journal={@shared_journal}
          shared_cards={@shared_cards}
          shared_selected={@shared_selected}
          shared_chart_svg={@shared_chart_svg}
          shared_table={@shared_table}
          shared_legend={@shared_legend}
        />

        <.research_panel
          conditions={@conditions}
          notes={@research_notes}
          client_id={@client_id}
        />

        <.visits_panel visits={@visits} record={@record} />

        <.appointment_history
          appointments={@appointments}
          noted_appointment_ids={@noted_appointment_ids}
          tz={@tz}
        />
      </div>

      <!-- ── Record: the clinical file ─────────────────────────────────────── -->
      <div :if={@tab == "record"}>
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
        />
        <.questionnaire_request_card
          :if={not @intake_editing? and @questionnaire_request != nil}
          sent?={@questionnaire_sent?}
          can_email?={not Mehungry.Accounts.managed_unclaimed?(@client)}
        />
        <.onboarding_answers_panel
          :if={not @intake_editing?}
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

      <!-- ── Planning: plans, AI, ratings ──────────────────────────────────── -->
      <div :if={@tab == "planning"}>
        <.note_draft_hint :if={@note_inserted == "plan"} id="note-hint-plan" />
        <%!-- The draft is reviewed and approved on the Plan, in the week it
             fills (5-J) — not repeated here. --%>
        <.draft_waiting :if={@plan_draft} draft={@plan_draft} client_id={@client_id} />
        <div
          :if={@ai_running and is_nil(@plan_draft)}
          id="ai-drafting"
          class="mb-6 flex flex-wrap items-center justify-between gap-3 rounded-xl border border-ink-panel2 bg-ink-panel px-4 py-3"
        >
          <p class="text-sm text-parchment inline-flex items-center gap-2">
            <.icon name="hero-arrow-path" class="w-4 h-4 animate-spin motion-reduce:animate-none" />
            {gettext("Drafting in progress…")}
          </p>
          <.action
            variant={:secondary}
            size={:sm}
            navigate={~p"/nutritionist/clients/#{@client_id}/plan"}
          >
            {gettext("Open the plan")}
          </.action>
        </div>
        <.plan_panel
          week={@plan_week}
          client_id={@client_id}
          days={@plan_days}
        />
        <.exchange_plan_panel
          plan={@exchange_plan}
          meals={@exchange_meals}
          band={Mehungry.Professionals.CalorieBand.band(@summary.intake)}
          saved?={@exchange_saved?}
        />
        <%!-- Only when there is something to show (P1-09). --%>
        <.meal_plan_history :if={@meal_plans != []} meal_plans={@meal_plans} />
        <.ratings_panel :if={@ratings != []} ratings={@ratings} />
      </div>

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

  # ── AI Assist helpers ─────────────────────────────────────────────────────────

  defp ai_draft_dead?(socket) do
    socket.assigns.ai_running and
      not NutritionistAgentWorker.running?(
        socket.assigns.current_user.id,
        socket.assigns.client_id
      )
  end

  defp handle_ai_event(socket, {:started, client_name}) do
    socket
    |> assign(:ai_running, true)
    |> assign(:ai_steps, [gettext("Starting analysis for %{name}…", name: client_name)])
    |> assign(:ai_result, nil)
    |> assign(:ai_error, nil)
  end

  defp handle_ai_event(socket, {:step, label}),
    do: assign(socket, :ai_steps, socket.assigns.ai_steps ++ [label])

  # The draft is stored for review, not on the calendar: show the review panel.
  defp handle_ai_event(socket, {:done, _summary}) do
    socket
    |> assign(:ai_running, false)
    |> assign(:ai_steps, [])
    |> assign(:ai_result, nil)
    |> PlanDraftReview.assign_draft()
  end

  defp handle_ai_event(socket, {:error, reason}),
    do: socket |> assign(:ai_running, false) |> assign(:ai_error, reason)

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
    Mehungry.Onboarding.ensure_client_questions(professional_id)

    questions =
      "client"
      |> Mehungry.Onboarding.list_active_questions(professional_id)
      |> Enum.filter(&Mehungry.Onboarding.Question.clinician_only?/1)

    answers =
      case socket.assigns.record do
        nil -> %{}
        record -> Mehungry.Onboarding.get_answers("professional_client", record.id)
      end

    assign(socket, clinician_questions: questions, clinician_answers: answers)
  end

  # "next" → next week's Monday; anything else → this week's Monday.
  # The Plan panel's week (ISO Monday); never a week already over.
  defp ai_week_start(week) do
    this_week = Date.beginning_of_week(Date.utc_today())

    case week && Date.from_iso8601(week) do
      {:ok, date} -> Enum.max([Date.beginning_of_week(date), this_week], Date)
      _ -> this_week
    end
  end

  defp copy_previous_week(socket, week, mode) do
    client = socket.assigns.client

    case History.copy_week(client.id, Date.add(week, -7), week, mode,
           added_by: socket.assigns.current_user.id
         ) do
      {:ok, %{copied: copied, deleted: deleted}} ->
        copied_week_flash(socket, copied, deleted)

      {:error, reason} ->
        message =
          case reason do
            :past_day -> gettext("Past days can't be changed.")
            _ -> gettext("The meals could not be copied. Nothing was changed.")
          end

        socket |> assign(:copy_pending, nil) |> put_flash(:error, message)
    end
  end

  # Days of this week that are already over are never changed by the copy.
  defp copied_week_flash(socket, copied, deleted) do
    message =
      if deleted > 0,
        do:
          ngettext(
            "Copied %{count} meal onto this week, replacing the meals that were there.",
            "Copied %{count} meals onto this week, replacing the meals that were there.",
            copied,
            count: copied
          ),
        else:
          ngettext(
            "Copied %{count} meal onto this week.",
            "Copied %{count} meals onto this week.",
            copied,
            count: copied
          )

    socket |> reload_plan_week() |> put_flash(:info, message)
  end

  defp start_ai_assist(socket, request, mode) do
    socket = assign(socket, :ai_pending, nil)

    case NutritionistAgentWorker.start(%{
           professional_id: socket.assigns.current_user.id,
           client_id: socket.assigns.client_id,
           preferences: request.preferences,
           start_date: request.start_date,
           mode: mode,
           # The summary in the workspace language (6-K).
           language: Gettext.get_locale(MehungryWeb.Gettext)
         }) do
      {:ok, _job} ->
        # Something to read straight away — the job may wait in the queue
        # before its first step arrives.
        socket
        |> assign(:ai_running, true)
        |> assign(:ai_steps, [gettext("Drafting in progress…")])
        |> assign(:ai_result, nil)
        |> assign(:ai_error, nil)

      {:error, :quota_exceeded} ->
        put_flash(
          socket,
          :error,
          gettext("You've reached your AI client-plan limit for this month.")
        )

      {:error, :already_running} ->
        socket
        |> assign(:ai_running, true)
        |> put_flash(:info, gettext("A draft for this client is already in progress."))

      {:error, reason} ->
        Logger.error("Nutritionist AI assistant could not start: #{inspect(reason)}")
        put_flash(socket, :error, gettext("Could not start the AI assistant. Please try again."))
    end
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
