defmodule MehungryWeb.AppointmentBookingComponent do
  @moduledoc """
  Self-contained appointment-booking wizard (pick a day → time → service →
  confirm), reused wherever a client can request a consultation with a
  nutritionist — the public profile (`PublicNutritionistLive.Show`) and the
  client's "My nutritionist" hub (`MyNutritionistLive.Index`).

  The component owns its own slot/service loading and all booking events, so the
  flow — including the Stripe-authorise redirect for paid services and the
  "requested" mailer — lives in exactly one place. It reuses the same domain
  calls both surfaces already depend on: `Professionals.available_slots/3` and
  `Professionals.request_appointment/4`.

  On a successful request-only booking it notifies the parent LiveView with
  `{:appointment_booked, appointment}` so the parent can refresh any dependent
  view (e.g. the client's appointment list). Paid bookings redirect to Stripe
  Checkout and return via `:return_path` with a `?booking=success|cancelled`
  query the parent handles.

  ## Attributes
    * `:profile` — the nutritionist's `ProfessionalProfile` (carries `user_id`)
    * `:current_user` — the viewer (nil → the wizard prompts to log in)
    * `:return_path` — path Stripe returns to (without the `?booking=…` query)
    * `:payments_enabled` — whether paid bookings are live
    * `:viewer_tz` — the visitor's browser zone (optional). Times are shown on
      the visitor's clock, with the practice's time beside the chosen one when
      the two differ (worklist 9-B)
    * `:variant` — `:card` (default, a "Book a session" panel) or `:button`
    * `:card_class` — extra classes on the card (e.g. hide it on a phone where
      the page opens the modal itself, by id `"book-appointment-modal-<id>"`)
  """
  use MehungryWeb, :live_component

  alias Mehungry.Professionals
  alias Mehungry.ObanWorkers.AppointmentMailerWorker

  @booking_window_days 30

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)

    socket =
      if socket.assigns[:loaded] do
        socket
      else
        socket
        |> assign(:booking_window_days, @booking_window_days)
        |> assign_new(:variant, fn -> :card end)
        |> assign_new(:viewer_tz, fn -> nil end)
        |> assign_new(:card_class, fn -> nil end)
        |> assign_modalities()
        # The nutritionist's cancellation rule as shown to this visitor (D-12).
        |> assign(
          :cancellation_rule,
          Professionals.cancellation_policy_for_profile(socket.assigns.profile)
        )
        |> reset_booking_state()
        # Services first: the chosen service's duration sets the slot length.
        |> load_services()
        |> maybe_resume_service(get_in(socket.assigns, [:resume, :service]))
        |> load_slots()
        |> resume_choice()
        |> assign(:loaded, true)
      end

    {:ok, socket}
  end

  # ── Events ───────────────────────────────────────────────────────────────────

  @impl true
  def handle_event("select_booking_date", %{"date" => iso}, socket) do
    case Date.from_iso8601(iso) do
      {:ok, date} ->
        {:noreply,
         socket
         |> assign(:booking_date, date)
         |> assign(:booking_slot, nil)
         |> assign(:booking_error, nil)}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("select_booking_slot", %{"at" => iso}, socket) do
    case NaiveDateTime.from_iso8601(iso) do
      {:ok, at} -> {:noreply, socket |> assign(:booking_slot, at) |> assign(:booking_error, nil)}
      _ -> {:noreply, socket}
    end
  end

  def handle_event("select_booking_service", %{"id" => id}, socket) do
    case Integer.parse(id) do
      {service_id, ""} ->
        # A different service can mean a different length, so different free
        # times: reload them and keep the picked time only if it still fits.
        socket = socket |> assign(:booking_service_id, service_id) |> load_slots()
        {:noreply, keep_choice_if_open(socket)}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("select_booking_modality", %{"modality" => modality}, socket) do
    if modality in socket.assigns.modalities,
      do: {:noreply, assign(socket, :booking_modality, modality)},
      else: {:noreply, socket}
  end

  def handle_event("reset_booking", _params, socket) do
    {:noreply, reset_booking_state(socket)}
  end

  def handle_event("confirm_booking", params, socket) do
    profile = socket.assigns.profile
    user = socket.assigns.current_user
    slot = socket.assigns.booking_slot

    cond do
      is_nil(user) and not is_nil(slot) ->
        back = resume_path(socket.assigns.return_path, slot, socket.assigns[:booking_service_id])
        {:noreply, redirect(socket, to: ~p"/users/log_in?#{[return_to: back]}")}

      is_nil(user) ->
        {:noreply, redirect(socket, to: ~p"/users/log_in")}

      is_nil(slot) ->
        {:noreply, socket}

      true ->
        opts = [
          professional_service_id: socket.assigns.booking_service_id,
          # No title (9-F): the core names it by the service, else
          # "Consultation". "Consultation with <nutritionist>" showed the
          # nutritionist their own name on the client's booking.
          notes: params["notes"],
          modality: socket.assigns.booking_modality,
          success_url: unverified_url(socket, socket.assigns.return_path <> "?booking=success"),
          cancel_url: unverified_url(socket, socket.assigns.return_path <> "?booking=cancelled"),
          # The rule this visitor was shown: a paid booking is refused when the
          # nutritionist has changed it since (D-12).
          expected_cancellation_policy: socket.assigns.cancellation_rule.key
        ]

        case Professionals.request_appointment(profile.user_id, user.id, slot, opts) do
          # Paid booking: redirect the client to Stripe Checkout to authorize their card.
          {:ok, _appt, checkout_url} ->
            {:noreply, redirect(socket, external: checkout_url)}

          {:ok, appt} ->
            notify_booking(appt, profile, user)

            send(self(), {:appointment_booked, appt})

            {:noreply,
             socket
             |> assign(:booking_status, :done)
             # Instant booking (Phase 4): a returning client's booking may come
             # back already confirmed.
             |> assign(:booking_confirmed?, appt.status == "accepted")
             |> assign(:booked_slot, slot)
             |> assign(:booking_date, nil)
             |> assign(:booking_slot, nil)
             |> assign(:booking_error, nil)
             |> load_slots()}

          {:error, :slot_unavailable} ->
            {:noreply,
             socket
             |> assign(:booking_slot, nil)
             |> load_slots()
             |> assign(:booking_error, gettext("That slot was just taken — please pick another."))}

          # The nutritionist changed their cancellation rule after this page
          # was opened: show the new one, keep the chosen time, ask again.
          {:error, :cancellation_policy_changed} ->
            fresh = Professionals.get_professional_profile(profile.user_id) || profile

            {:noreply,
             socket
             |> assign(:cancellation_rule, Professionals.cancellation_policy_for_profile(fresh))
             |> assign(
               :booking_error,
               gettext(
                 "The cancellation rule for this nutritionist has just changed. Please read it and confirm again."
               )
             )}

          _ ->
            {:noreply,
             assign(
               socket,
               :booking_error,
               gettext("Could not send your request. Please try again.")
             )}
        end
    end
  end

  # A request tells the nutritionist to answer; an instantly confirmed booking
  # sends the client their invite and tells the nutritionist it is booked.
  defp notify_booking(%{status: "accepted"} = appt, profile, user) do
    client_name = user.name || user.email

    AppointmentMailerWorker.enqueue("accepted", appt.id, %{
      professional_name: display_name(profile),
      client_name: client_name,
      cta_url: url(~p"/nutritionists/#{profile.slug}")
    })

    AppointmentMailerWorker.enqueue("booked", appt.id, %{
      professional_name: display_name(profile),
      client_name: client_name,
      cta_url: url(~p"/nutritionist/appointments")
    })
  end

  defp notify_booking(appt, profile, user) do
    AppointmentMailerWorker.enqueue("requested", appt.id, %{
      professional_name: display_name(profile),
      client_name: user.name || user.email,
      cta_url: url(~p"/nutritionist/appointments")
    })
  end

  # ── State / loaders ────────────────────────────────────────────────────────────

  # A visitor who picked a time and then signed in comes back to the profile
  # with `?slot=…&service=…` (`:resume`): reopen the wizard on that choice, if
  # the time is still free, so they only have to confirm.
  defp resume_choice(socket) do
    with %{slot: iso} <- socket.assigns[:resume],
         {:ok, slot} <- NaiveDateTime.from_iso8601(to_string(iso)),
         date = slot |> Mehungry.Time.to_local(socket.assigns.tz) |> NaiveDateTime.to_date(),
         true <- slot in slots_for(socket.assigns.slots_by_date, date) do
      socket
      |> assign(:booking_date, date)
      |> assign(:booking_slot, slot)
      |> assign(:auto_open, true)
    else
      _ -> assign(socket, :auto_open, false)
    end
  end

  # After the slots were reloaded (another service chosen): keep the day while it
  # still has times, and the time only while it is still free.
  defp keep_choice_if_open(socket) do
    %{booking_date: date, booking_slot: slot, slots_by_date: by_date} = socket.assigns
    day_slots = slots_for(by_date, date)

    cond do
      is_nil(date) -> socket
      day_slots == [] -> socket |> assign(:booking_date, nil) |> assign(:booking_slot, nil)
      slot && slot not in day_slots -> assign(socket, :booking_slot, nil)
      true -> socket
    end
  end

  defp maybe_resume_service(socket, nil), do: socket

  defp maybe_resume_service(socket, id) do
    case Integer.parse(to_string(id)) do
      {service_id, ""} ->
        if Enum.any?(socket.assigns.services, &(&1.id == service_id)),
          do: assign(socket, :booking_service_id, service_id),
          else: socket

      _ ->
        socket
    end
  end

  # Where to send a signed-out visitor to sign in, coming back to this page
  # with their chosen time (`resume_choice/1`).
  defp resume_path(return_path, slot, service_id) do
    query =
      URI.encode_query(
        Enum.reject(
          [slot: NaiveDateTime.to_iso8601(slot), service: service_id],
          fn {_k, v} -> is_nil(v) end
        )
      )

    return_path <> "?" <> query
  end

  defp reset_booking_state(socket) do
    socket
    |> assign(:booking_date, nil)
    |> assign(:booking_slot, nil)
    |> assign(:booking_status, :idle)
    |> assign(:booked_slot, nil)
    |> assign(:booking_error, nil)
  end

  # In person / online: offered as a choice only when the practice does both.
  defp assign_modalities(socket) do
    modalities = Professionals.offered_modalities(socket.assigns.profile)

    socket
    |> assign(:modalities, modalities)
    |> assign(:booking_modality, hd(modalities))
  end

  defp modality_label("online"), do: gettext("Online")
  defp modality_label(_), do: gettext("In person")

  defp load_services(socket) do
    services = Professionals.list_active_services(socket.assigns.profile.user_id)

    socket
    |> assign(:services, services)
    |> assign(:booking_service_id, default_service_id(services))
  end

  defp default_service_id([]), do: nil

  defp default_service_id([first | _] = services) do
    intro = Enum.find(services, &(&1.kind == "intro"))
    (intro || first).id
  end

  # Slots come back as UTC naive datetimes (the stored form, and what is
  # submitted). Days are grouped and times shown on the visitor's clock
  # (`:viewer_tz`, from the browser), or on the nutritionist's
  # (`profile.timezone`) when the visitor's zone is unknown.
  defp load_slots(socket) do
    profile = socket.assigns.profile
    tz = Mehungry.Time.tz(profile)
    view_tz = view_tz(socket.assigns[:viewer_tz], tz)
    today = Mehungry.Time.local_today(tz)

    duration = selected_duration(socket.assigns, profile)

    slots_by_date =
      profile.user_id
      |> Professionals.available_slots(today, Date.add(today, @booking_window_days),
        duration_minutes: duration
      )
      |> Enum.group_by(&(&1 |> Mehungry.Time.to_local(view_tz) |> NaiveDateTime.to_date()))
      |> Enum.sort_by(fn {date, _} -> date end, Date)

    socket
    |> assign(:tz, tz)
    |> assign(:view_tz, view_tz)
    |> assign(:slots_by_date, slots_by_date)
  end

  defp selected_duration(assigns, profile) do
    service = Enum.find(assigns[:services] || [], &(&1.id == assigns[:booking_service_id]))
    Professionals.service_duration(service, profile)
  end

  defp view_tz(viewer_tz, practice_tz) do
    if Mehungry.Time.valid_zone?(viewer_tz), do: viewer_tz, else: practice_tz
  end

  # "09:00" — a UTC slot on `tz`'s clock.
  defp local_time(slot, tz) do
    slot |> Mehungry.Time.to_local_dt(tz) |> MehungryWeb.DateFmt.strftime("%H:%M")
  end

  # Whether the visitor's clock and the practice's read the same at `slot`.
  defp same_clock?(slot, tz, view_tz) do
    a = Mehungry.Time.to_local_dt(slot, tz)
    b = Mehungry.Time.to_local_dt(slot, view_tz)
    a.utc_offset + a.std_offset == b.utc_offset + b.std_offset
  end

  @doc false
  # "Tue 15 Dec · 10:00 GMT" when both clocks agree; otherwise the visitor's
  # time first and the practice's beside it:
  # "Tue 15 Dec · 12:00 (your time) · 10:00 at the practice (GMT)".
  def when_label(slot, tz, view_tz) do
    dt = Mehungry.Time.to_local_dt(slot, view_tz)
    day_time = MehungryWeb.DateFmt.strftime(dt, "%a %-d %b · %H:%M")

    if same_clock?(slot, tz, view_tz) do
      day_time <> " " <> dt.zone_abbr
    else
      practice = Mehungry.Time.to_local_dt(slot, tz)

      gettext("%{when} (your time) · %{time} at the practice (%{zone})",
        when: day_time,
        time: MehungryWeb.DateFmt.strftime(practice, "%H:%M"),
        zone: practice.zone_abbr
      )
    end
  end

  # Which clock the times are on, under the time buttons.
  defp zone_note(day_slots, tz, view_tz, profile) do
    case day_slots do
      [slot | _] ->
        if same_clock?(slot, tz, view_tz) do
          gettext("Times are %{name}'s local time (%{zone}).",
            name: display_name(profile),
            zone: zone_label(slot, tz)
          )
        else
          gettext("Times are on your clock (%{zone}). The practice is on %{practice}.",
            zone: zone_label(slot, view_tz),
            practice: zone_label(slot, tz)
          )
        end

      [] ->
        nil
    end
  end

  # "Europe/Athens, EET" — the abbreviation of the chosen day (DST-aware).
  defp zone_label(slot, tz), do: "#{tz}, #{Mehungry.Time.to_local_dt(slot, tz).zone_abbr}"

  defp slots_for(_slots_by_date, nil), do: []

  defp slots_for(slots_by_date, date) do
    case List.keyfind(slots_by_date, date, 0) do
      {_date, slots} -> slots
      nil -> []
    end
  end

  # ── Render ─────────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(:modal_id, "book-appointment-modal-#{assigns.id}")
      |> assign(:day_slots, slots_for(assigns.slots_by_date, assigns.booking_date))
      |> assign(:paid_online, paid_online?(assigns.profile, assigns.payments_enabled))

    ~H"""
    <div>
      <%= case @variant do %>
        <% :button -> %>
          <button
            :if={@slots_by_date != []}
            type="button"
            phx-click={show_modal(@modal_id)}
            class="px-3 py-1.5 rounded-lg bg-paprika text-ink text-sm font-medium hover:opacity-90 transition inline-flex items-center gap-1.5"
          >
            <.icon name="hero-calendar-days" class="w-4 h-4 flex-none" />
            {gettext("Book a session")}
          </button>
          <p :if={@slots_by_date == []} class="text-xs text-parchment-dim">
            {gettext("No open times in the next %{days} days — check back soon.",
              days: @booking_window_days
            )}
          </p>
        <% _ -> %>
          <div class={[
            "bg-ink-panel border border-ink-panel2 rounded-xl p-5 sticky top-4",
            @card_class
          ]}>
            <h2 class="font-display font-semibold text-parchment mb-1">
              {gettext("Book a session")}
            </h2>
            <%= if @slots_by_date == [] do %>
              <p class="text-sm text-parchment-dim mt-2">
                {gettext("No open times in the next %{days} days. Please check back soon.",
                  days: @booking_window_days
                )}
              </p>
            <% else %>
              <p class="text-xs text-parchment-dim mb-4">
                {gettext("%{name} will confirm by email before it's booked.",
                  name: display_name(@profile)
                )}
              </p>
              <button
                type="button"
                phx-click={show_modal(@modal_id)}
                class="w-full inline-flex items-center justify-center gap-1.5 py-2.5 px-4 rounded-lg bg-paprika hover:bg-paprika-soft text-ink font-medium text-sm transition"
              >
                <.icon name="hero-calendar-days" class="w-4 h-4 flex-none" />
                {gettext("Book a session")}
              </button>
              <p :if={is_nil(@current_user)} class="text-xs text-parchment-dim mt-3">
                {gettext("You'll be asked to log in to confirm.")}
              </p>
            <% end %>
          </div>
      <% end %>

      <.modal
        id={@modal_id}
        show={@auto_open}
        on_cancel={JS.push("reset_booking", target: @myself)}
      >
        <div class="sm:min-w-[26rem]">
          <%= cond do %>
            <% @booking_status == :done -> %>
              <div class="text-center py-4">
                <div class="mx-auto w-14 h-14 rounded-full bg-basil/15 text-basil flex items-center justify-center mb-4">
                  <.icon name="hero-check-circle" class="w-8 h-8" />
                </div>
                <%= if assigns[:booking_confirmed?] do %>
                  <h3 class="text-lg font-display font-semibold text-parchment mb-1">
                    {gettext("You're booked!")}
                  </h3>
                  <p class="text-sm text-parchment-dim">
                    {gettext(
                      "Your appointment with %{name} on %{when} is confirmed. The invite is on its way to your email.",
                      when: when_label(@booked_slot, @tz, @view_tz),
                      name: display_name(@profile)
                    )}
                  </p>
                <% else %>
                  <h3 class="text-lg font-display font-semibold text-parchment mb-1">
                    {gettext("Request sent!")}
                  </h3>
                  <p class="text-sm text-parchment-dim">
                    {gettext(
                      "You asked to meet on %{when}. %{name} will confirm by email — nothing is charged or final until they accept.",
                      when: when_label(@booked_slot, @tz, @view_tz),
                      name: display_name(@profile)
                    )}
                  </p>
                <% end %>
                <div class="flex items-center justify-center gap-3 mt-6">
                  <button
                    type="button"
                    phx-click="reset_booking"
                    phx-target={@myself}
                    class="px-4 py-2 rounded-lg border border-ink-panel2 text-parchment-dim hover:text-parchment text-sm transition"
                  >
                    {gettext("Book another time")}
                  </button>
                  <button
                    type="button"
                    phx-click={hide_modal(@modal_id) |> JS.push("reset_booking", target: @myself)}
                    class="px-4 py-2 rounded-lg bg-paprika hover:bg-paprika-soft text-ink font-medium text-sm transition"
                  >
                    {gettext("Done")}
                  </button>
                </div>
              </div>
            <% true -> %>
              <h3 class="text-lg font-display font-semibold text-parchment mb-1">
                {gettext("Book a session")}
              </h3>
              <p class="text-sm text-parchment-dim mb-5">
                {gettext("%{name} will confirm by email before it's booked.",
                  name: display_name(@profile)
                )}
              </p>

              <p
                :if={@booking_error}
                class="text-sm text-paprika bg-paprika/10 border border-paprika/30 rounded-lg px-3 py-2 mb-5"
                role="alert"
              >
                {@booking_error}
              </p>

              <!-- Step 1 · service -->
              <div :if={@services != []} class="mb-5">
                <p class="text-[11px] font-semibold text-parchment-dim uppercase tracking-wide mb-2">
                  {gettext("1 · Choose a service")}
                </p>
                <div class="space-y-2">
                  <button
                    :for={service <- @services}
                    type="button"
                    phx-click="select_booking_service"
                    phx-value-id={service.id}
                    phx-target={@myself}
                    class={[
                      "w-full flex items-center justify-between gap-3 px-3 py-2 rounded-lg border text-left transition",
                      if(@booking_service_id == service.id,
                        do: "border-paprika bg-paprika/10",
                        else: "border-ink-panel2 hover:border-paprika/50"
                      )
                    ]}
                  >
                    <span class="min-w-0">
                      <span class="block text-sm text-parchment font-medium truncate">
                        {MehungryWeb.SessionTitle.service_label(service)}
                      </span>
                      <span
                        :if={service.description}
                        class="block text-xs text-parchment-dim truncate"
                      >
                        {MehungryWeb.SessionTitle.service_description(service)}
                      </span>
                    </span>
                    <span class="flex-none text-sm text-paprika font-medium">
                      {service_price_label(service, @paid_online)}
                    </span>
                  </button>
                </div>
              </div>

              <!-- In person or online (only when the practice does both) -->
              <div
                :if={length(@modalities) > 1}
                id="booking-modality"
                role="radiogroup"
                aria-label={gettext("In person or online")}
                class="flex gap-2 mb-5"
              >
                <button
                  :for={m <- @modalities}
                  type="button"
                  role="radio"
                  aria-checked={to_string(@booking_modality == m)}
                  phx-click="select_booking_modality"
                  phx-value-modality={m}
                  phx-target={@myself}
                  class={[
                    "flex-1 flex items-center justify-center gap-1.5 px-3 py-2 rounded-lg border text-sm transition",
                    if(@booking_modality == m,
                      do: "border-paprika bg-paprika/10 text-parchment",
                      else: "border-ink-panel2 text-parchment-dim hover:border-paprika/50"
                    )
                  ]}
                >
                  <.icon
                    name={if m == "online", do: "hero-video-camera", else: "hero-building-office"}
                    class="w-4 h-4"
                  />
                  {modality_label(m)}
                </button>
              </div>

              <!-- Step · day -->
              <p class="text-[11px] font-semibold text-parchment-dim uppercase tracking-wide mb-2">
                {gettext("%{n} · Choose a day", n: if(@services != [], do: "2", else: "1"))}
              </p>
              <%!-- More days scroll sideways; the right edge fades while there
                   are more than fit, so the strip doesn't look cut off (9-B). --%>
              <div class="relative mb-5">
                <div id="booking-day-strip" class="flex gap-2 overflow-x-auto pb-2 pr-8 m3-scrollbar">
                  <button
                    :for={{date, _slots} <- @slots_by_date}
                    type="button"
                    phx-click="select_booking_date"
                    phx-value-date={Date.to_iso8601(date)}
                    phx-target={@myself}
                    class={[
                      "flex-none w-16 py-2 rounded-lg border text-center transition",
                      if(@booking_date == date,
                        do: "border-paprika bg-paprika/10 text-paprika",
                        else:
                          "border-ink-panel2 text-parchment-dim hover:border-paprika/50 hover:text-parchment"
                      )
                    ]}
                  >
                    <span class="block text-xs uppercase tracking-wide">
                      {MehungryWeb.DateFmt.strftime(date, "%a")}
                    </span>
                    <span class="block text-sm font-semibold">{MehungryWeb.DateFmt.strftime(
                      date,
                      "%-d"
                    )}</span>
                    <span class="block text-xs text-parchment-dim">
                      {MehungryWeb.DateFmt.strftime(date, "%b")}
                    </span>
                  </button>
                </div>
                <div
                  :if={length(@slots_by_date) > 4}
                  aria-hidden="true"
                  class="pointer-events-none absolute inset-y-0 right-0 w-10 bg-gradient-to-l from-ink-panel to-transparent"
                >
                </div>
              </div>

              <!-- Step · time -->
              <div :if={@booking_date}>
                <p class="text-[11px] font-semibold text-parchment-dim uppercase tracking-wide mb-2">
                  {gettext("%{n} · Choose a time", n: if(@services != [], do: "3", else: "2"))}
                </p>
                <p class="text-xs text-parchment-dim mb-2" data-role="zone-note">
                  {zone_note(@day_slots, @tz, @view_tz, @profile)}
                </p>
                <div class="flex flex-wrap gap-2 mb-5 max-h-40 overflow-y-auto m3-scrollbar">
                  <button
                    :for={slot <- @day_slots}
                    type="button"
                    phx-click="select_booking_slot"
                    phx-value-at={NaiveDateTime.to_iso8601(slot)}
                    phx-target={@myself}
                    class={[
                      "px-3 py-1.5 rounded-md border text-sm transition",
                      if(@booking_slot == slot,
                        do: "border-paprika bg-paprika text-ink font-medium",
                        else: "border-paprika/40 text-paprika hover:bg-paprika/10"
                      )
                    ]}
                  >
                    {local_time(slot, @view_tz)}
                  </button>
                </div>
              </div>

              <!-- Step · note + confirm -->
              <form
                :if={@booking_slot}
                phx-submit="confirm_booking"
                phx-target={@myself}
                class="border-t border-ink-panel2 pt-4"
              >
                <label class="block text-[11px] font-semibold text-parchment-dim uppercase tracking-wide mb-2">
                  {gettext("%{n} · Add a note (optional)", n: if(@services != [], do: "4", else: "3"))}
                </label>
                <textarea
                  name="notes"
                  rows="2"
                  class="w-full border border-ink-panel2 bg-ink-panel2 text-parchment rounded-lg px-2 py-1.5 text-sm mb-4 placeholder-parchment-dim focus:outline-none focus:border-paprika"
                  placeholder={gettext("What would you like to discuss?")}
                ></textarea>
                <p
                  :if={@paid_online and selected_paid_service(@services, @booking_service_id)}
                  class="text-xs text-parchment-dim mb-4 leading-relaxed"
                >
                  {gettext(
                    "Your card is only authorised now — you're charged once %{name} accepts. If you cancel %{full}h or more before, you get everything back except the %{fee} booking fee; between %{partial} and %{full}h before, half; under %{partial}h or for a no-show, nothing.",
                    name: display_name(@profile),
                    fee: booking_fee_label(@services, @booking_service_id),
                    full: @cancellation_rule.full_hours,
                    partial: @cancellation_rule.half_hours
                  )}
                  <.link navigate={~p"/terms"} class="text-paprika hover:underline">
                    {gettext("See our Terms")}
                  </.link>.
                </p>
                <div class="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-3">
                  <p class="text-sm text-parchment flex items-center gap-1.5">
                    <.icon name="hero-calendar-days" class="w-4 h-4 text-paprika flex-none" />
                    {when_label(@booking_slot, @tz, @view_tz)}
                  </p>
                  <%= if @current_user do %>
                    <button
                      type="submit"
                      class="px-5 py-2 rounded-lg bg-paprika hover:bg-paprika-soft text-ink font-medium text-sm transition"
                    >
                      {gettext("Confirm request")}
                    </button>
                  <% else %>
                    <%!-- Signed out: sign in (or sign up) and come straight back
                          to this time, ready to confirm. --%>
                    <div class="flex flex-wrap items-center gap-2">
                      <.link
                        href={
                          ~p"/users/log_in?#{[return_to: resume_path(@return_path, @booking_slot, @booking_service_id)]}"
                        }
                        class="px-4 py-2 rounded-lg bg-paprika hover:bg-paprika-soft text-ink font-medium text-sm transition"
                      >
                        {gettext("Log in to request this time")}
                      </.link>
                      <.link
                        href={
                          ~p"/register?#{[return_to: resume_path(@return_path, @booking_slot, @booking_service_id)]}"
                        }
                        class="px-4 py-2 rounded-lg border border-ink-panel2 text-parchment hover:bg-ink-panel2 text-sm transition"
                      >
                        {gettext("Create an account")}
                      </.link>
                    </div>
                  <% end %>
                </div>
              </form>
          <% end %>
        </div>
      </.modal>
    </div>
    """
  end

  # ── View helpers ───────────────────────────────────────────────────────────────

  defp service_price_label(%{kind: "intro"}, _paid_online), do: gettext("Free · 15′")

  # Without online payments the client pays at the session, and the price says
  # so — the same words as the profile's service list.
  defp service_price_label(%{price_cents: cents} = service, paid_online)
       when is_integer(cents) and cents > 0 do
    price = MehungryWeb.NumFmt.euros(cents)

    price =
      if service.kind == "package",
        do: gettext("%{price} · %{count} sessions", price: price, count: service.session_count),
        else: price

    if paid_online, do: price, else: gettext("%{price} · pay at the practice", price: price)
  end

  defp service_price_label(_, _paid_online), do: gettext("Free")

  # A card is taken online only when payments are live and the practice can
  # be paid (Stripe Connect set up); otherwise the client pays at the session.
  defp paid_online?(profile, payments_enabled),
    do: payments_enabled == true and Professionals.ProfessionalProfile.payable?(profile)

  # The selected service if it carries a real price (drives the paid-booking
  # cancellation-policy notice). nil for the free intro or when none is selected.
  defp selected_paid_service(services, id) do
    Enum.find(services, fn s ->
      s.id == id and is_integer(s.price_cents) and s.price_cents > 0
    end)
  end

  # Our platform fee on the selected paid service — the part a client who
  # cancels before the rule's first limit does not get back.
  defp booking_fee_label(services, id) do
    case selected_paid_service(services, id) do
      %{price_cents: cents} -> MehungryWeb.NumFmt.euros(Professionals.platform_fee_cents(cents))
      _ -> ""
    end
  end

  defp display_name(profile),
    do: profile.display_name || profile.specialization || gettext("Nutritionist")
end
