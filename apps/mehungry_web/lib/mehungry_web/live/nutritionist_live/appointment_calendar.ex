defmodule MehungryWeb.NutritionistLive.AppointmentCalendar do
  @moduledoc """
  The nutritionist's appointments: a "Needs you" triage of requests and client
  cancellations, a month navigator, and the schedule in three views (P2-09) —
  **Day** (hourly), **Week** (seven hourly columns) and **Agenda** (a list of
  the next two weeks). Each appointment shows its status with an icon as well
  as a colour (clock = requested, check = accepted, cross = declined or
  cancelled) and whether it is in person or online. On a phone the schedule
  comes before the month grid.

  Times are stored UTC and shown on the nutritionist's own clock (`profile.timezone`).
  """
  use MehungryWeb, :live_view

  alias Mehungry.Accounts
  alias Mehungry.Professionals
  alias Mehungry.Professionals.Appointment
  alias Mehungry.Professionals.ConsultationNote
  alias Mehungry.Professionals.PracticePayments
  alias Mehungry.ObanWorkers.AppointmentMailerWorker
  alias MehungryWeb.DraftKeeper

  # Vertical day-agenda bounds (wall-clock hours) and pixel height per hour.
  @agenda_start_hour 6
  @agenda_end_hour 22
  @hour_px 52
  # Days the Agenda view lists, from the selected date.
  @agenda_days 14
  @views ~w(day week agenda)

  @impl true
  def mount(params, _session, socket) do
    user = socket.assigns.current_user
    professional_id = user.id

    # Appointment times are stored as UTC; this view works in the professional's
    # local wall-clock, so everything is localized on load and converted back to
    # UTC on save.
    # Both read once per page by `NutritionistAuthLive`.
    profile = socket.assigns.professional_profile
    tz = socket.assigns.tz
    today = Mehungry.Time.local_today(tz)

    # `?date=` opens on that day (6-E: the sessions to move off new time off).
    focus =
      case Date.from_iso8601(to_string(params["date"] || "")) do
        {:ok, date} -> date
        _ -> today
      end

    # The clients' names as on their files (5-D), read once: every list on
    # the page names clients with them.
    full_names = Professionals.client_full_names(professional_id)

    clients = Professionals.list_clients(professional_id)

    pending =
      professional_id
      |> Professionals.list_pending_requests()
      |> localize_appts(tz)
      |> with_file_names(full_names)

    # Client cancellations arrive as notifications on the user's topic, so the
    # calendar can show them the moment they happen.
    # New bookings arrive on their own topic: the loaded range is kept between
    # date clicks (`ensure_range/1`), so this is how they reach the screen.
    if connected?(socket) do
      MehungryWeb.Endpoint.subscribe("user:#{professional_id}")
      Phoenix.PubSub.subscribe(Mehungry.PubSub, Professionals.bookings_topic(professional_id))
    end

    availabilities = Professionals.list_availabilities(professional_id)
    google_connected = Professionals.google_calendar_connected?(professional_id)

    preselected_client_id =
      case params do
        %{"client_id" => id} -> String.to_integer(id)
        _ -> nil
      end

    socket =
      socket
      |> assign(:clients, clients)
      |> assign(:full_names, full_names)
      # The clients' own zones, when their profile's country gives them (10-D).
      |> then(fn socket ->
        assign(
          socket,
          :client_zones,
          Professionals.client_zones(Map.keys(socket.assigns.full_names))
        )
      end)
      |> assign(:invited_ids, invited_ids(professional_id))
      |> assign(:pending_requests, pending)
      |> assign(:cancellations, unseen_cancellations(professional_id, tz, full_names))
      |> assign(:availabilities, availabilities)
      |> assign(:google_connected, google_connected)
      |> assign(
        :google_calendar_available,
        Professionals.google_calendar_available?(socket.assigns.current_user)
      )
      |> assign(:view, "day")
      |> assign(
        :days_off,
        Professionals.list_blocked_dates(professional_id, Date.add(today, -60))
      )
      |> assign(:offered_modalities, Professionals.offered_modalities(profile))
      |> assign(:professional_name, professional_name(profile, user))
      |> assign(:public_url, public_url(profile))
      |> assign(:page_title, gettext("Schedule"))
      # A dragged appointment waiting for "Move" / "Keep" (Phase 4).
      |> assign(:pending_move, nil)
      # 6-E: what a new / edited session clashes with (nil until a save finds
      # some), and the practice's services for the new-session form.
      |> assign(:overlap_warning, nil)
      |> assign(:services, Professionals.list_active_services(professional_id))
      |> assign(:today, today)
      |> assign(:current_month, focus)
      |> assign(:selected_date, focus)
      |> assign(:show_modal, not is_nil(preselected_client_id))
      # The day opened on shows its Google busy times too, not only a day
      # reached with the arrows (found by the workspace tutorials, 2026-12-12).
      |> assign(:day_busy, day_busy(professional_id, google_connected, tz, focus))
      |> assign(:show_measurement_modal, false)
      |> assign(:measurement_form, nil)
      |> assign(:measurement_record_id, nil)
      |> assign(:measurement_appointment_id, nil)
      |> assign(:measurement_context, nil)
      |> assign(:editing_appointment, nil)
      |> assign(:editing_package, nil)
      |> assign(:editing_paid?, false)
      |> assign(:editing_cancel_fee_cents, 0)
      |> assign(:modal_client_id, preselected_client_id)
      |> assign(
        :appointment_changeset,
        new_appointment_changeset(professional_id, preselected_client_id)
      )
      # The day on screen: "+ New" books it (was today, even after `?date=`).
      |> assign(:form_date, Date.to_iso8601(focus))
      |> assign(:form_start_hour, 9)
      |> assign(:form_start_minute, 0)
      |> assign(:form_end_hour, 10)
      |> assign(:form_end_minute, 0)
      |> assign(:loaded_range, nil)
      |> ensure_range()

    {:ok, socket}
  end

  @impl true
  def handle_event("select_date", %{"date" => date_str}, socket) do
    date = Date.from_iso8601!(date_str)
    professional_id = socket.assigns.current_user.id

    day_busy =
      day_busy(professional_id, socket.assigns.google_connected, socket.assigns.tz, date)

    {:noreply,
     socket
     |> assign(:selected_date, date)
     |> assign(:form_date, date_str)
     |> assign(:day_busy, day_busy)
     |> assign(:show_modal, false)
     |> follow_month(date)}
  end

  def handle_event("set_view", %{"view" => view}, socket) when view in @views,
    do: {:noreply, assign(socket, :view, view)}

  # The ‹ › arrows: a day, a week or the agenda's two weeks back or forward.
  def handle_event("shift", %{"dir" => dir}, socket) do
    step =
      case socket.assigns.view do
        "week" -> 7
        "agenda" -> @agenda_days
        _ -> 1
      end

    days = if dir == "prev", do: -step, else: step
    date = Date.add(socket.assigns.selected_date, days)
    handle_event("select_date", %{"date" => Date.to_iso8601(date)}, socket)
  end

  # "+ New" in the day modal, or a click on an empty hour row — open the create
  # form pre-filled for the selected date (and hour, when supplied).
  @impl true
  def handle_event("new_appointment", params, socket) do
    professional_id = socket.assigns.current_user.id
    # A click on an hour in the week view names its day.
    date_str = params["date"] || socket.assigns.form_date

    start_hour =
      case Integer.parse(to_string(params["hour"] || "")) do
        {h, ""} when h in 6..21 -> h
        _ -> 9
      end

    changeset =
      Professionals.change_appointment(%Appointment{}, %{
        professional_id: professional_id,
        modality: hd(socket.assigns.offered_modalities)
      })

    {:noreply,
     socket
     |> assign(:form_date, date_str)
     |> assign(:form_start_hour, start_hour)
     |> assign(:form_start_minute, 0)
     |> assign(:form_end_hour, start_hour + 1)
     |> assign(:form_end_minute, 0)
     |> assign(:show_modal, true)
     |> assign(:editing_appointment, nil)
     |> assign(:editing_package, nil)
     |> assign(form_service_id: nil, form_repeat_every: nil, form_repeat_times: nil)
     |> assign(:overlap_warning, nil)
     |> assign(:appointment_changeset, changeset)}
  end

  # ── Drag to reschedule (worklist Phase 4) ─────────────────────────────────────
  # The DragReschedule hook proposes a new local start (snapped to 15 minutes);
  # nothing moves until the nutritionist confirms. The appointment keeps its
  # length. Moving goes through update_appointment/2, which re-arms the 24-hour
  # reminder, re-pushes the Google event and emails the client the new time.
  @impl true
  # The dialog's "Move…" form names the appointment `appointment_id`.
  def handle_event("propose_move", %{"appointment_id" => id} = params, socket),
    do:
      handle_event(
        "propose_move",
        Map.put(params, "id", id) |> Map.delete("appointment_id"),
        socket
      )

  def handle_event("propose_move", %{"id" => id, "date" => date, "time" => time}, socket) do
    tz = socket.assigns.tz

    with appt when not is_nil(appt) <- fetch_owned(socket, id),
         true <- appt.status in ~w(requested accepted),
         {:ok, date} <- Date.from_iso8601(date),
         {:ok, time} <- Time.from_iso8601(time <> ":00"),
         new_local = NaiveDateTime.new!(date, time),
         old_local = Mehungry.Time.to_local(appt.scheduled_at, tz),
         false <- NaiveDateTime.compare(new_local, old_local) == :eq do
      appt = Mehungry.Repo.preload(appt, :client)

      length_s =
        NaiveDateTime.diff(
          appt.ends_at || NaiveDateTime.add(appt.scheduled_at, 3600),
          appt.scheduled_at
        )

      new_start = Mehungry.Time.to_utc(new_local, tz)

      clashes =
        Professionals.overlapping_appointments(
          socket.assigns.current_user.id,
          new_start,
          NaiveDateTime.add(new_start, length_s),
          appt.id
        )

      # From the dialog's "Move…": the confirmation replaces the dialog.
      {:noreply,
       socket
       |> assign(:pending_move, %{appt: appt, to: new_local, clashes: clashes})
       |> assign(show_modal: false, editing_appointment: nil)}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("cancel_move", _params, socket),
    do: {:noreply, assign(socket, :pending_move, nil)}

  def handle_event("confirm_move", _params, %{assigns: %{pending_move: %{} = move}} = socket) do
    %{appt: appt, to: to_local} = move
    tz = socket.assigns.tz

    length_s =
      NaiveDateTime.diff(
        appt.ends_at || NaiveDateTime.add(appt.scheduled_at, 3600),
        appt.scheduled_at
      )

    new_start = Mehungry.Time.to_utc(to_local, tz)
    new_end = NaiveDateTime.add(new_start, length_s, :second)
    now = NaiveDateTime.utc_now()

    socket = assign(socket, :pending_move, nil)

    cond do
      NaiveDateTime.compare(new_start, now) == :lt ->
        {:noreply, put_flash(socket, :error, gettext("Pick a time that hasn't passed."))}

      true ->
        case Professionals.update_appointment(appt, %{scheduled_at: new_start, ends_at: new_end}) do
          {:ok, _} ->
            {:noreply,
             socket
             |> refresh()
             |> put_flash(
               :info,
               # Only a client with a real address is told (6-D).
               if(appt.client_id && MehungryWeb.ClientNames.email(appt.client),
                 do: gettext("Moved. The client has been told the new time."),
                 else: gettext("Moved.")
               )
             )}

          {:error, _} ->
            {:noreply,
             put_flash(socket, :error, gettext("That time could not be used. Pick another."))}
        end
    end
  end

  def handle_event("confirm_move", _params, socket), do: {:noreply, socket}

  # Payment taken at the practice (6-F), from the session dialog.
  @impl true
  def handle_event("record_practice_payment", params, socket) do
    id = params["appointment_id"] || params["id"]

    case Mehungry.Professionals.PracticePayments.record(
           socket.assigns.current_user.id,
           id,
           params
         ) do
      {:ok, appt} ->
        {:noreply,
         socket
         |> refresh_editing(appt)
         |> put_flash(:info, MehungryWeb.PracticePaymentLabels.recorded(appt))}

      {:error, %Ecto.Changeset{}} ->
        {:noreply, put_flash(socket, :error, gettext("Enter the amount paid, e.g. 50 or 50,00."))}

      {:error, :paid_online} ->
        {:noreply, put_flash(socket, :error, gettext("This session was paid online."))}

      {:error, :from_package} ->
        {:noreply,
         put_flash(socket, :error, gettext("This session is counted against a package."))}

      {:error, _} ->
        {:noreply, appointment_not_found(socket)}
    end
  end

  def handle_event("clear_practice_payment", %{"id" => id}, socket) do
    case Mehungry.Professionals.PracticePayments.clear(socket.assigns.current_user.id, id) do
      {:ok, appt} -> {:noreply, refresh_editing(socket, appt)}
      {:error, _} -> {:noreply, appointment_not_found(socket)}
    end
  end

  # Package balance (C-4): the nutritionist counts a session against the
  # package the client bought, or takes it off again. The context scopes both
  # to the signed-in nutritionist's own sessions.
  def handle_event("draw_from_package", %{"id" => id}, socket) do
    case Professionals.draw_from_package(socket.assigns.current_user.id, id) do
      {:ok, appt} ->
        {:noreply,
         socket
         |> refresh_editing(appt)
         |> put_flash(:info, gettext("Counted against the package."))}

      {:error, :not_found} ->
        {:noreply, appointment_not_found(socket)}

      {:error, reason} ->
        {:noreply, package_error(socket, id, reason)}
    end
  end

  def handle_event("remove_from_package", %{"id" => id}, socket) do
    case Professionals.remove_from_package(socket.assigns.current_user.id, id) do
      {:ok, appt} ->
        {:noreply,
         socket
         |> refresh_editing(appt)
         |> put_flash(:info, gettext("Removed from the package."))}

      {:error, :not_found} ->
        {:noreply, appointment_not_found(socket)}

      {:error, reason} ->
        {:noreply, package_error(socket, id, reason)}
    end
  end

  @impl true
  def handle_event("edit_appointment", %{"id" => id}, socket) do
    case fetch_owned(socket, id) do
      nil ->
        {:noreply, appointment_not_found(socket)}

      appt ->
        # Older rows have no modality: show what they read as. A booking's
        # default title named the nutritionist ("Συνεδρία με Sarah Murphy",
        # 9-F): the form shows the title the workspace shows instead.
        changeset =
          Professionals.change_appointment(
            appt,
            %{modality: Appointment.modality(appt) || "in_person"}
            |> Map.merge(
              if(MehungryWeb.SessionTitle.booking_default?(appt.title),
                do: %{title: MehungryWeb.SessionTitle.for_professional(appt)},
                else: %{}
              )
            )
          )

        {form_date, start_h, start_m, end_h, end_m} =
          decompose_appointment(appt, socket.assigns.tz)

        # The payment is read once for both the refund line and the fee.
        appt = Mehungry.Repo.preload(appt, [:client, :service, :payment])

        {:noreply,
         socket
         |> assign(:show_modal, true)
         |> assign(:editing_appointment, appt)
         |> assign(:editing_package, Professionals.appointment_package(appt))
         # A refund only means something when money was held or taken.
         |> assign(:editing_paid?, paid?(appt))
         # Our fee is not returned when the nutritionist cancels a paid session.
         |> assign(
           :editing_cancel_fee_cents,
           Professionals.nutritionist_cancellation_fee_cents(appt)
         )
         |> assign(:appointment_changeset, changeset)
         |> assign(:form_date, form_date)
         |> assign(:form_start_hour, start_h)
         |> assign(:form_start_minute, start_m)
         |> assign(:form_end_hour, end_h)
         |> assign(:form_end_minute, end_m)}
    end
  end

  @impl true
  def handle_event("close_modal", _params, socket) do
    {:noreply, assign(socket, show_modal: false, editing_appointment: nil)}
  end

  @impl true
  def handle_event("log_measurement", %{"id" => id}, socket) do
    professional_id = socket.assigns.current_user.id

    with appt when not is_nil(appt) <- fetch_owned(socket, id),
         {:due, true} <- {:due, measurable?(appt, socket.assigns.tz)},
         client_id when not is_nil(client_id) <- appt.client_id,
         # A clinical record is kept only for one's own clients — someone who
         # merely booked a slot is invited first (see "invite_booker").
         true <- client?(socket.assigns.clients, client_id),
         user <- Accounts.get_user!(client_id),
         {:ok, record} <- Professionals.ensure_client_record(professional_id, user) do
      # If progress was already logged for this meeting, pre-fill the form with
      # the existing note so saving updates it instead of inserting a duplicate.
      note =
        Professionals.get_consultation_note_by_appointment(appt.id) ||
          %ConsultationNote{
            visit_date: local_date(appt.scheduled_at, socket.assigns.tz),
            appointment_id: appt.id,
            modality: "in_person"
          }

      {:noreply,
       socket
       |> assign(:show_modal, false)
       |> assign(:show_measurement_modal, true)
       |> assign(:measurement_record_id, record.id)
       |> assign(:measurement_appointment_id, appt.id)
       |> assign(:measurement_context, %{
         client: client_display(user, socket.assigns.full_names),
         date: local_date(appt.scheduled_at, socket.assigns.tz)
       })
       |> assign(:measurement_form, to_form(Professionals.change_consultation_note(note)))}
    else
      {:due, false} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("You can log measurements once the appointment day has come.")
         )}

      _ ->
        {:noreply, appointment_not_found(socket)}
    end
  end

  @impl true
  def handle_event("close_measurement_modal", _params, socket) do
    {:noreply,
     assign(socket,
       show_measurement_modal: false,
       measurement_form: nil,
       measurement_record_id: nil,
       measurement_appointment_id: nil,
       measurement_context: nil
     )}
  end

  @impl true
  def handle_event("save_measurement", %{"consultation_note" => params}, socket) do
    params =
      Map.merge(params, %{
        "professional_client_id" => socket.assigns.measurement_record_id,
        "appointment_id" => socket.assigns.measurement_appointment_id
      })

    # One note per meeting: creates when none exists, otherwise updates the
    # latest and deletes any duplicates left for this appointment.
    case Professionals.upsert_consultation_note_for_appointment(params) do
      {:ok, _note} ->
        {:noreply,
         socket
         |> DraftKeeper.clear(measurement_draft_key(socket.assigns))
         |> assign(
           show_measurement_modal: false,
           measurement_form: nil,
           measurement_record_id: nil,
           measurement_appointment_id: nil,
           measurement_context: nil
         )
         |> put_flash(:info, gettext("Measurement logged."))}

      {:error, changeset} ->
        {:noreply, assign(socket, :measurement_form, to_form(changeset))}
    end
  end

  # Someone booked through the public profile but is not a client yet: invite
  # them straight from their appointment (they are notified and emailed).
  @impl true
  def handle_event("invite_booker", %{"id" => id}, socket) do
    professional_id = socket.assigns.current_user.id

    with appt when not is_nil(appt) <- fetch_owned(socket, id),
         client_id when not is_nil(client_id) <- appt.client_id do
      case Professionals.invite_client_by_id(professional_id, client_id) do
        {:ok, _invitation} ->
          {:noreply,
           socket
           |> assign(:invited_ids, invited_ids(professional_id))
           |> put_flash(
             :info,
             gettext("Invitation sent — they become your client once they accept.")
           )}

        {:error, :already_invited} ->
          {:noreply,
           socket
           |> assign(:invited_ids, invited_ids(professional_id))
           |> put_flash(:info, gettext("You have already invited them."))}

        {:error, :already_client} ->
          {:noreply, assign(socket, :clients, Professionals.list_clients(professional_id))}

        {:error, _reason} ->
          {:noreply, put_flash(socket, :error, gettext("Could not send the invitation."))}
      end
    else
      _ -> {:noreply, appointment_not_found(socket)}
    end
  end

  @impl true
  def handle_event("save_appointment", %{"appointment" => params}, socket) do
    professional_id = socket.assigns.current_user.id

    attrs =
      params
      |> Map.put("professional_id", professional_id)
      |> build_datetimes(socket.assigns.tz)

    # Keep the raw date/time inputs in sync so a validation error re-renders the
    # form with what the user actually submitted. These fields are bound to
    # form_* assigns, not the changeset, so without this they snap back to the
    # stale modal-open values (title/notes survive via the changeset).
    socket =
      socket
      |> sync_form_fields(params)
      # Kept so "Save anyway" resubmits the same series and service (6-E).
      |> assign(
        form_service_id: params["professional_service_id"],
        form_repeat_every: params["repeat_every"],
        form_repeat_times: params["repeat_times"]
      )

    if manual_client_allowed?(socket, attrs) do
      occurrences = occurrences(attrs, params, socket.assigns.editing_appointment)
      clashes = clashes(socket, occurrences)

      cond do
        # 6-E: an overlap is said before saving; "Save anyway" resubmits.
        clashes != [] and params["confirm_overlap"] != "true" ->
          # Keep what was typed, so "Save anyway" resubmits it.
          changeset =
            Professionals.change_appointment(
              socket.assigns.editing_appointment || %Appointment{},
              attrs
            )

          {:noreply,
           socket
           |> assign(:appointment_changeset, changeset)
           |> assign(:overlap_warning, clashes)}

        length(occurrences) > 1 ->
          persist_series(socket, occurrences, params)

        true ->
          persist_appointment(socket, attrs)
      end
    else
      {:noreply, put_flash(socket, :error, gettext("Select one of your own clients."))}
    end
  end

  # Moving "From" moves "Until" with it, keeping the session's length (5-A), so
  # a session can't end up finishing before it starts.
  @impl true
  def handle_event(
        "appointment_form_change",
        %{"_target" => ["appointment", field], "appointment" => params},
        socket
      )
      when field in ["start_hour", "start_minute"] do
    a = socket.assigns
    old_start = a.form_start_hour * 60 + a.form_start_minute
    old_end = a.form_end_hour * 60 + a.form_end_minute
    length = if old_end > old_start, do: old_end - old_start, else: 60

    new_start =
      parse_int(params["start_hour"], a.form_start_hour) * 60 +
        parse_int(params["start_minute"], a.form_start_minute)

    new_end = min(new_start + length, 22 * 60 + 45)

    {:noreply,
     socket
     |> sync_form_fields(Map.drop(params, ["end_hour", "end_minute"]))
     |> assign(:form_end_hour, div(new_end, 60))
     |> assign(:form_end_minute, rem(new_end, 60))}
  end

  # Picking a service sets the session's length (6-E).
  def handle_event(
        "appointment_form_change",
        %{"_target" => ["appointment", "professional_service_id"], "appointment" => params},
        socket
      ) do
    a = socket.assigns
    service = Enum.find(a.services, &(to_string(&1.id) == params["professional_service_id"]))

    socket = socket |> sync_form_fields(params) |> assign(:overlap_warning, nil)

    case service do
      %{duration_minutes: minutes} when is_integer(minutes) and minutes > 0 ->
        start = a.form_start_hour * 60 + a.form_start_minute
        new_end = min(start + minutes, 22 * 60 + 45)

        {:noreply,
         socket
         |> assign(:form_end_hour, div(new_end, 60))
         |> assign(:form_end_minute, rem(new_end, 60))
         |> assign(:form_service_id, params["professional_service_id"])}

      _ ->
        {:noreply, assign(socket, :form_service_id, params["professional_service_id"])}
    end
  end

  def handle_event("appointment_form_change", params, socket) do
    socket =
      case params do
        %{"appointment" => form} -> sync_form_fields(socket, form)
        _ -> socket
      end

    {:noreply, assign(socket, :overlap_warning, nil)}
  end

  @impl true
  def handle_event("delete_appointment", %{"id" => id}, socket) do
    case fetch_owned(socket, id) do
      nil ->
        {:noreply, appointment_not_found(socket)}

      appt ->
        # The payment row is deleted with the appointment: a no-show whose card
        # payment was kept stays, so the record of that money stays (C-1).
        cond do
          appt.status == "no_show" and PracticePayments.paid_online?(appt) ->
            {:noreply,
             put_flash(
               socket,
               :error,
               gettext(
                 "A no-show with a card payment can't be deleted, because the payment record would be deleted with it."
               )
             )}

          # The package is deleted with the session that paid for it (C-4):
          # not while other sessions are counted against it.
          Professionals.package_purchase_with_draws?(appt) ->
            {:noreply,
             put_flash(
               socket,
               :error,
               gettext(
                 "This session paid for a package with sessions counted against it. Remove the package on the client file first."
               )
             )}

          true ->
            Professionals.delete_appointment(appt)

            {:noreply,
             socket
             |> reload_appointments()
             |> assign(:show_modal, false)
             |> put_flash(:info, gettext("Appointment deleted."))}
        end
    end
  end

  # The client did not come (C-1): a status change only — no refund, no email.
  @impl true
  def handle_event("mark_no_show", %{"id" => id}, socket) do
    case fetch_owned(socket, id) do
      nil ->
        {:noreply, appointment_not_found(socket)}

      appt ->
        case Professionals.mark_no_show(appt) do
          {:ok, marked} ->
            flash =
              if PracticePayments.paid_online?(marked),
                do: gettext("Marked as a no-show. The card payment is not refunded."),
                else: gettext("Marked as a no-show.")

            {:noreply,
             socket
             |> assign(:show_modal, false)
             |> assign(:editing_appointment, nil)
             |> assign(:editing_package, nil)
             |> reload_appointments()
             |> put_flash(:info, flash)}

          {:error, _} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               gettext(
                 "Only a confirmed session that has already started can be marked as a no-show."
               )
             )}
        end
    end
  end

  @impl true
  def handle_event("undo_no_show", %{"id" => id}, socket) do
    case fetch_owned(socket, id) do
      nil ->
        {:noreply, appointment_not_found(socket)}

      appt ->
        case Professionals.undo_no_show(appt) do
          {:ok, _} ->
            {:noreply,
             socket
             |> assign(:show_modal, false)
             |> assign(:editing_appointment, nil)
             |> assign(:editing_package, nil)
             |> reload_appointments()
             |> put_flash(:info, gettext("The session is confirmed again."))}

          {:error, %Ecto.Changeset{}} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               gettext("Another session now has this time, so the no-show could not be undone.")
             )}

          {:error, _} ->
            {:noreply,
             put_flash(socket, :error, gettext("This session is not marked as a no-show."))}
        end
    end
  end

  @impl true
  def handle_event("accept_appointment", %{"appointment_id" => id} = params, socket) do
    case fetch_owned(socket, id) do
      nil ->
        {:noreply, appointment_not_found(socket)}

      appt ->
        meeting_url = params["meeting_url"]
        opts = if meeting_url && meeting_url != "", do: [meeting_url: meeting_url], else: []

        case Professionals.accept_appointment(appt, opts) do
          {:ok, updated} ->
            # "Accept & invite as client": one click for a booker who isn't a
            # client yet. The invitation exists before the email job runs, so
            # the confirmation also tells them to accept it and answer the
            # questionnaire.
            invited? = params["invite"] == "true" and invite_booker(socket, updated)

            AppointmentMailerWorker.enqueue("accepted", updated.id, %{
              professional_name: socket.assigns.professional_name,
              client_name: client_display(updated.client),
              cta_url: socket.assigns.public_url
            })

            {:noreply,
             socket
             |> refresh()
             |> assign(:invited_ids, invited_ids(socket.assigns.current_user.id))
             |> assign(:show_modal, false)
             |> assign(:editing_appointment, nil)
             |> assign(:editing_package, nil)
             |> put_flash(:info, accepted_message(invited?, updated.client))}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, accept_error_message(reason))}
        end
    end
  end

  # A paid booking can only be accepted once the client's card hold exists
  # (the payment is `authorized`), because accepting captures it.
  defp accept_error_message(:payment_not_authorized),
    do:
      gettext(
        "The client hasn't completed payment for this booking yet. You can accept it once the payment goes through."
      )

  defp accept_error_message({:capture_failed, _reason}),
    do:
      gettext(
        "The client's payment could not be taken, so the appointment was not accepted. Please try again in a moment."
      )

  defp accept_error_message(_reason), do: gettext("Could not accept the appointment.")

  @impl true
  def handle_event("decline_appointment", %{"id" => id}, socket) do
    case fetch_owned(socket, id) do
      nil ->
        {:noreply, appointment_not_found(socket)}

      appt ->
        case Professionals.decline_appointment(appt) do
          {:ok, declined} ->
            AppointmentMailerWorker.enqueue("declined", declined.id, %{
              professional_name: socket.assigns.professional_name,
              cta_url: socket.assigns.public_url
            })

            {:noreply,
             socket
             |> refresh()
             |> assign(:show_modal, false)
             |> assign(:editing_appointment, nil)
             |> assign(:editing_package, nil)
             |> put_flash(:info, gettext("Request declined — the client has been notified."))}

          {:error, _changeset} ->
            {:noreply, put_flash(socket, :error, gettext("Could not decline the request."))}
        end
    end
  end

  @impl true
  def handle_event("cancel_appointment_professional", %{"id" => id}, socket) do
    case fetch_owned(socket, id) do
      nil ->
        {:noreply, appointment_not_found(socket)}

      appt ->
        # Read before cancelling — the cancellation changes the payment's status.
        flash = professional_cancel_flash(Professionals.get_payment_for_appointment(appt.id))

        case Professionals.cancel_appointment_by_professional(appt) do
          {:ok, _cancelled} ->
            AppointmentMailerWorker.enqueue("cancelled_by_professional", appt.id, %{
              professional_name: socket.assigns.professional_name,
              cta_url: socket.assigns.public_url
            })

            {:noreply,
             socket
             |> assign(:show_modal, false)
             |> assign(:editing_appointment, nil)
             |> assign(:editing_package, nil)
             |> refresh()
             |> put_flash(:info, flash)}

          {:error, :refund_failed} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               gettext(
                 "Stripe could not refund the client, so the appointment is still booked. Please try again in a moment."
               )
             )}

          {:error, _changeset} ->
            {:noreply, put_flash(socket, :error, gettext("Could not cancel the appointment."))}
        end
    end
  end

  # "Got it" on a client cancellation in the "Needs you" rail.
  @impl true
  def handle_event("dismiss_cancellation", %{"id" => id}, socket) do
    with {int, ""} <- Integer.parse(to_string(id)) do
      Mehungry.Notifications.mark_read(socket.assigns.current_user.id, int)
    end

    professional_id = socket.assigns.current_user.id

    {:noreply,
     assign(
       socket,
       :cancellations,
       unseen_cancellations(professional_id, socket.assigns.tz, socket.assigns.full_names)
     )}
  end

  @impl true
  def handle_info(
        %Phoenix.Socket.Broadcast{
          event: "notification",
          payload: %{type: "appointment_cancelled"}
        },
        socket
      ) do
    {:noreply,
     socket
     |> refresh()
     |> put_flash(:info, gettext("A client cancelled an appointment — see “Needs you”."))}
  end

  # Other notifications on the user's topic (messages, follows…) aren't for
  # this page.
  def handle_info(%Phoenix.Socket.Broadcast{}, socket), do: {:noreply, socket}

  # A client booked or requested a session: the schedule and "Needs you".
  def handle_info({:bookings_changed, _professional_id}, socket),
    do: {:noreply, refresh(socket)}

  @impl true
  def handle_event("prev_month", _params, socket) do
    new_month = first_of_prev_month(socket.assigns.current_month)
    {:noreply, socket |> assign(:current_month, new_month) |> ensure_range()}
  end

  @impl true
  def handle_event("next_month", _params, socket) do
    new_month = first_of_next_month(socket.assigns.current_month)
    {:noreply, socket |> assign(:current_month, new_month) |> ensure_range()}
  end

  # Only promise a refund when money was actually taken or held.
  defp professional_cancel_flash(%{status: status}) when status in ["paid", "authorized"],
    do: gettext("Appointment cancelled — the client has been fully refunded.")

  defp professional_cancel_flash(_payment),
    do: gettext("Appointment cancelled — the client has been notified.")

  # Month stepping pinned to the first of the target month. Date.add/2 by a fixed
  # 28/32 days drifts: -28 from a late-month date can land back in the same month
  # (so "previous" appears to do nothing), and +32 can then skip a month.
  defp first_of_prev_month(date) do
    last_of_prev = Date.add(%{date | day: 1}, -1)
    %{last_of_prev | day: 1}
  end

  defp first_of_next_month(date) do
    %{date | day: 1} |> Date.end_of_month() |> Date.add(1)
  end

  # Loads the appointments for what is on screen, unless the range already
  # loaded covers it: a click on another day of the same month, or the arrows
  # within it, cost no query.
  defp ensure_range(socket) do
    {from, to} = visible_range(socket.assigns.current_month, socket.assigns.selected_date)

    case socket.assigns.loaded_range do
      {loaded_from, loaded_to} ->
        if Date.compare(loaded_from, from) != :gt and Date.compare(loaded_to, to) != :lt,
          do: socket,
          else: load_range(socket, {from, to})

      nil ->
        load_range(socket, {from, to})
    end
  end

  # Re-reads what is on screen after a change (a save, a move, a cancellation).
  defp reload_appointments(socket),
    do:
      load_range(
        socket,
        visible_range(socket.assigns.current_month, socket.assigns.selected_date)
      )

  defp load_range(socket, {from, to}) do
    socket.assigns.current_user.id
    |> range_appointments_query(from, to, socket.assigns.tz, socket.assigns.full_names)
    |> then(&put_appointments(socket, &1))
    |> assign(:loaded_range, {from, to})
  end

  # The loaded appointments grouped by local date (soonest first) — what the
  # month dots, the day, week and agenda views read, built once per load
  # instead of by each view on every render.
  defp put_appointments(socket, appts) do
    by_date =
      appts
      |> Enum.sort_by(& &1.scheduled_at, NaiveDateTime)
      |> Enum.group_by(&NaiveDateTime.to_date(&1.scheduled_at))

    assign(socket, :by_date, by_date)
  end

  # A picked date outside the month shown (Today, the arrows) moves the month
  # navigator there; either way the loaded range follows the new date.
  defp follow_month(socket, date) do
    month = %{date | day: 1}

    socket =
      if month == %{socket.assigns.current_month | day: 1},
        do: socket,
        else: assign(socket, :current_month, month)

    ensure_range(socket)
  end

  # Appointments for everything on screen — the month grid (with its spill-over
  # days), the selected week and the agenda's two weeks — localized to the
  # professional's tz. The query window is padded ±1 day because a local
  # appointment near midnight can be stored on the adjacent UTC date; the views
  # bucket by local date, so the extra edge rows land in the right cells.
  defp range_appointments_query(professional_id, from, to, tz, names) do
    start_dt = NaiveDateTime.new!(Date.add(from, -1), ~T[00:00:00])
    end_dt = NaiveDateTime.new!(Date.add(to, 1), ~T[23:59:59])

    professional_id
    |> Professionals.list_appointments_for_professional(start_dt, end_dt)
    |> localize_appts(tz)
    |> with_file_names(names)
  end

  # A client is named as on the nutritionist's file (5-D), not by their username.
  defp with_file_names(appts, names), do: Enum.map(appts, &file_name(&1, names))

  defp file_name(%{client: %{id: id} = client} = appt, names) do
    case Map.get(names, id) do
      nil -> appt
      name -> %{appt | client: %{client | name: name}}
    end
  end

  defp file_name(appt, _names), do: appt

  defp visible_range(month, selected) do
    weeks = calendar_days(month)
    week_first = week_start(selected)

    from = Enum.min([weeks |> hd() |> hd(), week_first], Date)

    to =
      Enum.max(
        [
          weeks |> List.last() |> List.last(),
          Date.add(week_first, 6),
          Date.add(selected, @agenda_days - 1)
        ],
        Date
      )

    {from, to}
  end

  # Monday of the week `date` is in.
  # "Day off" / "Public holiday" for a date that takes no bookings, else nil.
  defp closed_label(date, days_off, tz) do
    cond do
      Enum.any?(
        days_off,
        &(Date.compare(&1.starts_on, date) != :gt and Date.compare(&1.ends_on, date) != :lt)
      ) ->
        gettext("Day off")

      Professionals.Holidays.closed?(date, tz) ->
        gettext("Public holiday")

      true ->
        nil
    end
  end

  defp week_start(date), do: Date.add(date, 1 - Date.day_of_week(date))

  defp week_days(date), do: Enum.map(0..6, &Date.add(week_start(date), &1))

  defp agenda_dates(date), do: Enum.map(0..(@agenda_days - 1), &Date.add(date, &1))

  defp localize_appts(appts, tz), do: Enum.map(appts, &localize_appt(&1, tz))

  # Shift an appointment's stored UTC times into the professional's local
  # wall-clock so the whole view can reason in local time.
  defp localize_appt(%Appointment{} = appt, tz) do
    %{
      appt
      | scheduled_at: Mehungry.Time.to_local(appt.scheduled_at, tz),
        ends_at: appt.ends_at && Mehungry.Time.to_local(appt.ends_at, tz)
    }
  end

  # The requests panel holds localized appointments (`localize_appt/2`); the
  # zoned formatters take the stored UTC instant, so convert back for them —
  # else the time on the card is shifted by the practice's offset twice.
  defp request_utc(%Appointment{scheduled_at: local}, tz), do: Mehungry.Time.to_utc(local, tz)

  # Reload both the month grid and the pending-requests panel after a change.
  defp refresh(socket) do
    professional_id = socket.assigns.current_user.id

    names = socket.assigns.full_names

    socket
    |> reload_appointments()
    |> assign(
      :pending_requests,
      professional_id
      |> Professionals.list_pending_requests()
      |> localize_appts(socket.assigns.tz)
      |> with_file_names(names)
    )
    |> assign(:cancellations, unseen_cancellations(professional_id, socket.assigns.tz, names))
  end

  defp unseen_cancellations(professional_id, tz, names) do
    professional_id
    |> Professionals.list_unseen_client_cancellations()
    |> Enum.map(fn c ->
      appt =
        c.appointment
        |> localize_appt(tz)
        |> file_name(names)

      %{c | appointment: appt}
    end)
  end

  # Fetch an appointment by a client-supplied id, scoped to the current
  # professional. Returns nil for junk ids or appointments owned by someone else
  # so a nutritionist can never mutate another nutritionist's appointments.
  # Measurements belong to a meeting that has happened (or is happening today,
  # in the nutritionist's timezone). One logged ahead of time would become the
  # client's "last visit" and hide what was agreed at the real last one.
  defp measurable?(%{scheduled_at: %NaiveDateTime{} = at}, tz),
    do: Date.compare(local_date(at, tz), Mehungry.Time.local_today(tz)) != :gt

  defp measurable?(_appt, _tz), do: false

  # A no-show can be marked on a confirmed session from its start time
  # (`scheduled_at` is stored in UTC).
  defp no_show_markable?(%{status: "accepted", scheduled_at: %NaiveDateTime{} = at}),
    do: NaiveDateTime.compare(at, NaiveDateTime.utc_now()) != :gt

  defp no_show_markable?(_appt), do: false

  # One kept draft per appointment (see MehungryWeb.DraftKeeper).
  defp measurement_draft_key(%{current_user: user, measurement_appointment_id: appt_id}),
    do: DraftKeeper.key("measurement", user.id, appt_id)

  defp local_date(utc, tz), do: MehungryWeb.LocalTime.local_date(utc, tz)

  # Invites the appointment's booker; true when an invitation now exists.
  defp invite_booker(socket, %{client_id: client_id}) when is_integer(client_id) do
    # This path's flash and booking email promise the questionnaire, so it goes
    # with the invitation (D-6). An invitation already pending stays as it was.
    case Professionals.invite_client_by_id(socket.assigns.current_user.id, client_id, nil,
           questionnaire: true
         ) do
      {:ok, _invitation} -> true
      {:error, :already_invited} -> true
      _ -> false
    end
  end

  defp invite_booker(_socket, _appt), do: false

  # Never say "emailed" to a client with no real address (5-D).
  defp accepted_message(invited?, client) do
    if MehungryWeb.ClientNames.email(client),
      do: accepted_message(invited?),
      else:
        gettext(
          "Appointment accepted. The client has no email address yet, so no invite was sent."
        )
  end

  defp accepted_message(true),
    do:
      gettext(
        "Appointment accepted and invitation sent — they are emailed a calendar invite and asked to accept and answer your questionnaire."
      )

  defp accepted_message(false),
    do: gettext("Appointment accepted — the client has been emailed a calendar invite.")

  defp fetch_owned(socket, id) do
    case Integer.parse(to_string(id)) do
      {int, ""} ->
        Professionals.get_appointment_for_professional(socket.assigns.current_user.id, int)

      _ ->
        nil
    end
  end

  # A refused draw: say why, and show the dialog as the session now stands.
  defp package_error(socket, id, reason) do
    message =
      case reason do
        :no_sessions_left ->
          gettext("No sessions left in the package.")

        reason when reason in [:already_paid, :paid_online] ->
          gettext("This session already has a payment.")

        _ ->
          gettext("This session is counted against a package.")
      end

    socket =
      case fetch_owned(socket, id) do
        nil -> socket
        appt -> refresh_editing(socket, appt)
      end

    put_flash(socket, :error, message)
  end

  defp appointment_not_found(socket) do
    socket
    |> assign(:show_modal, false)
    |> assign(:editing_appointment, nil)
    |> assign(:editing_package, nil)
    |> put_flash(:error, gettext("Appointment not found."))
  end

  # The sessions a save creates: one, or — for a new session set to repeat
  # ("every 2 weeks, 4 times", 6-E) — the series, each the same length.
  defp occurrences(attrs, params, editing) do
    every = parse_int(params["repeat_every"], 0)
    times = params["repeat_times"] |> parse_int(1) |> max(1) |> min(12)

    case attrs do
      %{"scheduled_at" => %NaiveDateTime{} = start, "ends_at" => %NaiveDateTime{} = ends}
      when is_nil(editing) and every in [1, 2, 4] and times > 1 ->
        for i <- 0..(times - 1) do
          shift = i * every * 7 * 86_400

          %{
            attrs
            | "scheduled_at" => NaiveDateTime.add(start, shift),
              "ends_at" => NaiveDateTime.add(ends, shift)
          }
        end

      _ ->
        [attrs]
    end
  end

  # `[{occurrence start, clashing appointment}]` across the occurrences.
  # A series reads its whole span once and checks each session against that,
  # instead of one query per session.
  defp clashes(socket, occurrences) do
    except = socket.assigns.editing_appointment && socket.assigns.editing_appointment.id

    spans =
      for %{"scheduled_at" => %NaiveDateTime{} = starts, "ends_at" => %NaiveDateTime{} = ends} <-
            occurrences,
          NaiveDateTime.compare(ends, starts) == :gt,
          do: {starts, ends}

    case spans do
      [] ->
        []

      spans ->
        first = spans |> Enum.map(&elem(&1, 0)) |> Enum.min(NaiveDateTime)
        last = spans |> Enum.map(&elem(&1, 1)) |> Enum.max(NaiveDateTime)

        live =
          Professionals.overlapping_appointments(
            socket.assigns.current_user.id,
            first,
            last,
            except
          )

        for {starts, ends} <- spans, other <- live, overlaps?(other, starts, ends), do: other
    end
  end

  # The same test `Professionals.overlapping_appointments/4` makes in SQL: a
  # session without an end counts as an hour.
  defp overlaps?(%Appointment{scheduled_at: at, ends_at: ends_at}, starts, ends) do
    other_ends = ends_at || NaiveDateTime.add(at, 3600)

    NaiveDateTime.compare(at, ends) == :lt and NaiveDateTime.compare(other_ends, starts) == :gt
  end

  # A repeating session: each one is saved and confirmed like a single one.
  defp persist_series(socket, occurrences, params) do
    results = Enum.map(occurrences, &Professionals.create_professional_appointment/1)
    saved = for {:ok, appt} <- results, do: appt

    for appt <- saved, appt.client_id do
      appt = Mehungry.Repo.preload(appt, :client)

      AppointmentMailerWorker.enqueue("accepted", appt.id, %{
        professional_name: socket.assigns.professional_name,
        client_name: client_display(appt.client),
        cta_url: socket.assigns.public_url
      })
    end

    socket =
      socket
      |> reload_appointments()
      |> assign(:show_modal, false)
      |> assign(:editing_appointment, nil)
      |> assign(:editing_package, nil)
      |> assign(:overlap_warning, nil)

    if length(saved) == length(occurrences) do
      {:noreply,
       put_flash(
         socket,
         :info,
         ngettext(
           "Saved 1 session.",
           "Saved %{count} sessions, every %{weeks} week(s).",
           length(saved),
           weeks: params["repeat_every"]
         )
       )}
    else
      {:noreply,
       put_flash(
         socket,
         :error,
         gettext("Saved %{saved} of %{all} sessions. Not saved: %{dates}.",
           saved: length(saved),
           all: length(occurrences),
           dates: unsaved_dates(occurrences, results, socket.assigns.tz)
         )
       )}
    end
  end

  # "Wed 16 Dec, 18:00" for each occurrence that didn't save (usually another
  # session already starts at that minute).
  defp unsaved_dates(occurrences, results, tz) do
    occurrences
    |> Enum.zip(results)
    |> Enum.reject(&match?({_, {:ok, _}}, &1))
    |> Enum.map_join(", ", fn {%{"scheduled_at" => at}, _} ->
      at |> Mehungry.Time.to_local(tz) |> MehungryWeb.DateFmt.strftime("%a %-d %b, %H:%M")
    end)
  end

  defp persist_appointment(socket, attrs) do
    result =
      case socket.assigns.editing_appointment do
        nil -> Professionals.create_professional_appointment(attrs)
        appt -> Professionals.update_appointment(appt, attrs)
      end

    case result do
      {:ok, appointment} ->
        # A session the nutritionist books themselves is confirmed (5-A): a
        # platform client gets the same confirmation + calendar invite as an
        # accepted request.
        if is_nil(socket.assigns.editing_appointment) and appointment.client_id do
          appointment = Mehungry.Repo.preload(appointment, :client)

          AppointmentMailerWorker.enqueue("accepted", appointment.id, %{
            professional_name: socket.assigns.professional_name,
            client_name: client_display(appointment.client),
            cta_url: socket.assigns.public_url
          })
        end

        {:noreply,
         socket
         |> reload_appointments()
         |> assign(:show_modal, false)
         |> assign(:editing_appointment, nil)
         |> assign(:editing_package, nil)
         |> assign(:overlap_warning, nil)
         |> put_flash(:info, gettext("Appointment saved."))}

      {:error, changeset} ->
        socket = assign(socket, :appointment_changeset, changeset)

        # The times are plain selects, not changeset inputs, so say it here.
        cond do
          Keyword.has_key?(changeset.errors, :ends_at) ->
            {:noreply,
             put_flash(socket, :error, gettext("The session must end after it starts."))}

          # Two active sessions can't start at the same minute (the booking
          # guard); "Save anyway" on an overlap failed silently on it.
          Keyword.has_key?(changeset.errors, :scheduled_at) ->
            {:noreply,
             put_flash(
               socket,
               :error,
               gettext(
                 "You already have a session starting at exactly this time. Choose another start time."
               )
             )}

          true ->
            {:noreply, socket}
        end
    end
  end

  # A manually-created/edited appointment may use an external client name (no
  # client_id) or one of the professional's *own* assigned clients — never an
  # arbitrary platform user id a crafted form submit could inject.
  defp manual_client_allowed?(socket, attrs) do
    case attrs["client_id"] do
      blank when blank in [nil, ""] ->
        true

      id ->
        case Integer.parse(to_string(id)) do
          {cid, ""} -> client?(socket.assigns.clients, cid) or editing_booker?(socket, cid)
          _ -> false
        end
    end
  end

  # An appointment keeps the person who booked it, even when they are not (yet)
  # a client — editing its time must not drop or swap them.
  defp editing_booker?(%{assigns: %{editing_appointment: %{client_id: cid}}}, cid), do: true
  defp editing_booker?(_socket, _cid), do: false

  defp client?(clients, client_id), do: Enum.any?(clients, &(&1.client_id == client_id))

  # A platform user on an appointment who is not one of this nutritionist's clients.
  defp non_client_booker?(%Appointment{client_id: client_id}, clients) when is_integer(client_id),
    do: not client?(clients, client_id)

  defp non_client_booker?(_appointment, _clients), do: false

  defp invited_ids(professional_id),
    do: Professionals.pending_invited_client_ids(professional_id)

  defp refresh_editing(socket, appt) do
    socket
    |> assign(:editing_appointment, Mehungry.Repo.preload(appt, [:client, :service]))
    |> assign(:editing_package, Professionals.appointment_package(appt))
    |> reload_appointments()
  end

  # Counted against a package it did not pay for: no payment of its own.
  defp from_package?(%{covering: covering, purchase?: false}) when not is_nil(covering), do: true
  defp from_package?(_package), do: false

  attr :appointment, :map, required: true
  attr :package, :map, required: true
  attr :paid?, :boolean, default: false

  defp session_package(assigns) do
    assigns =
      assign(
        assigns,
        :can_draw?,
        is_nil(assigns.package.covering) and not is_nil(assigns.package.available) and
          assigns.appointment.status == "accepted" and not assigns.paid? and
          is_nil(assigns.appointment.practice_paid_at)
      )

    ~H"""
    <div
      :if={@package.covering || @can_draw?}
      id="session-package"
      class="mt-4 pt-4 border-t border-ink-panel2"
    >
      <%= cond do %>
        <% @package.covering && @package.purchase? -> %>
          <p class="text-sm text-parchment">
            {gettext("Package: %{name} · %{left} of %{total} sessions left",
              name: @package.covering.name,
              left: @package.covering.left,
              total: @package.covering.total
            )}
          </p>
        <% @package.covering -> %>
          <div class="flex flex-wrap items-center gap-3">
            <span class="text-sm text-basil">
              {gettext("Counted against the package: %{name} · %{left} of %{total} left",
                name: @package.covering.name,
                left: @package.covering.left,
                total: @package.covering.total
              )}
            </span>
            <button
              :if={@appointment.status == "accepted"}
              type="button"
              id="session-package-remove"
              phx-click="remove_from_package"
              phx-value-id={@appointment.id}
              class="text-xs text-parchment-dim hover:text-parchment underline underline-offset-2"
            >
              {gettext("Remove from package")}
            </button>
          </div>
        <% true -> %>
          <p class="text-sm font-medium text-parchment">{@package.available.name}</p>
          <button
            type="button"
            id="session-package-draw"
            phx-click="draw_from_package"
            phx-value-id={@appointment.id}
            class="mt-2 px-3 py-1.5 rounded-lg border border-basil text-basil text-sm font-semibold hover:bg-basil/10"
          >
            {gettext("Count against the package (%{left} left)", left: @package.available.left)}
          </button>
      <% end %>
    </div>
    """
  end

  defp session_cancellation_rule(appointment) do
    rule = Professionals.cancellation_policy_for_appointment(appointment)

    gettext("Client cancellation rule on this booking: %{full}h / %{partial}h",
      full: rule.full_hours,
      partial: rule.half_hours
    )
  end

  defp paid?(%Appointment{payment: payment}),
    do: match?(%{status: status} when status in ["authorized", "paid"], payment)

  # The name the nutritionist gave the client on their file wins (6-D: the
  # Move dialog said "maria.k.test").
  defp client_display(user, full_names) do
    case user && Map.get(full_names || %{}, user.id) do
      name when is_binary(name) and name != "" -> name
      _ -> client_display(user)
    end
  end

  defp client_display(%{name: name}) when is_binary(name) and name != "", do: name

  # A request names the person, not their address — and never a managed
  # client's internal stand-in address.
  defp client_display(%{email: email} = user) when is_binary(email) do
    alias_name =
      case Map.get(user, :user_profile) do
        %{alias: a} when is_binary(a) and a != "" -> a
        _ -> nil
      end

    cond do
      alias_name -> alias_name
      Mehungry.Accounts.placeholder_email?(email) -> gettext("Client")
      true -> email |> String.split("@") |> hd()
    end
  end

  defp client_display(_), do: gettext("Client")

  # Party label for an appointment: a linked client, else the external name.
  defp appt_party_label(%Appointment{client: %{} = client}, full_names),
    do: client_display(client, full_names)

  defp appt_party_label(%Appointment{external_client_name: name}, _full_names)
       when is_binary(name) and name != "",
       do: name

  defp appt_party_label(_, _full_names), do: gettext("Client")

  defp professional_name(%{display_name: name}, _user) when is_binary(name) and name != "",
    do: name

  defp professional_name(_, %{name: name}) when is_binary(name) and name != "", do: name
  defp professional_name(_, _), do: gettext("Your nutritionist")

  # The real address (never localhost), as on the profile editor.
  defp public_url(%{is_public: true, slug: slug}) when is_binary(slug),
    do: MehungryWeb.SeoUrls.base_url() <> ~p"/nutritionists/#{slug}"

  defp public_url(_), do: MehungryWeb.SeoUrls.base_url() <> ~p"/home"

  defp new_appointment_changeset(professional_id, client_id) do
    attrs =
      if client_id,
        do: %{professional_id: professional_id, client_id: client_id},
        else: %{professional_id: professional_id}

    Professionals.change_appointment(%Appointment{}, attrs)
  end

  # Assemble the form's local date + hour/minute selects into UTC scheduled_at /
  # ends_at for storage (times are entered in the professional's local tz).
  defp build_datetimes(params, tz) do
    date_str = Map.get(params, "date", Date.to_iso8601(Date.utc_today()))

    with {:ok, date} <- Date.from_iso8601(date_str),
         {start_h, ""} <- Integer.parse(Map.get(params, "start_hour", "9")),
         {start_m, ""} <- Integer.parse(Map.get(params, "start_minute", "0")),
         {end_h, ""} <- Integer.parse(Map.get(params, "end_hour", "10")),
         {end_m, ""} <- Integer.parse(Map.get(params, "end_minute", "0")),
         {:ok, scheduled_at} <- NaiveDateTime.new(date, Time.new!(start_h, start_m, 0)),
         {:ok, ends_at} <- NaiveDateTime.new(date, Time.new!(end_h, end_m, 0)) do
      params
      |> Map.put("scheduled_at", Mehungry.Time.to_utc(scheduled_at, tz))
      |> Map.put("ends_at", Mehungry.Time.to_utc(ends_at, tz))
      |> Map.drop(["date", "start_hour", "start_minute", "end_hour", "end_minute"])
    else
      _ -> params
    end
  end

  # Mirror the submitted raw date/time inputs back into the form_* assigns so a
  # rejected save keeps the user's picks. Falls back to the current assign when a
  # field is missing or unparseable.
  defp sync_form_fields(socket, params) do
    socket
    |> assign(:form_date, Map.get(params, "date", socket.assigns.form_date))
    |> assign(:form_start_hour, parse_int(params["start_hour"], socket.assigns.form_start_hour))
    |> assign(
      :form_start_minute,
      parse_int(params["start_minute"], socket.assigns.form_start_minute)
    )
    |> assign(:form_end_hour, parse_int(params["end_hour"], socket.assigns.form_end_hour))
    |> assign(:form_end_minute, parse_int(params["end_minute"], socket.assigns.form_end_minute))
    # The client list marks its option from this: without it, a change that
    # re-renders the dialog (time, service) reset the chosen client.
    |> assign(:modal_client_id, form_client_id(params, socket.assigns.modal_client_id))
    |> keep_typed_text(params)
    |> assign(
      :form_repeat_every,
      Map.get(params, "repeat_every", socket.assigns[:form_repeat_every])
    )
    |> assign(
      :form_repeat_times,
      Map.get(params, "repeat_times", socket.assigns[:form_repeat_times])
    )
  end

  # What was typed in the title, notes and external name, and the chosen
  # modality, go into the form's changeset: the inputs render from it, so a
  # change that re-renders the dialog (time, service, client) blanked them —
  # and "Online" snapped back to in person and saved that way (8-B).
  @typed_fields %{
    "title" => :title,
    "notes" => :notes,
    "external_client_name" => :external_client_name,
    "modality" => :modality
  }

  defp keep_typed_text(socket, params) do
    typed =
      for {key, field} <- @typed_fields,
          Map.has_key?(params, key),
          into: %{},
          do: {field, params[key]}

    if typed == %{},
      do: socket,
      else: update(socket, :appointment_changeset, &Ecto.Changeset.change(&1, typed))
  end

  # "client_id" missing (an external client): keep; "" (back to "Select
  # client…"): none; else the chosen id.
  defp form_client_id(%{"client_id" => ""}, _current), do: nil
  defp form_client_id(%{"client_id" => id}, current), do: parse_int(id, current)
  defp form_client_id(_params, current), do: current

  defp parse_int(value, fallback) do
    case Integer.parse(to_string(value)) do
      {n, _} -> n
      _ -> fallback
    end
  end

  # The stored appointment is UTC; the edit form shows the professional's local
  # time, so convert before splitting into date + hour/minute.
  defp decompose_appointment(%Appointment{scheduled_at: s, ends_at: e}, tz) do
    start_local = Mehungry.Time.to_local(s, tz)
    end_local = Mehungry.Time.to_local(e || NaiveDateTime.add(s, 3600), tz)
    date_str = start_local |> NaiveDateTime.to_date() |> Date.to_iso8601()
    {date_str, start_local.hour, start_local.minute, end_local.hour, end_local.minute}
  end

  defp pad2(n) when is_integer(n), do: n |> Integer.to_string() |> String.pad_leading(2, "0")
  defp pad2(n) when is_binary(n), do: String.pad_leading(n, 2, "0")
  defp pad2(_), do: "00"

  defp calendar_days(month_date) do
    first = %{month_date | day: 1}
    last = Date.end_of_month(first)
    day_of_week = Date.day_of_week(first)
    pad_before = rem(day_of_week - 1, 7)
    start_date = Date.add(first, -pad_before)
    total_days = pad_before + last.day
    num_weeks = ceil(total_days / 7)

    for week <- 0..(num_weeks - 1) do
      for day <- 0..6 do
        Date.add(start_date, week * 7 + day)
      end
    end
  end

  defp hour_options do
    for h <- 6..22, do: {format_time(h, 0), h}
  end

  defp minute_options do
    [{":00", 0}, {":15", 15}, {":30", 30}, {":45", 45}]
  end

  defp format_time(h, m) do
    "#{String.pad_leading(Integer.to_string(h), 2, "0")}:#{String.pad_leading(Integer.to_string(m), 2, "0")}"
  end

  defp initial_client_type(%{external_client_name: name}) when is_binary(name) and name != "",
    do: "external"

  defp initial_client_type(_), do: "internal"

  # --- Day agenda helpers -------------------------------------------------

  # Appointments on a given date, soonest first, from the loaded range grouped
  # by date (`put_appointments/2`, no extra query); cancelled/declined are still
  # shown so the day reads honestly.
  defp day_appointments(by_date, date), do: Map.get(by_date, date, [])

  defp agenda_hours, do: @agenda_start_hour..(@agenda_end_hour - 1)

  defp agenda_height_px, do: (@agenda_end_hour - @agenda_start_hour) * @hour_px

  # Top/height for an hour gridline row (module attributes aren't reachable as
  # `@...` inside the HEEx template, so compute here).
  defp hour_line_style(hour) do
    "top: #{(hour - @agenda_start_hour) * @hour_px}px; height: #{@hour_px}px;"
  end

  # Absolute top/height/left/width for an appointment block in the agenda column.
  # Vertical position clamps to the visible 06:00–22:00 window; horizontal position
  # divides the column into `lanes` equal tracks so overlapping appointments sit
  # side by side instead of stacking opaquely on top of one another.
  defp appointment_block_style(%Appointment{scheduled_at: s} = appt, lane, lanes) do
    ends_at = appt.ends_at || NaiveDateTime.add(s, 3600)

    top = minutes_from_start(s.hour, s.minute)
    bottom = minutes_from_start(ends_at.hour, ends_at.minute)
    bottom = if bottom <= top, do: top + 30, else: bottom

    top_px = top / 60 * @hour_px
    height_px = max((bottom - top) / 60 * @hour_px, 22.0)

    lanes = max(lanes, 1)
    width_pct = 100 / lanes
    left_pct = width_pct * lane

    "top: #{Float.round(top_px, 1)}px; height: #{Float.round(height_px, 1)}px; " <>
      "left: calc(#{Float.round(left_pct, 2)}% + 1px); width: calc(#{Float.round(width_pct, 2)}% - 2px);"
  end

  # Lay out a day's appointments into columns ("lanes") so overlapping meetings
  # render side by side. Greedy: each appointment takes the first lane whose last
  # block has already ended; its rendered width is divided by the widest lane
  # count among everything it overlaps. Returns {appointment, lane, lane_count}.
  defp day_appointment_layout(appts) do
    sorted = Enum.sort_by(appts, & &1.scheduled_at, NaiveDateTime)

    {placed, _lane_ends} =
      Enum.reduce(sorted, {[], []}, fn appt, {acc, lane_ends} ->
        s = appt.scheduled_at
        e = appt.ends_at || NaiveDateTime.add(s, 3600)

        free = Enum.find_index(lane_ends, fn le -> NaiveDateTime.compare(le, s) != :gt end)

        {lane, lane_ends} =
          case free do
            nil -> {length(lane_ends), lane_ends ++ [e]}
            i -> {i, List.replace_at(lane_ends, i, e)}
          end

        {acc ++ [{appt, s, e, lane}], lane_ends}
      end)

    Enum.map(placed, fn {appt, s, e, lane} ->
      lane_count =
        placed
        |> Enum.filter(fn {_a, s2, e2, _l} -> intervals_overlap?(s, e, s2, e2) end)
        |> Enum.map(fn {_a, _s, _e, l} -> l end)
        |> Enum.max()
        |> Kernel.+(1)

      {appt, lane, lane_count}
    end)
  end

  defp intervals_overlap?(s1, e1, s2, e2) do
    NaiveDateTime.compare(s1, e2) == :lt and NaiveDateTime.compare(s2, e1) == :lt
  end

  # Weekly availability windows that fall on the selected date, as {start, end}
  # Time tuples. The schema stores day_of_week 0=Sun..6=Sat; Date.day_of_week/1
  # returns 1=Mon..7=Sun, so rem(_, 7) maps Sun(7)->0, Mon(1)->1 … Sat(6)->6.
  defp availability_windows_for(availabilities, date) do
    schema_dow = rem(Date.day_of_week(date), 7)

    availabilities
    |> Enum.filter(&(&1.day_of_week == schema_dow))
    |> Enum.map(&{&1.start_time, &1.end_time})
  end

  # Google busy intervals clipped to the selected date, as {start, end} Time
  # tuples. An interval that spills over the day boundary is clamped to the day.
  # The selected date is local; query the Google busy cache (stored UTC) over
  # the matching UTC window.
  defp day_busy(_professional_id, false, _tz, _date), do: []
  defp day_busy(_professional_id, nil, _tz, _date), do: []

  defp day_busy(professional_id, _connected, tz, date) do
    day_start = Mehungry.Time.to_utc(NaiveDateTime.new!(date, ~T[00:00:00]), tz)
    day_end = Mehungry.Time.to_utc(NaiveDateTime.new!(date, ~T[23:59:59]), tz)
    Professionals.list_calendar_busy(professional_id, day_start, day_end)
  end

  defp busy_windows_for(day_busy, date, tz) do
    day_start = NaiveDateTime.new!(date, ~T[00:00:00])
    day_end = NaiveDateTime.new!(date, ~T[23:59:59])

    Enum.map(day_busy, fn b ->
      # Busy intervals are stored UTC; render them on the local agenda.
      starts =
        b.starts_at
        |> DateTime.to_naive()
        |> Mehungry.Time.to_local(tz)
        |> clamp_naive(day_start, day_end)

      ends =
        b.ends_at
        |> DateTime.to_naive()
        |> Mehungry.Time.to_local(tz)
        |> clamp_naive(day_start, day_end)

      {NaiveDateTime.to_time(starts), NaiveDateTime.to_time(ends)}
    end)
  end

  defp clamp_naive(naive, min_naive, max_naive) do
    cond do
      NaiveDateTime.compare(naive, min_naive) == :lt -> min_naive
      NaiveDateTime.compare(naive, max_naive) == :gt -> max_naive
      true -> naive
    end
  end

  defp availability_block_style({start_time, end_time}) do
    top = minutes_from_start(start_time.hour, start_time.minute)
    bottom = minutes_from_start(end_time.hour, end_time.minute)

    top_px = top / 60 * @hour_px
    height_px = max((bottom - top) / 60 * @hour_px, 0.0)

    "top: #{Float.round(top_px, 1)}px; height: #{Float.round(height_px, 1)}px;"
  end

  # Minutes below the agenda's start hour, clamped to the visible window.
  defp minutes_from_start(hour, minute) do
    ((hour - @agenda_start_hour) * 60 + minute)
    |> max(0)
    |> min((@agenda_end_hour - @agenda_start_hour) * 60)
  end

  # Up to three status dots for a day in the compact month navigator.
  defp day_status_dots(by_date, day) do
    by_date
    |> day_appointments(day)
    |> Enum.take(3)
    |> Enum.map(& &1.status)
  end

  # Month-grid markers differ in shape as well as colour, so status reads
  # without colour: a hollow ring (requested), a filled dot (accepted), a dash
  # (declined / cancelled / no-show).
  defp dot_class("requested"), do: "w-1.5 h-1.5 rounded-full border border-amber-400"

  defp dot_class(status) when status in ["declined", "cancelled", "no_show"],
    do: "w-1.5 h-px mt-0.5 bg-parchment-dim/60"

  defp dot_class(_accepted), do: "w-1.5 h-1.5 rounded-full bg-basil"

  defp status_icon_name("requested"), do: "hero-clock"
  defp status_icon_name("accepted"), do: "hero-check-circle"
  defp status_icon_name("no_show"), do: "hero-no-symbol"
  defp status_icon_name(_declined_or_cancelled), do: "hero-x-circle"

  defp status_label(status), do: MehungryWeb.AppointmentStatusLabels.label(status)

  # The status as an icon with its name for screen readers (and a tooltip).
  # `decorative` when the name is printed beside it (the legend, the agenda
  # badge), so a screen reader doesn't read it twice (worklist 7-H).
  attr(:status, :string, required: true)
  attr(:class, :string, default: "w-3.5 h-3.5")
  attr(:decorative, :boolean, default: false)

  defp status_icon(%{decorative: true} = assigns) do
    ~H"""
    <span class="inline-flex flex-shrink-0" aria-hidden="true">
      <.icon name={status_icon_name(@status)} class={@class} />
    </span>
    """
  end

  defp status_icon(assigns) do
    ~H"""
    <span class="inline-flex flex-shrink-0" title={status_label(@status)}>
      <.icon name={status_icon_name(@status)} class={@class} />
      <span class="sr-only">{status_label(@status)}</span>
    </span>
    """
  end

  # In person / online, as an icon; nothing when unknown (older rows).
  attr(:appointment, :any, required: true)
  attr(:class, :string, default: "w-3.5 h-3.5")

  defp modality_icon(assigns) do
    assigns = assign(assigns, :modality, Appointment.modality(assigns.appointment))

    ~H"""
    <span :if={@modality} class="inline-flex flex-shrink-0" title={modality_label(@modality)}>
      <.icon
        name={if @modality == "online", do: "hero-video-camera", else: "hero-building-office"}
        class={@class}
      />
      <span class="sr-only">{modality_label(@modality)}</span>
    </span>
    """
  end

  defp modality_label("online"), do: gettext("Online")
  defp modality_label(_), do: gettext("In person")

  defp modality_options(offered),
    do: Enum.map(Enum.uniq(offered ++ ["in_person", "online"]), &{modality_label(&1), &1})

  defp view_label("week"), do: gettext("Week")
  defp view_label("agenda"), do: gettext("Agenda")
  defp view_label(_day), do: gettext("Day")

  defp stage_title("week", date) do
    [first | _] = days = week_days(date)
    last = List.last(days)

    MehungryWeb.DateFmt.strftime(first, "%b %-d") <>
      " – " <> MehungryWeb.DateFmt.strftime(last, "%b %-d, %Y")
  end

  defp stage_title("agenda", date) do
    last = Date.add(date, @agenda_days - 1)

    MehungryWeb.DateFmt.strftime(date, "%b %-d") <>
      " – " <> MehungryWeb.DateFmt.strftime(last, "%b %-d, %Y")
  end

  defp stage_title(_day, date), do: MehungryWeb.DateFmt.strftime(date, "%A, %b %-d, %Y")

  # Only surface the public booking link once the profile is actually public
  # (public_url/1 falls back to /home otherwise).
  defp booking_link?(url), do: is_binary(url) and String.contains?(url, "/nutritionists/")

  # Solid block variant (vs the translucent month chip) for the agenda column.
  defp appt_block_class("requested"),
    do: "bg-amber-600/80 border border-amber-500/60 text-amber-50 hover:bg-amber-500"

  defp appt_block_class(status) when status in ["declined", "cancelled", "no_show"],
    do: "bg-ink-panel2 border border-ink-panel2 text-parchment-dim line-through hover:bg-ink"

  defp appt_block_class(_accepted),
    do: "bg-basil/80 border border-basil text-ink hover:bg-basil"

  # One appointment on an hourly grid (day or week view).
  attr(:appt, :any, required: true)
  attr(:full_names, :map, default: %{})
  attr(:lane, :integer, default: 0)
  attr(:lanes, :integer, default: 1)
  attr(:compact, :boolean, default: false)

  defp appointment_block(assigns) do
    assigns =
      assigns
      |> assign(:short, short_block?(assigns.appt))
      |> assign(:party, appt_party_label(assigns.appt, assigns.full_names))

    ~H"""
    <%!-- Opens with the keyboard too (5-H): focusable, a button to assistive
         tech, Enter opens it. A <div>, not a <button>: Firefox can't start a
         drag on a button, and dragging still moves it ("Move…" in its dialog
         does the same without a mouse). --%>
    <div
      id={"appt-#{@appt.id}"}
      role="button"
      tabindex="0"
      phx-keydown="edit_appointment"
      phx-key="Enter"
      class={[
        "absolute block text-left rounded-md px-1.5 py-1 overflow-hidden cursor-pointer shadow-sm pointer-events-auto focus:outline-none focus-visible:ring-2 focus-visible:ring-paprika",
        appt_block_class(@appt.status)
      ]}
      style={appointment_block_style(@appt, @lane, @lanes)}
      phx-click="edit_appointment"
      phx-value-id={@appt.id}
      phx-stop-propagation
      draggable={to_string(@appt.status in ~w(requested accepted))}
      data-appt-id={@appt.id}
      aria-label={
        "#{MehungryWeb.DateFmt.strftime(@appt.scheduled_at, "%H:%M")} · " <>
          "#{MehungryWeb.SessionTitle.for_professional(@appt, appt_party_label(@appt, @full_names))} · #{appt_party_label(@appt, @full_names)}"
      }
      title={
        Enum.join(
          [
            "#{MehungryWeb.DateFmt.strftime(@appt.scheduled_at, "%H:%M")} · #{@party}",
            @appt.status in ~w(requested accepted) && gettext("Drag to move, or click to edit")
          ]
          |> Enum.filter(& &1),
          " — "
        )
      }
    >
      <span class="flex items-center gap-1 text-xs font-semibold leading-tight">
        <.status_icon status={@appt.status} class="w-3 h-3" />
        <span class="tabular-nums">{MehungryWeb.DateFmt.strftime(@appt.scheduled_at, "%H:%M")}</span>
        <%!-- A short session's block has room for one line (8-B): the client's
             name goes on it, not under it where it was cut off. --%>
        <span :if={@short} class="truncate">· {@party}</span>
        <span :if={not @short and not @compact} class="truncate">· {MehungryWeb.SessionTitle.for_professional(
          @appt,
          @party
        )}</span>
        <.modality_icon appointment={@appt} class="w-3 h-3 ml-auto" />
      </span>
      <span :if={not @short} class="block text-xs leading-tight truncate opacity-90">{@party}</span>
    </div>
    """
  end

  # Under half an hour the block is drawn one line tall.
  defp short_block?(%{scheduled_at: at, ends_at: %NaiveDateTime{} = ends}),
    do: NaiveDateTime.diff(ends, at, :minute) < 30

  defp short_block?(_appt), do: false

  # Seven hourly columns, Monday first. A click on an empty hour opens a new
  # appointment on that day and hour; a day's heading opens that day.
  attr(:days, :list, required: true)
  attr(:by_date, :map, required: true)
  attr(:availabilities, :list, required: true)
  attr(:today, :any, required: true)
  attr(:closed, :map, default: %{})
  attr(:full_names, :map, default: %{})

  defp week_view(assigns) do
    ~H"""
    <div id="week-view" class="overflow-x-auto">
      <div class="min-w-[520px]">
        <div class="grid grid-cols-[2.75rem_repeat(7,minmax(0,1fr))] mb-1">
          <div></div>
          <button
            :for={day <- @days}
            type="button"
            phx-click={
              JS.push("select_date", value: %{date: Date.to_iso8601(day)})
              |> JS.push("set_view", value: %{view: "day"})
            }
            class={[
              "text-center text-xs py-1 rounded-md hover:bg-ink-panel2 transition",
              day == @today && "text-basil font-bold",
              day != @today && "text-parchment"
            ]}
          >
            {MehungryWeb.DateFmt.strftime(day, "%a %-d")}
            <span :if={@closed[day]} class="block text-xs text-parchment-dim font-normal">
              {@closed[day]}
            </span>
          </button>
        </div>
        <%!-- The whole 06:00–22:00 day, in the page — no scrolling box (rule 7).
             Appointments can be dragged to another day or time (Phase 4). --%>
        <div
          id="week-drop"
          class="pt-2"
          phx-hook="DragReschedule"
          data-start-hour="6"
          data-hour-px="52"
        >
          <div class="grid grid-cols-[2.75rem_repeat(7,minmax(0,1fr))]">
            <div class="relative" style={"height: #{agenda_height_px()}px;"}>
              <span
                :for={hour <- agenda_hours()}
                class="absolute right-1 text-xs text-parchment-dim select-none -translate-y-2"
                style={"top: #{(hour - 6) * 52}px;"}
              >
                {format_time(hour, 0)}
              </span>
            </div>
            <div
              :for={day <- @days}
              id={"week-day-#{Date.to_iso8601(day)}"}
              data-date={Date.to_iso8601(day)}
              class={["relative border-l border-ink-panel2/60", @closed[day] && "bg-ink-panel2/40"]}
              style={"height: #{agenda_height_px()}px;"}
            >
              <div
                :for={hour <- agenda_hours()}
                class="absolute left-0 right-0 border-t border-ink-panel2/60 cursor-pointer hover:bg-ink-panel2/30 transition"
                style={hour_line_style(hour)}
                phx-click="new_appointment"
                phx-value-hour={hour}
                phx-value-date={Date.to_iso8601(day)}
              >
              </div>
              <div
                :for={
                  window <-
                    if(@closed[day], do: [], else: availability_windows_for(@availabilities, day))
                }
                class="absolute left-0.5 right-0.5 bg-basil/5 border-l-2 border-basil/40 pointer-events-none rounded-sm"
                style={availability_block_style(window)}
              >
              </div>
              <div class="absolute inset-x-0.5 top-0 bottom-0 pointer-events-none">
                <%= for {appt, lane, lanes} <- day_appointment_layout(day_appointments(@by_date, day)) do %>
                  <.appointment_block
                    full_names={@full_names}
                    appt={appt}
                    lane={lane}
                    lanes={lanes}
                    compact
                  />
                <% end %>
              </div>
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # The next two weeks as a list, grouped by day — the view that reads best on a phone.
  attr(:by_date, :map, required: true)
  attr(:dates, :list, required: true)
  attr(:today, :any, required: true)
  attr(:full_names, :map, default: %{})

  # The days of `dates` that have sessions, in order, from the grouping made
  # once per load.
  defp agenda_view(assigns) do
    assigns =
      assign(
        assigns,
        :by_day,
        for(
          date <- assigns.dates,
          appts = day_appointments(assigns.by_date, date),
          appts != [],
          do: {date, appts}
        )
      )

    ~H"""
    <div id="agenda-view">
      <p :if={@by_day == []} class="text-parchment-dim text-sm py-8 text-center">
        {gettext("No appointments in these two weeks.")}
      </p>
      <section :for={{date, appts} <- @by_day} class="mb-4">
        <h4 class={[
          "text-xs font-semibold uppercase tracking-wide mb-1",
          date == @today && "text-basil",
          date != @today && "text-parchment-dim"
        ]}>
          {MehungryWeb.DateFmt.strftime(date, "%A %-d %B")}
        </h4>
        <ul class="divide-y divide-ink-panel2 border border-ink-panel2 rounded-lg">
          <li :for={appt <- appts} id={"agenda-appt-#{appt.id}"}>
            <%!-- A button, so the keyboard opens it too (5-H). --%>
            <button
              type="button"
              phx-click="edit_appointment"
              phx-value-id={appt.id}
              class={[
                "w-full text-left flex flex-wrap items-center gap-x-3 gap-y-0.5 px-3 py-2 cursor-pointer hover:bg-ink-panel2/40 focus:outline-none focus-visible:ring-2 focus-visible:ring-paprika",
                appt.status in ["declined", "cancelled", "no_show"] && "opacity-60"
              ]}
            >
              <span class="w-24 flex-shrink-0 text-sm text-parchment tabular-nums">
                {MehungryWeb.DateFmt.strftime(appt.scheduled_at, "%H:%M")}<span :if={appt.ends_at}>–{MehungryWeb.DateFmt.strftime(
                  appt.ends_at,
                  "%H:%M"
                )}</span>
              </span>
              <span class={[
                "flex items-center gap-1 w-28 flex-shrink-0 text-xs",
                appt.status == "requested" && "text-amber-400",
                appt.status == "accepted" && "text-basil",
                appt.status not in ["requested", "accepted"] && "text-parchment-dim"
              ]}>
                <.status_icon status={appt.status} decorative />{status_label(appt.status)}
              </span>
              <span class="order-last basis-full sm:order-none sm:basis-auto min-w-0 sm:flex-1 text-sm text-parchment truncate">
                {MehungryWeb.SessionTitle.for_professional(appt, appt_party_label(appt, @full_names))}
                <span class="text-parchment-dim">· {appt_party_label(appt, @full_names)}</span>
              </span>
              <span class="ml-auto text-parchment-dim"><.modality_icon
                appointment={appt}
                class="w-4 h-4"
              /></span>
            </button>
          </li>
        </ul>
      </section>
    </div>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-6xl">
      <!-- Header: title + compact Google Calendar status -->
      <div class="flex items-center justify-between gap-3 mb-6">
        <h1 class="text-2xl font-display font-bold text-parchment">{gettext("Schedule")}</h1>
        <%= if @google_connected do %>
          <div class="flex items-center gap-2 flex-shrink-0">
            <span class="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-full bg-basil/15 border border-basil/40 text-basil text-xs font-medium">
              <.icon name="hero-check-circle-solid" class="w-4 h-4" />
              {gettext("Google Calendar synced")}
            </span>
            <.link
              href={~p"/nutritionist/google-calendar/disconnect"}
              method="delete"
              data-confirm={
                gettext("Disconnect Google Calendar? Accepted appointments will stop syncing.")
              }
              class="text-parchment-dim hover:text-red-200 text-xs underline"
            >
              {gettext("Disconnect")}
            </.link>
          </div>
        <% end %>
        <%= if !@google_connected and @google_calendar_available do %>
          <.link
            href={~p"/nutritionist/google-calendar/connect"}
            class="flex-shrink-0 inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg border border-ink-panel2 text-parchment-dim hover:text-parchment hover:border-paprika/50 text-xs font-medium transition"
          >
            <.icon name="hero-calendar-days" class="w-4 h-4" />
            {gettext("Connect Google Calendar")}
          </.link>
        <% end %>
      </div>

      <div class="grid grid-cols-1 lg:grid-cols-3 gap-6">
        <!-- LEFT RAIL: triage + navigate + booking link. On a phone the rail
             dissolves (`contents`) so its cards take their own place in the
             grid: Needs you, then the schedule, then the month, then the link. -->
        <div class="contents lg:block lg:col-span-1 lg:space-y-6">
          <!-- Needs you (pending requests) — always present so the layout never reflows -->
          <div id="needs-you" class="order-1 bg-ink-panel border border-ink-panel2 rounded-xl p-4">
            <h2 class="flex items-center gap-2 text-parchment font-semibold text-sm mb-3">
              {gettext("Needs you")}
              <span class={[
                "min-w-5 h-5 px-1.5 inline-flex items-center justify-center rounded-full text-xs font-bold",
                (@pending_requests != [] or @cancellations != []) && "bg-amber-500 text-ink",
                (@pending_requests == [] and @cancellations == []) &&
                  "bg-ink-panel2 text-parchment-dim"
              ]}>
                {length(@pending_requests) + length(@cancellations)}
              </span>
            </h2>

            <div :if={@cancellations != []} class="space-y-2 mb-3" id="client-cancellations">
              <div
                :for={c <- @cancellations}
                id={"cancellation-#{c.notification_id}"}
                class="bg-red-500/10 border border-red-500/30 rounded-lg p-3"
              >
                <p class="text-red-200 text-xs uppercase tracking-wide">
                  {gettext("Cancelled by client")}
                </p>
                <p class="text-parchment text-sm font-medium truncate">
                  {client_display(c.appointment.client, @full_names)} · {MehungryWeb.SessionTitle.for_professional(
                    c.appointment,
                    client_display(c.appointment.client, @full_names)
                  )}
                </p>
                <div class="flex items-center gap-2">
                  <p class="text-parchment-dim text-xs line-through flex-1">
                    {MehungryWeb.DateFmt.strftime(c.appointment.scheduled_at, "%a %-d %b, %H:%M")}
                  </p>
                  <button
                    type="button"
                    phx-click="dismiss_cancellation"
                    phx-value-id={c.notification_id}
                    class="text-parchment-dim hover:text-parchment text-xs underline"
                  >
                    {gettext("Got it")}
                  </button>
                </div>
              </div>
            </div>

            <%= if @pending_requests == [] do %>
              <p :if={@cancellations == []} class="text-parchment-dim text-xs">
                {gettext("You're all caught up.")}
              </p>
            <% else %>
              <div class="space-y-3">
                <%= for req <- @pending_requests do %>
                  <form
                    phx-submit="accept_appointment"
                    x-data="{ link: false }"
                    class="bg-ink-panel2/40 border border-ink-panel2 rounded-lg p-3"
                  >
                    <input type="hidden" name="appointment_id" value={req.id} />
                    <p class="text-parchment text-sm font-medium truncate">
                      {appt_party_label(req, @full_names)} · {MehungryWeb.SessionTitle.for_professional(
                        req,
                        appt_party_label(req, @full_names)
                      )}
                    </p>
                    <p
                      :if={non_client_booker?(req, @clients)}
                      class="text-amber-200 text-xs uppercase tracking-wide"
                    >
                      {gettext("Not yet your client")}
                    </p>
                    <%!-- The client moved a session to this time (C-5). --%>
                    <p
                      :if={req.client_rescheduled_at}
                      data-role="moved-by-client"
                      class="text-amber-200 text-xs uppercase tracking-wide"
                    >
                      {gettext("Moved by the client")}
                    </p>
                    <p class="text-parchment-dim text-xs mb-2">
                      {MehungryWeb.LocalTime.strftime_zoned(
                        request_utc(req, @tz),
                        @tz,
                        "%a %-d %b, %H:%M"
                      )}
                      <span :if={
                        MehungryWeb.ClientClock.note(
                          request_utc(req, @tz),
                          @tz,
                          @client_zones[req.client_id]
                        )
                      }>
                        · {MehungryWeb.ClientClock.note(
                          request_utc(req, @tz),
                          @tz,
                          @client_zones[req.client_id]
                        )}
                      </span>
                      <%= if req.notes && req.notes != "" do %>
                        · “{req.notes}”
                      <% end %>
                    </p>
                    <div x-show="link" x-cloak class="mb-2">
                      <input
                        type="url"
                        name="meeting_url"
                        placeholder={gettext("Video call link (optional)")}
                        class="w-full bg-ink border border-ink-panel2 rounded px-2 py-1.5 text-xs text-parchment focus:outline-none focus:border-paprika"
                      />
                    </div>
                    <div class="flex flex-wrap items-center gap-2">
                      <%= if non_client_booker?(req, @clients) do %>
                        <.action
                          type="submit"
                          name="invite"
                          value="true"
                          variant={:primary}
                          size={:sm}
                          phx-disable-with={gettext("Accepting...")}
                        >
                          {gettext("Accept & invite as client")}
                        </.action>
                        <.action
                          type="submit"
                          variant={:secondary}
                          size={:sm}
                          phx-disable-with={gettext("Accepting...")}
                        >
                          {gettext("Accept only")}
                        </.action>
                      <% else %>
                        <.action
                          type="submit"
                          variant={:primary}
                          size={:sm}
                          phx-disable-with={gettext("Accepting...")}
                        >
                          {gettext("Accept")}
                        </.action>
                      <% end %>
                      <%= unless @google_connected do %>
                        <button
                          type="button"
                          x-show="!link"
                          x-on:click="link = true"
                          class="text-parchment-dim hover:text-parchment text-xs underline"
                        >
                          {gettext("+ video link")}
                        </button>
                      <% end %>
                      <button
                        type="button"
                        phx-click="decline_appointment"
                        phx-value-id={req.id}
                        data-confirm={gettext("Decline this request?")}
                        class="ml-auto text-parchment-dim hover:text-red-200 text-xs"
                      >
                        {gettext("Decline")}
                      </button>
                    </div>
                  </form>
                <% end %>
              </div>
            <% end %>
          </div>

          <!-- Month navigator -->
          <div
            id="month-navigator"
            class="order-3 bg-ink-panel border border-ink-panel2 rounded-xl p-4"
          >
            <div class="flex items-center justify-between mb-3">
              <button
                type="button"
                phx-click="prev_month"
                aria-label={gettext("Previous month")}
                class="text-parchment-dim hover:text-parchment p-1.5 rounded-lg hover:bg-ink-panel2 transition"
              >
                <.icon name="hero-chevron-left-solid" class="w-4 h-4" />
              </button>
              <h2 class="text-parchment font-semibold text-sm">
                {MehungryWeb.DateFmt.strftime(@current_month, "%B %Y")}
              </h2>
              <button
                type="button"
                phx-click="next_month"
                aria-label={gettext("Next month")}
                class="text-parchment-dim hover:text-parchment p-1.5 rounded-lg hover:bg-ink-panel2 transition"
              >
                <.icon name="hero-chevron-right-solid" class="w-4 h-4" />
              </button>
            </div>

            <div class="grid grid-cols-7 mb-1">
              <%= for d <- [gettext("Mo"), gettext("Tu"), gettext("We"), gettext("Th"), gettext("Fr"), gettext("Sa"), gettext("Su")] do %>
                <div class="text-center text-xs font-medium text-parchment-dim">{d}</div>
              <% end %>
            </div>

            <%= for week <- calendar_days(@current_month) do %>
              <div class="grid grid-cols-7">
                <%= for day <- week do %>
                  <button
                    type="button"
                    phx-click="select_date"
                    phx-value-date={Date.to_iso8601(day)}
                    aria-label={MehungryWeb.DateFmt.strftime(day, "%A %-d %B %Y")}
                    aria-current={(day == @selected_date && "date") || nil}
                    class={[
                      "aspect-square flex flex-col items-center justify-center rounded-lg text-xs transition",
                      day.month != @current_month.month && "opacity-40",
                      day == @selected_date && "ring-2 ring-inset ring-parchment font-semibold",
                      day != @selected_date && "hover:bg-ink-panel2"
                    ]}
                  >
                    <span class={[
                      day == @today && "text-basil font-bold",
                      day != @today && "text-parchment"
                    ]}>{day.day}</span>
                    <span class="flex gap-0.5 h-1.5 mt-0.5">
                      <%= for status <- day_status_dots(@by_date, day) do %>
                        <span class={dot_class(status)}></span>
                      <% end %>
                    </span>
                  </button>
                <% end %>
              </div>
            <% end %>
          </div>

          <!-- Public booking link -->
          <%= if booking_link?(@public_url) do %>
            <div class="order-4 bg-ink-panel border border-ink-panel2 rounded-xl p-4">
              <label for="booking-link" class="block text-parchment-dim text-xs mb-2">
                {gettext("Your public booking link")}
              </label>
              <div class="flex gap-2">
                <input
                  id="booking-link"
                  type="text"
                  readonly
                  value={@public_url}
                  class="flex-1 min-w-0 bg-ink border border-ink-panel2 rounded px-2 py-1.5 text-xs text-parchment"
                />
                <button
                  id="copy-booking-link"
                  type="button"
                  phx-hook="Copy"
                  data-to="#booking-link"
                  data-copied-label={gettext("Copied!")}
                  class="flex-shrink-0 px-3 py-1.5 rounded-lg border border-line text-parchment text-xs hover:bg-ink-panel2 transition"
                >
                  <span>{gettext("Copy")}</span>
                </button>
              </div>
            </div>
          <% end %>
        </div>

        <!-- RIGHT STAGE: the schedule (day / week / agenda), always visible -->
        <div id="schedule" class="order-2 lg:order-none lg:col-span-2">
          <div class="bg-ink-panel border border-ink-panel2 rounded-xl p-4">
            <!-- Stage header -->
            <div class="flex flex-wrap items-center justify-between gap-3 mb-4">
              <div class="flex items-center gap-1 min-w-0">
                <button
                  type="button"
                  phx-click="shift"
                  phx-value-dir="prev"
                  aria-label={gettext("Previous")}
                  class="text-parchment-dim hover:text-parchment p-1.5 rounded-lg hover:bg-ink-panel2 transition"
                >
                  <.icon name="hero-chevron-left-solid" class="w-4 h-4" />
                </button>
                <button
                  type="button"
                  phx-click="shift"
                  phx-value-dir="next"
                  aria-label={gettext("Next")}
                  class="text-parchment-dim hover:text-parchment p-1.5 rounded-lg hover:bg-ink-panel2 transition"
                >
                  <.icon name="hero-chevron-right-solid" class="w-4 h-4" />
                </button>
                <div class="min-w-0 ml-1">
                  <h3 class="text-parchment font-semibold truncate">
                    {stage_title(@view, @selected_date)}
                  </h3>
                  <p :if={@view == "day"} class="text-parchment-dim text-xs mt-0.5">
                    {ngettext(
                      "%{count} appointment",
                      "%{count} appointments",
                      length(day_appointments(@by_date, @selected_date)),
                      count: length(day_appointments(@by_date, @selected_date))
                    )}
                  </p>
                </div>
              </div>
              <div class="flex items-center gap-2 flex-shrink-0">
                <div
                  id="view-switch"
                  role="tablist"
                  aria-label={gettext("View")}
                  class="inline-flex rounded-lg border border-ink-panel2 p-0.5"
                >
                  <button
                    :for={v <- ~w(day week agenda)}
                    type="button"
                    role="tab"
                    aria-selected={to_string(@view == v)}
                    phx-click="set_view"
                    phx-value-view={v}
                    class={[
                      "tap-target px-2.5 py-1 rounded-md text-xs transition",
                      if(@view == v,
                        do: "bg-ink-panel2 text-parchment",
                        else: "text-parchment-dim hover:text-parchment"
                      )
                    ]}
                  >
                    {view_label(v)}
                  </button>
                </div>
                <button
                  type="button"
                  phx-click="select_date"
                  phx-value-date={Date.to_iso8601(@today)}
                  class="px-2.5 py-1.5 rounded-lg bg-ink-panel2 hover:bg-ink text-parchment-dim text-xs transition"
                >
                  {gettext("Today")}
                </button>
                <.action type="button" variant={:primary} size={:sm} phx-click="new_appointment">
                  {gettext("+ New")}
                </.action>
              </div>
            </div>

            <%= if @availabilities == [] do %>
              <p class="text-parchment-dim text-xs mb-3">
                {gettext("Tip: set your weekly availability in your profile so clients can book you.")}
              </p>
            <% end %>

            <p
              :if={@view == "day" && closed_label(@selected_date, @days_off, @tz)}
              id="closed-day"
              class="mb-3 rounded-lg border border-ink-panel2 bg-ink-panel2/50 px-3 py-2 text-xs text-parchment-dim"
            >
              {closed_label(@selected_date, @days_off, @tz)} · {gettext(
                "no times are offered to clients"
              )}
            </p>

            <%= case @view do %>
              <% "week" -> %>
                <.week_view
                  days={week_days(@selected_date)}
                  by_date={@by_date}
                  availabilities={@availabilities}
                  today={@today}
                  closed={Map.new(week_days(@selected_date), &{&1, closed_label(&1, @days_off, @tz)})}
                  full_names={@full_names}
                />
              <% "agenda" -> %>
                <.agenda_view
                  by_date={@by_date}
                  dates={agenda_dates(@selected_date)}
                  today={@today}
                  full_names={@full_names}
                />
              <% _ -> %>
                <!-- Hourly agenda -->
                <div
                  id="day-view"
                  phx-hook="DragReschedule"
                  data-start-hour="6"
                  data-hour-px="52"
                >
                  <div
                    class="relative"
                    data-date={Date.to_iso8601(@selected_date)}
                    style={"height: #{agenda_height_px()}px;"}
                  >
                    <!-- Hour gridlines + labels + clickable empty slots -->
                    <%= for hour <- agenda_hours() do %>
                      <div
                        class="absolute left-0 right-0 border-t border-ink-panel2/60 group cursor-pointer hover:bg-ink-panel2/30 transition"
                        style={hour_line_style(hour)}
                        phx-click="new_appointment"
                        phx-value-hour={hour}
                      >
                        <span class="absolute -top-2 left-0 w-12 text-right pr-2 text-xs text-parchment-dim select-none">
                          {format_time(hour, 0)}
                        </span>
                      </div>
                    <% end %>

                    <!-- Availability shading -->
                    <%= for window <- availability_windows_for(@availabilities, @selected_date) do %>
                      <div
                        class="absolute left-14 right-2 bg-basil/5 border-l-2 border-basil/40 pointer-events-none rounded-sm"
                        style={availability_block_style(window)}
                      >
                      </div>
                    <% end %>

                    <!-- Google Calendar busy shading (personal, non-bookable) -->
                    <%= for window <- busy_windows_for(@day_busy, @selected_date, @tz) do %>
                      <div
                        class="absolute left-14 right-2 bg-ink-panel2/70 border-l-2 border-parchment-dim/40 pointer-events-none rounded-sm overflow-hidden"
                        style={availability_block_style(window)}
                        title={gettext("Busy (Google Calendar)")}
                      >
                        <span class="text-xs text-parchment-dim pl-1 select-none">{gettext("Busy")}</span>
                      </div>
                    <% end %>

                    <!-- Appointment blocks (overlapping ones split into side-by-side lanes) -->
                    <div class="absolute left-14 right-2 top-0 bottom-0 pointer-events-none">
                      <%= for {appt, lane, lanes} <- day_appointment_layout(day_appointments(@by_date, @selected_date)) do %>
                        <.appointment_block
                          full_names={@full_names}
                          appt={appt}
                          lane={lane}
                          lanes={lanes}
                        />
                      <% end %>
                    </div>
                  </div>
                </div>
            <% end %>

            <!-- Legend: shape/icon as well as colour -->
            <div class="flex flex-wrap items-center gap-3 mt-3 text-xs text-parchment-dim">
              <span class="flex items-center gap-1 text-basil">
                <.status_icon status="accepted" decorative />
                <span class="text-parchment-dim">{gettext("Accepted")}</span>
              </span>
              <span class="flex items-center gap-1 text-amber-400">
                <.status_icon status="requested" decorative />
                <span class="text-parchment-dim">{gettext("Requested")}</span>
              </span>
              <span class="flex items-center gap-1">
                <.status_icon status="cancelled" decorative />{gettext("Declined or cancelled")}
              </span>
              <span class="flex items-center gap-1">
                <.icon name="hero-building-office" class="w-3.5 h-3.5" />{gettext("In person")}
              </span>
              <span class="flex items-center gap-1">
                <.icon name="hero-video-camera" class="w-3.5 h-3.5" />{gettext("Online")}
              </span>
              <span class="flex items-center gap-1">
                <span class="w-2 h-2 rounded-full bg-basil/30"></span>{gettext("Available")}
              </span>
              <%= if @google_connected do %>
                <span class="flex items-center gap-1"><span class="w-2 h-2 rounded-full bg-ink-panel2 border border-parchment-dim/40"></span>{gettext(
                  "Busy"
                )}</span>
              <% end %>
            </div>
          </div>
        </div>
      </div>

      <!-- Appointment modal -->
      <.modal
        :if={@pending_move}
        id="move-modal"
        size={:sm}
        show
        on_cancel={JS.push("cancel_move")}
        title={gettext("Move this appointment?")}
      >
        <p class="text-sm text-parchment">
          {gettext("%{who} — from %{from} to %{to}.",
            who: appt_party_label(@pending_move.appt, @full_names),
            from:
              @pending_move.appt.scheduled_at
              |> Mehungry.Time.to_local(@tz)
              |> MehungryWeb.DateFmt.strftime("%a %-d %b, %H:%M"),
            to: MehungryWeb.DateFmt.strftime(@pending_move.to, "%a %-d %b, %H:%M")
          )}
        </p>
        <p
          :if={
            @pending_move.appt.client_id && MehungryWeb.ClientNames.email(@pending_move.appt.client)
          }
          class="mt-1 text-xs text-parchment-dim"
        >
          {gettext("The client gets an email with the new time and a fresh calendar invite.")}
        </p>
        <div
          :if={@pending_move[:clashes] not in [nil, []]}
          id="move-overlap"
          role="alert"
          class="mt-3 rounded-lg border border-status-warn/50 bg-status-warn/10 px-3 py-2 text-sm"
        >
          <p class="font-semibold text-parchment">{gettext("This overlaps another session:")}</p>
          <ul class="mt-1 text-parchment-dim text-xs">
            <li :for={other <- @pending_move.clashes}>
              {appt_party_label(other, @full_names)} · {Mehungry.Time.to_local(
                other.scheduled_at,
                @tz
              )
              |> MehungryWeb.DateFmt.strftime("%a %-d %b, %H:%M")}
            </li>
          </ul>
        </div>
        <div class="mt-5 flex justify-end gap-2">
          <.action variant={:secondary} size={:sm} phx-click="cancel_move">
            {gettext("Keep the old time")}
          </.action>
          <.action size={:sm} phx-click="confirm_move">{gettext("Move")}</.action>
        </div>
      </.modal>

      <.modal :if={@show_modal} id="appointment-modal" show on_cancel={JS.push("close_modal")}>
        <h3 id="appointment-modal-title" class="text-parchment font-semibold mb-4">
          {if @editing_appointment, do: gettext("Edit Appointment"), else: gettext("New Appointment")}
        </h3>

        <.form
          :let={f}
          for={@appointment_changeset}
          id="appointment-form"
          phx-change="appointment_form_change"
          phx-submit="save_appointment"
          class="space-y-4"
        >
          <!-- Booked by someone who is not a client yet: the person is fixed, and
               can be invited from here. -->
          <div
            :if={@editing_appointment && non_client_booker?(@editing_appointment, @clients)}
            id="booker-not-client"
            class="bg-amber-500/10 border border-amber-500/30 rounded-lg p-3 space-y-2"
          >
            <input type="hidden" name="appointment[client_id]" value={@editing_appointment.client_id} />
            <p class="text-parchment text-sm font-medium">
              {client_display(@editing_appointment.client, @full_names)}
            </p>
            <p class="text-amber-200 text-xs">
              {gettext(
                "Booked through your public profile — not yet your client. Invite them to open a client file, message them and plan their meals."
              )}
            </p>
            <%= if MapSet.member?(@invited_ids, @editing_appointment.client_id) do %>
              <p class="text-parchment-dim text-xs inline-flex items-center gap-1.5">
                <.icon name="hero-clock" class="w-4 h-4" />
                {gettext("Invitation sent — waiting for them to accept.")}
              </p>
            <% else %>
              <.action
                type="button"
                variant={:primary}
                size={:sm}
                phx-click="invite_booker"
                phx-value-id={@editing_appointment.id}
              >
                {gettext("Invite as client")}
              </.action>
            <% end %>
          </div>

          <!-- Client selector (internal or external) -->
          <div
            :if={!(@editing_appointment && non_client_booker?(@editing_appointment, @clients))}
            x-data={"{ clientType: '#{initial_client_type(@editing_appointment)}' }"}
          >
            <label class="block text-sm text-parchment-dim mb-1">{gettext("Client")}</label>

            <!-- Toggle -->
            <div class="flex gap-1 mb-2 p-0.5 bg-ink rounded-lg w-fit">
              <button
                type="button"
                x-on:click="clientType = 'internal'"
                x-bind:class="clientType === 'internal' ? 'bg-parchment text-ink' : 'text-parchment-dim hover:text-parchment'"
                class="px-3 py-1 rounded-md text-xs font-medium transition"
              >{gettext("M3Hungry Client")}</button>
              <button
                type="button"
                x-on:click="clientType = 'external'"
                x-bind:class="clientType === 'external' ? 'bg-parchment text-ink' : 'text-parchment-dim hover:text-parchment'"
                class="px-3 py-1 rounded-md text-xs font-medium transition"
              >{gettext("External Client")}</button>
            </div>

            <!-- Internal: dropdown of assigned clients -->
            <div x-show="clientType === 'internal'" x-cloak>
              <select
                id="appointment_client_id"
                name="appointment[client_id]"
                x-bind:disabled="clientType !== 'internal'"
                class="w-full bg-ink-panel2 border border-ink-panel2 rounded-lg px-3 py-2 text-parchment text-sm focus:outline-none focus:border-paprika"
              >
                <option value="">{gettext("Select client...")}</option>
                <%= for assignment <- @clients do %>
                  <option
                    value={assignment.client.id}
                    selected={
                      (@editing_appointment &&
                         @editing_appointment.client_id == assignment.client.id) ||
                        @modal_client_id == assignment.client.id
                    }
                  >
                    {MehungryWeb.ClientNames.name(assignment.client, @full_names)}
                  </option>
                <% end %>
              </select>
            </div>

            <!-- External: free-text name -->
            <div x-show="clientType === 'external'" x-cloak>
              <input
                type="text"
                name="appointment[external_client_name]"
                aria-label={gettext("External client name")}
                x-bind:disabled="clientType !== 'external'"
                value={Ecto.Changeset.get_field(@appointment_changeset, :external_client_name)}
                placeholder={gettext("Client name (external)")}
                class="w-full bg-ink-panel2 border border-ink-panel2 rounded-lg px-3 py-2 text-parchment text-sm focus:outline-none focus:border-paprika"
              />
            </div>
          </div>

          <!-- Title -->
          <div>
            <label for="appointment_title" class="block text-sm text-parchment-dim mb-1">{gettext(
              "Title"
            )}</label>
            <.input
              field={f[:title]}
              type="text"
              placeholder={gettext("Initial consultation")}
              class="w-full"
            />
          </div>

          <%!-- The service sets the length; a new session can repeat (6-E). --%>
          <div :if={is_nil(@editing_appointment) and @services != []}>
            <label for="appointment_service" class="block text-sm text-parchment-dim mb-1">
              {gettext("Service")}
            </label>
            <select
              id="appointment_service"
              name="appointment[professional_service_id]"
              class="w-full rounded-lg border border-ink-panel2 bg-ink px-3 py-2 text-sm text-parchment"
            >
              <option value="">{gettext("— None —")}</option>
              <option
                :for={svc <- @services}
                value={svc.id}
                selected={to_string(svc.id) == assigns[:form_service_id]}
              >
                {MehungryWeb.SessionTitle.service_label(svc)}{if svc.duration_minutes,
                  do: gettext(" · %{count} min", count: svc.duration_minutes)}
              </option>
            </select>
          </div>
          <div :if={is_nil(@editing_appointment)} class="flex flex-wrap items-end gap-3">
            <label class="block">
              <span class="block text-sm text-parchment-dim mb-1">{gettext("Repeat")}</span>
              <select
                id="appointment_repeat_every"
                name="appointment[repeat_every]"
                class="min-w-48 rounded-lg border border-ink-panel2 bg-ink pl-3 pr-9 py-2 text-sm text-parchment"
              >
                <option value="">{gettext("Doesn't repeat")}</option>
                <option value="1" selected={assigns[:form_repeat_every] == "1"}>
                  {gettext("Every week")}
                </option>
                <option value="2" selected={assigns[:form_repeat_every] == "2"}>
                  {gettext("Every 2 weeks")}
                </option>
                <option value="4" selected={assigns[:form_repeat_every] == "4"}>
                  {gettext("Every 4 weeks")}
                </option>
              </select>
            </label>
            <label :if={assigns[:form_repeat_every] not in [nil, ""]} class="block">
              <span class="block text-sm text-parchment-dim mb-1">{gettext("Times")}</span>
              <input
                id="appointment_repeat_times"
                type="number"
                name="appointment[repeat_times]"
                min="2"
                max="12"
                value={assigns[:form_repeat_times] || "4"}
                class="w-20 rounded-lg border border-ink-panel2 bg-ink px-3 py-2 text-sm text-parchment"
              />
            </label>
          </div>

          <!-- In person / online -->
          <div>
            <label for="appointment_modality" class="block text-sm text-parchment-dim mb-1">{gettext(
              "Where"
            )}</label>
            <.input
              field={f[:modality]}
              id="appointment_modality"
              type="select"
              options={modality_options(@offered_modalities)}
            />
          </div>

          <!-- Date -->
          <div>
            <label for="appointment_date" class="block text-sm text-parchment-dim mb-1">{gettext(
              "Date"
            )}</label>
            <input
              id="appointment_date"
              type="date"
              name="appointment[date]"
              value={@form_date}
              class="w-full bg-ink-panel2 border border-ink-panel2 rounded-lg px-3 py-2 text-parchment text-sm focus:outline-none focus:border-paprika"
            />
          </div>

          <!-- From / Until time row -->
          <div class="grid grid-cols-2 gap-3">
            <div>
              <label for="appointment_start_hour" class="block text-sm text-parchment-dim mb-1">{gettext(
                "From"
              )}</label>
              <div class="flex gap-1">
                <select
                  id="appointment_start_hour"
                  name="appointment[start_hour]"
                  class="flex-1 bg-ink-panel2 border border-ink-panel2 rounded-lg px-2 py-2 text-parchment text-sm focus:outline-none focus:border-paprika"
                >
                  <%= for {label, h} <- hour_options() do %>
                    <option value={h} selected={h == @form_start_hour}>{label}</option>
                  <% end %>
                </select>
                <select
                  name="appointment[start_minute]"
                  aria-label={gettext("Start minute")}
                  class="w-16 bg-ink-panel2 border border-ink-panel2 rounded-lg px-2 py-2 text-parchment text-sm focus:outline-none focus:border-paprika"
                >
                  <%= for {label, m} <- minute_options() do %>
                    <option value={m} selected={m == @form_start_minute}>{label}</option>
                  <% end %>
                </select>
              </div>
            </div>
            <div>
              <label for="appointment_end_hour" class="block text-sm text-parchment-dim mb-1">{gettext(
                "Until"
              )}</label>
              <div class="flex gap-1">
                <select
                  id="appointment_end_hour"
                  name="appointment[end_hour]"
                  class="flex-1 bg-ink-panel2 border border-ink-panel2 rounded-lg px-2 py-2 text-parchment text-sm focus:outline-none focus:border-paprika"
                >
                  <%= for {label, h} <- hour_options() do %>
                    <option value={h} selected={h == @form_end_hour}>{label}</option>
                  <% end %>
                </select>
                <select
                  name="appointment[end_minute]"
                  aria-label={gettext("End minute")}
                  class="w-16 bg-ink-panel2 border border-ink-panel2 rounded-lg px-2 py-2 text-parchment text-sm focus:outline-none focus:border-paprika"
                >
                  <%= for {label, m} <- minute_options() do %>
                    <option value={m} selected={m == @form_end_minute}>{label}</option>
                  <% end %>
                </select>
              </div>
            </div>
          </div>

          <!-- Notes -->
          <div>
            <label for="appointment_notes" class="block text-sm text-parchment-dim mb-1">{gettext(
              "Session notes (optional)"
            )}</label>
            <.input
              field={f[:notes]}
              type="textarea"
              rows="3"
              placeholder={gettext("Notes from the session...")}
              class="w-full"
            />
          </div>

          <%!-- C-1: a no-show says so, and says what happened to the money. --%>
          <div
            :if={@editing_appointment && @editing_appointment.status == "no_show"}
            id="no-show-strip"
            class="rounded-lg border border-ink-panel2 px-3 py-2 text-xs text-parchment-dim space-y-1"
          >
            <p class="font-semibold text-parchment">{gettext("Marked as a no-show.")}</p>
            <p :if={@editing_paid?}>{gettext("The card payment was not refunded.")}</p>
            <p :if={@editing_appointment.practice_paid_at}>
              {gettext(
                "A payment recorded at the practice is still on this session. To change it, undo the no-show first."
              )}
            </p>
          </div>

          <!-- Pending request: accept / decline inline (consistent with the triage card) -->
          <%= if @editing_appointment && @editing_appointment.status == "requested" do %>
            <div class="flex items-center gap-2 bg-amber-500/10 border border-amber-500/30 rounded-lg p-3 mb-1">
              <p class="text-amber-200 text-xs flex-1">{gettext("This is a pending request.")}</p>
              <.action
                type="button"
                variant={:primary}
                size={:sm}
                phx-click="accept_appointment"
                phx-value-appointment_id={@editing_appointment.id}
              >
                {gettext("Accept")}
              </.action>
              <.action
                type="button"
                variant={:ghost}
                size={:sm}
                phx-click="decline_appointment"
                phx-value-id={@editing_appointment.id}
                data-confirm={gettext("Decline this request?")}
              >
                {gettext("Decline")}
              </.action>
            </div>
          <% end %>

          <%!-- 6-E: what this session overlaps, before it is saved. --%>
          <div
            :if={@overlap_warning}
            id="overlap-warning"
            role="alert"
            class="rounded-lg border border-status-warn/50 bg-status-warn/10 px-3 py-2 text-sm"
          >
            <p class="font-semibold text-parchment">
              {gettext("This overlaps another session:")}
            </p>
            <ul class="mt-1 text-parchment-dim text-xs space-y-0.5">
              <li :for={other <- @overlap_warning}>
                {appt_party_label(other, @full_names)} · {Mehungry.Time.to_local(
                  other.scheduled_at,
                  @tz
                )
                |> MehungryWeb.DateFmt.strftime("%a %-d %b, %H:%M")}
              </li>
            </ul>
            <input type="hidden" name="appointment[confirm_overlap]" value="true" />
          </div>

          <!-- Footer actions -->
          <div class="pt-2 flex flex-wrap gap-3">
            <.action
              type="submit"
              variant={:primary}
              phx-disable-with={gettext("Saving...")}
              class="flex-1"
            >
              {if @overlap_warning, do: gettext("Save anyway"), else: gettext("Save Appointment")}
            </.action>
            <%= if @editing_appointment && @editing_appointment.status == "accepted" do %>
              <.action
                type="button"
                variant={:danger}
                phx-click="cancel_appointment_professional"
                phx-value-id={@editing_appointment.id}
                data-confirm={
                  cond do
                    @editing_cancel_fee_cents > 0 ->
                      gettext(
                        "Cancel this appointment and fully refund the client? The %{fee} platform fee is not returned to you.",
                        fee: MehungryWeb.NumFmt.euros(@editing_cancel_fee_cents)
                      )

                    @editing_paid? ->
                      gettext("Cancel this appointment and fully refund the client?")

                    true ->
                      if(MehungryWeb.ClientNames.email(@editing_appointment.client),
                        do: gettext("Cancel this appointment? The client is told by email."),
                        else: gettext("Cancel this appointment?")
                      )
                  end
                }
              >
                {if @editing_paid?,
                  do: gettext("Cancel & refund"),
                  else: gettext("Cancel appointment")}
              </.action>
              <.action
                :if={no_show_markable?(@editing_appointment)}
                id="mark-no-show"
                type="button"
                variant={:secondary}
                phx-click="mark_no_show"
                phx-value-id={@editing_appointment.id}
                data-confirm={
                  if @editing_paid?,
                    do:
                      gettext(
                        "Mark this session as a no-show? The client's card payment is not refunded."
                      ),
                    else: gettext("Mark this session as a no-show?")
                }
              >
                {gettext("No-show")}
              </.action>
            <% else %>
              <%= if @editing_appointment do %>
                <.action
                  :if={@editing_appointment.status == "no_show"}
                  id="undo-no-show"
                  type="button"
                  variant={:ghost}
                  phx-click="undo_no_show"
                  phx-value-id={@editing_appointment.id}
                >
                  {gettext("Undo no-show")}
                </.action>
                <%!-- Deleting would delete the kept card payment's record with it. --%>
                <.action
                  :if={not (@editing_appointment.status == "no_show" and @editing_paid?)}
                  type="button"
                  variant={:danger}
                  phx-click="delete_appointment"
                  phx-value-id={@editing_appointment.id}
                  data-confirm={gettext("Delete this appointment?")}
                >
                  {gettext("Delete")}
                </.action>
              <% end %>
            <% end %>
            <%= if @editing_appointment && @editing_appointment.client_id &&
                  client?(@clients, @editing_appointment.client_id) &&
                     measurable?(@editing_appointment, @tz) do %>
              <.action
                type="button"
                variant={:secondary}
                phx-click="log_measurement"
                phx-value-id={@editing_appointment.id}
              >
                {gettext("Log measurement")}
              </.action>
              <.link
                navigate={~p"/nutritionist/clients/#{@editing_appointment.client_id}"}
                class="text-sm text-parchment-dim hover:text-parchment underline underline-offset-2"
              >
                {gettext("Open client file")}
              </.link>
            <% end %>
            <.action type="button" variant={:ghost} phx-click="close_modal">
              {gettext("Close")}
            </.action>
          </div>
        </.form>

        <%!-- The cancellation rule this booking carries (D-12): an older booking
             keeps its own, whatever the setting says now. --%>
        <p
          :if={
            @editing_appointment && @editing_paid? &&
              @editing_appointment.status in ~w(requested accepted)
          }
          id="session-cancellation-rule"
          class="mt-4 pt-4 border-t border-ink-panel2 text-xs text-parchment-dim"
        >
          {session_cancellation_rule(@editing_appointment)}
        </p>

        <%!-- Package balance (C-4). Outside the payment block below: the session
             that bought a package by card shows its balance too. --%>
        <.session_package
          :if={
            @editing_appointment && @editing_package &&
              @editing_appointment.status in ~w(accepted no_show)
          }
          appointment={@editing_appointment}
          package={@editing_package}
          paid?={@editing_paid?}
        />

        <%!-- Payment taken at the practice (6-F); not for a session paid online
             or one counted against a package. --%>
        <div
          :if={
            @editing_appointment && @editing_appointment.status == "accepted" && not @editing_paid? &&
              not from_package?(@editing_package)
          }
          id="practice-payment"
          class="mt-4 pt-4 border-t border-ink-panel2"
        >
          <p class="text-sm font-medium text-parchment">{gettext("Payment")}</p>
          <%= if @editing_appointment.practice_paid_at do %>
            <div class="mt-2 flex flex-wrap items-center gap-3">
              <span class="text-sm text-basil">
                {MehungryWeb.PracticePaymentLabels.recorded(@editing_appointment)}
              </span>
              <button
                type="button"
                id="practice-payment-clear"
                phx-click="clear_practice_payment"
                phx-value-id={@editing_appointment.id}
                class="text-xs text-parchment-dim hover:text-parchment underline underline-offset-2"
              >
                {gettext("Mark unpaid")}
              </button>
            </div>
            <p
              :if={@editing_package && !@editing_package.covering && @editing_package.available}
              id="practice-payment-package-hint"
              class="mt-1 text-xs text-parchment-dim"
            >
              {gettext("To count this session against the package, mark it unpaid first.")}
            </p>
          <% else %>
            <form
              id="practice-payment-form"
              phx-submit="record_practice_payment"
              class="mt-2 flex flex-wrap items-end gap-2"
            >
              <input type="hidden" name="appointment_id" value={@editing_appointment.id} />
              <input
                type="text"
                name="amount"
                inputmode="decimal"
                value={
                  MehungryWeb.PracticePaymentLabels.amount_input(
                    Mehungry.Professionals.PracticePayments.expected_cents(@editing_appointment)
                  )
                }
                placeholder={gettext("Amount (€)")}
                aria-label={gettext("Amount (€)")}
                class="w-28 rounded-lg border border-ink-panel2 bg-ink px-3 py-1.5 text-sm text-parchment"
              />
              <select
                name="method"
                aria-label={gettext("How it was paid")}
                class="rounded-lg border border-ink-panel2 bg-ink pl-3 pr-8 py-1.5 text-sm text-parchment"
              >
                <option :for={m <- MehungryWeb.PracticePaymentLabels.methods()} value={m}>
                  {MehungryWeb.PracticePaymentLabels.method_label(m)}
                </option>
              </select>
              <button
                type="submit"
                class="px-3 py-1.5 rounded-lg bg-basil text-ink text-sm font-semibold hover:bg-basil-soft"
              >
                {gettext("Paid")}
              </button>
              <button
                type="button"
                phx-click="record_practice_payment"
                phx-value-id={@editing_appointment.id}
                phx-value-method="free"
                class="px-3 py-1.5 rounded-lg border border-ink-panel2 text-parchment-dim text-sm hover:text-parchment"
              >
                {gettext("No charge")}
              </button>
            </form>
          <% end %>
        </div>

        <%!-- Moving without dragging (5-H): touch and keyboard. It goes through
             the same confirmation as a drag, which tells the client. --%>
        <details
          :if={@editing_appointment && @editing_appointment.status in ~w(requested accepted)}
          id="move-appointment"
          class="mt-4 pt-4 border-t border-ink-panel2"
        >
          <summary class="cursor-pointer text-sm font-medium text-paprika hover:underline">
            {gettext("Move…")}
          </summary>
          <form
            id="move-appointment-form"
            phx-submit="propose_move"
            class="mt-3 flex flex-wrap items-end gap-3"
          >
            <input type="hidden" name="appointment_id" value={@editing_appointment.id} />
            <label class="text-xs text-parchment-dim">
              {gettext("New day")}
              <input
                type="date"
                name="date"
                value={@form_date}
                required
                class="block rounded-lg border px-2 py-1.5 text-sm"
              />
            </label>
            <label class="text-xs text-parchment-dim">
              {gettext("New time")}
              <input
                type="time"
                name="time"
                step="900"
                value={"#{pad2(@form_start_hour)}:#{pad2(@form_start_minute)}"}
                required
                class="block rounded-lg border px-2 py-1.5 text-sm"
              />
            </label>
            <.action type="submit" variant={:secondary} size={:sm}>{gettext("Move")}</.action>
          </form>
        </details>
      </.modal>

      <.modal
        :if={@show_measurement_modal}
        id="measurement-modal"
        show
        on_cancel={JS.push("close_measurement_modal")}
      >
        <div class="mb-4">
          <h3 id="measurement-modal-title" class="text-parchment font-semibold">
            {gettext("Log measurement")}
          </h3>
          <%= if @measurement_context do %>
            <p class="text-parchment-dim text-xs mt-0.5">
              {@measurement_context.client} · {MehungryWeb.DateFmt.strftime(
                @measurement_context.date,
                "%b %-d, %Y"
              )}
            </p>
          <% end %>
        </div>

        <.form
          for={@measurement_form}
          id="measurement-form"
          phx-submit="save_measurement"
          phx-hook="DraftKeeper"
          data-draft-key={
            measurement_draft_key(%{
              current_user: @current_user,
              measurement_appointment_id: @measurement_appointment_id
            })
          }
          data-draft-notice="measurement-draft-notice"
          class="space-y-4"
        >
          <p
            id="measurement-draft-notice"
            phx-update="ignore"
            class="hidden text-xs rounded-lg border border-status-info/40 bg-status-info/10 text-parchment px-3 py-2"
            role="status"
          >
            {gettext("We restored what you typed before. Check it and save.")}
          </p>
          <p class="text-parchment-dim text-xs">
            {gettext("BMI and BMR are computed automatically from the client's latest intake.")}
          </p>
          <div class="grid grid-cols-2 gap-4">
            <div>
              <label for="consultation_note_visit_date" class="block text-sm text-parchment-dim mb-1">{gettext(
                "Visit date"
              )}</label>
              <.input field={@measurement_form[:visit_date]} type="date" />
            </div>
            <%!-- The standard measurement sites, shared with the client file's
                 visit form (MehungryWeb.VisitMeasurements, P2-06). --%>
            <MehungryWeb.NutritionistLive.ClientDetailComponents.measurement_input
              :for={{field, unit} <- MehungryWeb.VisitMeasurements.inputs()}
              form={@measurement_form}
              field={field}
              unit={unit}
            />
          </div>
          <div>
            <label for="consultation_note_body" class="block text-sm text-parchment-dim mb-1">{gettext(
              "Notes (optional)"
            )}</label>
            <.input field={@measurement_form[:body]} type="textarea" rows="2" />
          </div>

          <div class="pt-2 flex gap-3">
            <.action
              type="submit"
              variant={:primary}
              phx-disable-with={gettext("Saving...")}
              class="flex-1"
            >
              {gettext("Save measurement")}
            </.action>
            <.action type="button" variant={:ghost} phx-click="close_measurement_modal">
              {gettext("Close")}
            </.action>
          </div>
        </.form>
      </.modal>
    </div>
    """
  end
end
