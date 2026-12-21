defmodule MehungryWeb.MyNutritionistLive.Index do
  @moduledoc """
  The client's "My nutritionist" hub — the de-facto place a consumer connects
  with a nutritionist.

  Two states, driven by whether the client has a connected nutritionist
  (`Professionals.get_assignment_for_client/1`, one nutritionist max):

    * **Connected** — leads with a preview of the connected nutritionist's public
      profile (`get_professional_profile/1`) and CTAs to **book an appointment**
      (the shared `MehungryWeb.AppointmentBookingComponent`, so a connected client
      books without leaving this screen), view the full profile, jump to the
      embedded **message thread** (`MessagesComponent`) or the appointments
      section, or **disconnect** (`unlink_nutritionist` → `unassign_nutritionist/1`,
      confirm-gated — a client can end the link itself). Messaging has no
      standalone page: the thread is only meaningful once connected, so it is
      embedded here as a component (this LiveView owns its PubSub subscription).
    * **Unconnected** — a plain empty state (icon + "not connected yet") plus a
      link to the full `/nutritionists` directory. No inline search or list is
      shown here — discovery lives in the directory.

  Pending invitations from nutritionists surface as a banner (unconnected state)
  with inline accept/decline (handlers lifted from `NutritionistLive.UserInvitations`
  so the two surfaces can't drift).

  Appointments are a **secondary** section: the client's own consultations, where
  they can cancel an upcoming one — applying the **tiered client refund** of the
  booking's own cancellation rule (D-12: everything except the booking fee /
  half / none; the rule is stated on the card of an upcoming paid appointment)
  via `Professionals.cancel_appointment/1`.
  Times are stored as canonical UTC and rendered in each appointment's
  **professional timezone** (with the zone abbreviation shown) — see `Mehungry.Time`.
  They can also **move** an upcoming one to another free time (outside review
  C-5): the `RescheduleComponent` on the appointment's card, shown while
  `Professionals.client_reschedulable?/1` holds (24 hours or more before, at
  most twice, no online payment). A card-paid appointment says to ask the
  nutritionist instead.

  A last **Payments** section (outside review C-2) lists what the client has
  paid — online, and at the practice as their nutritionist recorded it —
  through `Professionals.list_client_payments/2`, selected by the signed-in
  user's id only. It shows the amount paid and any refund; never the platform
  fee or the nutritionist's net. A session paid at the practice says so on its
  appointment card too.
  """
  use MehungryWeb, :live_view

  alias Mehungry.Professionals
  alias Mehungry.ObanWorkers.AppointmentMailerWorker

  @impl true
  def mount(_params, _session, socket) do
    # Subscribe for the embedded message thread (MessagesComponent). The thread
    # has no standalone page — it lives on this hub — so this LiveView owns the
    # PubSub subscription and forwards messages into the component. Subscribe for
    # every connected client (harmless without a thread) so a mid-session
    # accept_invitation also receives live messages.
    if connected?(socket) do
      Professionals.subscribe_to_messages(socket.assigns.current_user.id)
    end

    {:ok,
     socket
     |> assign(:page_title, gettext("My nutritionist"))
     |> assign(:payments_enabled, Professionals.consultation_payments_enabled?())
     |> assign(:viewer_tz, MehungryWeb.LocalTime.viewer_tz(socket))
     |> load_appointments()
     |> load_payments(0)
     |> load_connection()}
  end

  # Flash on return from Stripe Checkout (paid booking authorise redirect).
  @impl true
  def handle_params(%{"booking" => "success"}, _uri, socket) do
    {:noreply,
     put_flash(
       socket,
       :info,
       gettext(
         "Your card is on hold — your nutritionist will confirm by email. You're only charged once they accept."
       )
     )}
  end

  def handle_params(%{"booking" => "cancelled"}, _uri, socket) do
    {:noreply,
     put_flash(socket, :error, gettext("Payment was not completed, so no time was requested."))}
  end

  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  # The booking component fires this after a request-only booking succeeds.
  @impl true
  def handle_info({:appointment_booked, _appt}, socket) do
    {:noreply, load_appointments(socket)}
  end

  # The reschedule component fires this after the client moved an appointment.
  def handle_info({:appointment_rescheduled, appt}, socket) do
    message =
      if appt.status == "accepted",
        do: gettext("Appointment moved. The new time is confirmed."),
        else:
          gettext("Appointment moved. Your nutritionist has been asked to accept the new time.")

    {:noreply, socket |> load_appointments() |> put_flash(:info, message)}
  end

  # A new message arrived on this client's thread — forward it into the embedded
  # MessagesComponent (LiveComponents can't receive PubSub info directly).
  def handle_info({:assignment_message, message}, socket) do
    if message.client_id == socket.assigns.current_user.id do
      send_update(MehungryWeb.MyNutritionistLive.MessagesComponent,
        id: "my-nutritionist-messages",
        new_message: message
      )
    end

    {:noreply, socket}
  end

  # The MessagesComponent asks the host to surface a flash (components can't).
  def handle_info({:put_flash, type, msg}, socket) do
    {:noreply, put_flash(socket, type, msg)}
  end

  # ── Loaders ──────────────────────────────────────────────────────────────────
  defp load_connection(socket) do
    user = socket.assigns.current_user
    assignment = Professionals.get_assignment_for_client(user.id)

    # get_assignment_for_client/1 preloads only :professional (a User); the public
    # profile fields (slug/photo/specialization/city) live on ProfessionalProfile.
    connected_profile =
      assignment && Professionals.get_professional_profile(assignment.professional_id)

    socket
    |> assign(:assignment, assignment)
    |> assign(:clinical_consent?, MehungryWeb.ClinicalConsent.granted?(user.id))
    |> assign(:questionnaire, questionnaire(assignment, user))
    # Connected but no food marked yet: invite (never force) them to add their
    # food preferences, which their nutritionist sees once consent is given.
    |> assign(
      :food_prefs_nudge?,
      not is_nil(assignment) and not Mehungry.Accounts.food_preferences_complete?(user.id)
    )
    |> assign(:connected_profile, connected_profile)
    |> assign_plan_week(assignment, connected_profile)
    |> assign(:invitations, Professionals.list_pending_invitations_for_client(user.id))
    |> assign(:past_files, Professionals.past_files_for_client(user.id))
    |> assign_booked_profile()
  end

  # The week the hub leads with (8-E): the plan, its PDF and the exchanges.
  # Seeing it here counts as having seen the plan (5-J).
  defp assign_plan_week(socket, nil, _profile),
    do:
      socket
      |> assign(:pregnant?, false)
      |> assign(:plan_week, nil)
      |> assign(:plan_next_week, nil)
      |> assign(:today, Date.utc_today())

  defp assign_plan_week(socket, assignment, profile) do
    client_id = socket.assigns.current_user.id
    today = Mehungry.Time.local_today(socket.assigns.viewer_tz || Mehungry.Time.tz(profile))
    monday = Date.beginning_of_week(today)

    plan =
      MehungryWeb.ClientPlanWeek.load(
        assignment.professional_id,
        client_id,
        monday,
        Gettext.get_locale(MehungryWeb.Gettext)
      )

    if plan && connected?(socket),
      do: Professionals.PlanDrafts.mark_seen(client_id, monday, Date.add(monday, 6))

    # Next week shows as soon as the nutritionist has sent it (9-E): on a
    # Friday the week already planned and sent was invisible.
    next_monday = Date.add(monday, 7)

    next_plan =
      if Professionals.PlanDrafts.delivery(assignment.professional_id, client_id, next_monday),
        do:
          MehungryWeb.ClientPlanWeek.load(
            assignment.professional_id,
            client_id,
            next_monday,
            Gettext.get_locale(MehungryWeb.Gettext)
          )

    if next_plan && connected?(socket),
      do: Professionals.PlanDrafts.mark_seen(client_id, next_monday, Date.add(next_monday, 6))

    # In pregnancy mode on the file (9-A), the client gets the food-safety
    # advice on their hub too (10-A).
    pregnant? =
      case Professionals.get_client_record_by_user(assignment.professional_id, client_id) do
        %{id: id} ->
          Mehungry.Professionals.Pregnancy.pregnant?(Professionals.get_current_intake(id))

        _ ->
          false
      end

    socket
    |> assign(:pregnant?, pregnant?)
    |> assign(:plan_week, plan)
    |> assign(:plan_next_week, next_plan)
    |> assign(:today, today)
  end

  # The connected nutritionist's questionnaire, when they ask one: how many
  # questions there are and how many this client has answered. nil when there is
  # nothing to fill in.
  defp questionnaire(nil, _user), do: nil

  defp questionnaire(assignment, user),
    do: Professionals.questionnaire_status(assignment.professional_id, user.id)

  # Upcoming (soonest first) and past (latest first), split by time, not
  # status: a cancelled session next week is upcoming, with its badge (8-A).
  defp load_appointments(socket) do
    now = NaiveDateTime.utc_now()
    appointments = Professionals.list_appointments_for_client(socket.assigns.current_user.id)

    {upcoming, past} =
      Enum.split_with(appointments, &(NaiveDateTime.compare(&1.scheduled_at, now) == :gt))

    socket
    # Every payment belongs to one of these sessions, so the Payments section
    # names its nutritionists from here (no second read).
    |> assign(:professionals, Map.new(appointments, &{&1.professional_id, &1.professional}))
    |> assign(:upcoming_appointments, Enum.reverse(upcoming))
    |> assign(:past_appointments, past)
    # Packages bought and the sessions left in each (C-4): always the
    # signed-in user's own.
    |> assign(
      :packages,
      Professionals.list_client_packages_for_client(socket.assigns.current_user.id)
    )
    |> assign_booked_profile()
  end

  @payments_page 10

  # What this client has paid (C-2), newest first; offset 0 starts the list,
  # a later offset appends. One row more than the page tells whether to offer
  # "Show more". Always the signed-in user's own rows.
  defp load_payments(socket, offset) do
    rows =
      Professionals.list_client_payments(socket.assigns.current_user.id,
        limit: @payments_page + 1,
        offset: offset
      )

    page = Enum.take(rows, @payments_page)
    earlier = if offset == 0, do: [], else: socket.assigns.payments

    socket
    |> assign(:payments, earlier ++ page)
    |> assign(:payments_more?, length(rows) > @payments_page)
  end

  # A client who booked but isn't connected still has a nutritionist: the one
  # an upcoming, live booking is with, shown on the hub instead of "Find a
  # nutritionist". Not one they disconnected from (a kept file says so).
  defp assign_booked_profile(socket) do
    a = socket.assigns
    left = MapSet.new(a[:past_files] || [], & &1.professional_id)

    profile =
      Enum.find_value(a[:upcoming_appointments] || [], fn
        %{
          status: status,
          professional_id: pid,
          professional: %{professional_profile: %Professionals.ProfessionalProfile{} = p}
        }
        when status in ["requested", "accepted"] ->
          if MapSet.member?(left, pid), do: nil, else: p

        _ ->
          nil
      end)

    assign(socket, :booked_profile, profile)
  end

  # ── Events ─────────────────────────────────────────────────────────────────
  # Invitation handlers lifted from NutritionistLive.UserInvitations.
  @impl true
  def handle_event("more_payments", _params, socket) do
    {:noreply, load_payments(socket, length(socket.assigns.payments))}
  end

  def handle_event("dismiss_food_prefs_nudge", _params, socket) do
    {:noreply, assign(socket, :food_prefs_nudge?, false)}
  end

  @impl true
  def handle_event("accept_invitation", %{"id" => id}, socket) do
    client_id = socket.assigns.current_user.id

    case Professionals.accept_invitation(String.to_integer(id), client_id) do
      {:ok, assignment} ->
        # The questionnaire came with the invitation: go straight to it (D-6).
        # That page asks for the health-data consent before any question.
        if Professionals.questionnaire_after_connect?(assignment.professional_id, client_id) do
          {:noreply,
           socket
           |> put_flash(
             :info,
             gettext("You now have a nutritionist! One more step: their questionnaire.")
           )
           |> push_navigate(to: ~p"/nutritionist-onboarding/#{assignment.professional_id}")}
        else
          {:noreply,
           socket
           |> load_connection()
           |> load_appointments()
           |> put_flash(:info, gettext("You now have a nutritionist!"))}
        end

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not accept invitation."))}
    end
  end

  @impl true
  def handle_event("decline_invitation", %{"id" => id}, socket) do
    client_id = socket.assigns.current_user.id

    case Professionals.decline_invitation(String.to_integer(id), client_id) do
      {:ok, _} ->
        {:noreply,
         socket
         |> load_connection()
         |> put_flash(:info, gettext("Invitation declined."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not decline invitation."))}
    end
  end

  # Clinical-data consent (health data shared with the nutritionist): given or
  # withdrawn here, with equal ease.
  @impl true
  def handle_event("grant_clinical_consent", _params, socket) do
    {:ok, _consent} = MehungryWeb.ClinicalConsent.grant(socket.assigns.current_user.id)

    {:noreply,
     socket
     |> assign(:clinical_consent?, true)
     |> put_flash(:info, gettext("Thank you — your consent is recorded."))}
  end

  @impl true
  def handle_event("withdraw_clinical_consent", _params, socket) do
    MehungryWeb.ClinicalConsent.withdraw(socket.assigns.current_user.id)

    {:noreply,
     socket
     |> assign(:clinical_consent?, false)
     |> put_flash(:info, gettext("Your consent is withdrawn."))}
  end

  @impl true
  def handle_event("request_file_deletion", %{"id" => id}, socket) do
    user_id = socket.assigns.current_user.id

    case Professionals.request_record_deletion(user_id, String.to_integer(id)) do
      {:ok, _} ->
        {:noreply,
         socket
         |> load_connection()
         |> put_flash(:info, gettext("Request sent. Your former nutritionist has been told."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not send the request."))}
    end
  end

  def handle_event("save_name", %{"name" => name}, socket) do
    case Mehungry.Accounts.set_user_name(socket.assigns.current_user, name) do
      {:ok, user} ->
        {:noreply,
         socket
         |> assign(:current_user, user)
         |> put_flash(:info, gettext("Thanks — your nutritionist will see your name."))}

      {:error, _} ->
        {:noreply,
         put_flash(socket, :error, gettext("Please type your name (2 letters or more)."))}
    end
  end

  def handle_event("unlink_nutritionist", _params, socket) do
    case Professionals.unassign_nutritionist(socket.assigns.current_user.id) do
      {:ok, _} ->
        {:noreply,
         socket
         |> load_connection()
         |> put_flash(:info, gettext("Nutritionist removed."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not remove nutritionist."))}
    end
  end

  @impl true
  def handle_event("cancel", %{"id" => id}, socket) do
    user = socket.assigns.current_user

    case Professionals.get_appointment_for_client(user.id, id) do
      nil ->
        {:noreply, put_flash(socket, :error, gettext("Appointment not found."))}

      appt ->
        # Compute the refund *before* cancelling (the payment status changes after).
        refund = Professionals.client_cancellation_refund_cents(appt)
        paid? = paid_online?(appt)

        case Professionals.cancel_appointment(appt) do
          {:ok, _} ->
            AppointmentMailerWorker.enqueue("cancelled_by_client", appt.id, %{
              client_name: user.name || user.email,
              cta_url: url(~p"/nutritionist/appointments")
            })

            {:noreply,
             socket
             |> load_appointments()
             |> put_flash(:info, cancel_message(paid?, refund))}

          {:error, :refund_failed} ->
            {:noreply, put_flash(socket, :error, refund_failed_message())}

          _ ->
            {:noreply, put_flash(socket, :error, gettext("Could not cancel the appointment."))}
        end
    end
  end

  defp paid_online?(appt) do
    case Professionals.get_payment_for_appointment(appt.id) do
      %{status: status} when status in ~w(authorized paid) -> true
      _ -> false
    end
  end

  defp refund_failed_message,
    do:
      gettext(
        "We couldn't process the refund, so the appointment is still booked. Please try again in a moment."
      )

  # A session that was never paid online has nothing to refund: don't talk about
  # refunds at all (found by the workspace tutorials, 2026-12-12).
  defp cancel_message(false, _cents),
    do: gettext("Appointment cancelled. Your nutritionist has been told.")

  defp cancel_message(true, 0),
    do: gettext("Appointment cancelled. No refund applies for this cancellation time.")

  defp cancel_message(true, cents),
    do:
      gettext("Appointment cancelled. A refund of %{amount} is on its way to your card.",
        amount: euros(cents)
      )

  # ── Render ──────────────────────────────────────────────────────────────────
  @impl true
  def render(assigns) do
    ~H"""
    <%!-- Room at the bottom for the floating feedback button, which covered the
         last appointment card on a phone (9-E). --%>
    <div class="max-w-3xl mx-auto px-4 pt-8 pb-28">
      <h1 class="text-2xl font-display font-bold text-parchment mb-6">
        {if @assignment || @booked_profile,
          do: gettext("Your nutritionist"),
          else: gettext("Find a nutritionist")}
      </h1>

      <%!-- The hub leads with the week's plan (8-E). --%>
      <MehungryWeb.ClientPlanWeek.card
        :if={@assignment && @plan_week}
        plan={@plan_week}
        today={@today}
        pdf_href={~p"/my-nutritionist/plan?#{[week: Date.to_iso8601(@plan_week.monday)]}"}
        calendar_href={~p"/calendar"}
      />
      <MehungryWeb.ClientPlanWeek.card
        :if={@assignment && @plan_next_week}
        id="client-plan-next-week"
        plan={@plan_next_week}
        today={@today}
        pdf_href={~p"/my-nutritionist/plan?#{[week: Date.to_iso8601(@plan_next_week.monday)]}"}
        calendar_href={~p"/calendar/ondate/#{Date.to_iso8601(@plan_next_week.monday)}"}
      />

      <%!-- Pending invitations — only when unconnected (a connected client has one
           nutritionist; invitations from others aren't surfaced on this hub). --%>
      <section
        :if={is_nil(@assignment) and @invitations != []}
        class="mb-8 space-y-3"
        aria-label={gettext("Invitations")}
      >
        <h2 class="text-sm font-semibold text-parchment-dim uppercase tracking-wide">
          {gettext("Invitations")}
        </h2>
        <div
          :for={inv <- @invitations}
          class="bg-ink-panel border border-paprika/30 rounded-xl p-4 flex items-center justify-between gap-3"
        >
          <div class="flex items-center gap-2 min-w-0">
            <.icon name="hero-envelope" class="h-5 w-5 text-paprika flex-shrink-0" />
            <div class="min-w-0">
              <p class="text-parchment text-sm">
                {gettext("%{name} invited you to connect.",
                  name: MehungryWeb.ProfessionalName.of(inv.professional)
                )}
              </p>
              <p :if={inv.questionnaire_requested_at} class="text-parchment-dim text-xs mt-0.5">
                {gettext(
                  "They also sent you their questionnaire — you can answer it right after you accept."
                )}
              </p>
            </div>
          </div>
          <div class="flex gap-2 flex-shrink-0">
            <button
              type="button"
              phx-click="accept_invitation"
              phx-value-id={inv.id}
              class="px-3 py-1.5 rounded-lg bg-basil text-ink text-sm font-medium hover:opacity-90 transition"
            >
              {gettext("Accept")}
            </button>
            <button
              type="button"
              phx-click="decline_invitation"
              phx-value-id={inv.id}
              class="px-3 py-1.5 rounded-lg border border-ink-panel2 text-parchment-dim hover:text-parchment text-sm transition"
            >
              {gettext("Decline")}
            </button>
          </div>
        </div>
      </section>

      <%= cond do %>
        <% @connected_profile -> %>
          <%!-- Connected: public-profile preview + CTAs --%>
          <section class="mb-10">
            <.nutritionist_card profile={@connected_profile} variant={:preview}>
              <:actions>
                <.live_component
                  module={MehungryWeb.AppointmentBookingComponent}
                  id="my-nutritionist-booking"
                  variant={:button}
                  profile={@connected_profile}
                  current_user={@current_user}
                  payments_enabled={@payments_enabled}
                  viewer_tz={@viewer_tz}
                  return_path={~p"/my-nutritionist"}
                />
                <.link
                  :if={@connected_profile.slug}
                  navigate={~p"/nutritionists/#{@connected_profile.slug}"}
                  class="px-3 py-1.5 rounded-lg border border-paprika/40 text-paprika hover:bg-paprika/10 text-sm transition"
                >
                  {gettext("View full profile")}
                </.link>
                <a
                  href="#messages"
                  class="px-3 py-1.5 rounded-lg border border-paprika/40 text-paprika hover:bg-paprika/10 text-sm transition inline-flex items-center gap-1.5"
                >
                  <.icon name="hero-chat-bubble-left-right" class="h-4 w-4" /> {gettext("Message")}
                </a>
                <a
                  href="#appointments"
                  class="px-3 py-1.5 rounded-lg border border-ink-panel2 text-parchment-dim hover:text-parchment text-sm transition"
                >
                  {gettext("Appointments")}
                </a>
                <.end_relationship_menu />
              </:actions>
            </.nutritionist_card>
          </section>
        <% @assignment -> %>
          <%!-- Connected, but the professional has no published public profile:
               show the connected nutritionist from the account (never the directory). --%>
          <section class="mb-10">
            <div class="bg-ink-panel border border-ink-panel2 rounded-xl p-5">
              <div class="flex items-center gap-3">
                <img
                  :if={@assignment.professional.profile_pic}
                  src={@assignment.professional.profile_pic}
                  alt={MehungryWeb.ProfessionalName.of(@assignment.professional)}
                  class="w-14 h-14 rounded-full object-cover"
                />
                <div
                  :if={is_nil(@assignment.professional.profile_pic)}
                  class="w-14 h-14 rounded-full bg-paprika/10 text-paprika flex items-center justify-center font-bold text-lg"
                >
                  {MehungryWeb.ProfessionalName.initial(@assignment.professional)}
                </div>
                <p class="font-semibold text-parchment truncate">
                  {MehungryWeb.ProfessionalName.of(@assignment.professional)}
                </p>
              </div>
              <div class="flex flex-wrap gap-2 mt-4">
                <a
                  href="#messages"
                  class="px-3 py-1.5 rounded-lg border border-paprika/40 text-paprika hover:bg-paprika/10 text-sm transition inline-flex items-center gap-1.5"
                >
                  <.icon name="hero-chat-bubble-left-right" class="h-4 w-4" /> {gettext("Message")}
                </a>
                <a
                  href="#appointments"
                  class="px-3 py-1.5 rounded-lg border border-ink-panel2 text-parchment-dim hover:text-parchment text-sm transition"
                >
                  {gettext("Appointments")}
                </a>
                <.end_relationship_menu />
              </div>
            </div>
          </section>
        <% @booked_profile -> %>
          <%!-- Booked but not connected (8-A): the nutritionist they booked with,
               not an empty "find a nutritionist" page. --%>
          <section id="booked-nutritionist" class="mb-10">
            <.nutritionist_card profile={@booked_profile} variant={:preview}>
              <:actions>
                <.live_component
                  module={MehungryWeb.AppointmentBookingComponent}
                  id="my-nutritionist-booking"
                  variant={:button}
                  profile={@booked_profile}
                  current_user={@current_user}
                  payments_enabled={@payments_enabled}
                  viewer_tz={@viewer_tz}
                  return_path={~p"/my-nutritionist"}
                />
                <.link
                  :if={@booked_profile.slug}
                  navigate={~p"/nutritionists/#{@booked_profile.slug}"}
                  class="px-3 py-1.5 rounded-lg border border-paprika/40 text-paprika hover:bg-paprika/10 text-sm transition"
                >
                  {gettext("View full profile")}
                </.link>
              </:actions>
            </.nutritionist_card>
            <p class="text-parchment-dim text-sm mt-3">
              {gettext(
                "Messages and your plan appear here once your nutritionist adds you as a client."
              )}
            </p>
          </section>
        <% true -> %>
          <%!-- Unconnected: no directory search/list — just an empty state. --%>
          <section class="mb-10 flex flex-col items-center text-center py-10">
            <svg
              xmlns="http://www.w3.org/2000/svg"
              fill="none"
              viewBox="0 0 24 24"
              stroke-width="1.5"
              stroke="currentColor"
              class="w-16 h-16 text-parchment-dim mb-4"
            >
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                d="M18 18.72a9.094 9.094 0 0 0 3.741-.479 3 3 0 0 0-4.682-2.72m.94 3.198.001.031c0 .225-.012.447-.037.666A11.944 11.944 0 0 1 12 21c-2.17 0-4.207-.576-5.963-1.584A6.062 6.062 0 0 1 6 18.719m12 0a5.971 5.971 0 0 0-.941-3.197m0 0A5.995 5.995 0 0 0 12 12.75a5.995 5.995 0 0 0-5.058 2.772m0 0a3 3 0 0 0-4.681 2.72 8.986 8.986 0 0 0 3.74.477m.94-3.197a5.971 5.971 0 0 0-.94 3.197M15 6.75a3 3 0 1 1-6 0 3 3 0 0 1 6 0Zm6 3a2.25 2.25 0 1 1-4.5 0 2.25 2.25 0 0 1 4.5 0Zm-13.5 0a2.25 2.25 0 1 1-4.5 0 2.25 2.25 0 0 1 4.5 0Z"
              />
            </svg>
            <p class="text-parchment-dim text-sm mb-4">
              {gettext("You're not connected to a nutritionist yet.")}
            </p>
            <.link navigate={~p"/nutritionists"} class="text-paprika hover:text-paprika-soft text-sm">
              {gettext("Browse the full directory")} →
            </.link>
          </section>
      <% end %>

      <%!-- The mobile app: push is its real advantage for a connected client,
           so the pitch is the reply notification, not "we have an app". --%>
      <section
        :if={@assignment}
        id="android-app-card"
        class="mb-10 flex flex-wrap items-center justify-between gap-3 rounded-xl border border-ink-panel2 bg-ink-panel px-5 py-4"
      >
        <div class="flex min-w-0 items-center gap-3">
          <.icon name="hero-device-phone-mobile" class="h-6 w-6 flex-none text-basil" />
          <p class="text-sm text-parchment">
            {gettext(
              "Get notified when your nutritionist replies — your plan and messages, on your phone."
            )}
          </p>
        </div>
        <div class="flex flex-none flex-wrap gap-x-4 gap-y-1">
          <a
            href={MehungryWeb.AppLinks.android_url("client_hub")}
            target="_blank"
            rel="noopener"
            class="text-sm font-semibold text-paprika-soft transition-colors hover:text-parchment"
          >
            {gettext("Get the Android app")} →
          </a>
          <a
            href={MehungryWeb.AppLinks.ios_url("client_hub")}
            target="_blank"
            rel="noopener"
            class="text-sm font-semibold text-paprika-soft transition-colors hover:text-parchment"
          >
            {gettext("Get the iPhone app")} →
          </a>
        </div>
      </section>

      <%!-- Health-data consent: asked once connected, withdrawable from the same place. --%>
      <section :if={@assignment} id="health-data-consent" class="mb-10">
        <MehungryWeb.ClinicalConsent.consent_card :if={not @clinical_consent?} />
        <MehungryWeb.ClinicalConsent.consent_status :if={@clinical_consent?} />
      </section>

      <MehungryWeb.PregnancyFoodSafety.block
        :if={@assignment && @pregnant?}
        locale={Gettext.get_locale(MehungryWeb.Gettext)}
        class="mb-10"
      />

      <%!-- A client with no name is asked for it (9-F): otherwise their
           nutritionist knows them only by their email address. --%>
      <form
        :if={@assignment && is_nil(@current_user.name)}
        id="ask-name"
        phx-submit="save_name"
        class="mb-10 rounded-xl border border-ink-panel2 bg-ink-panel px-5 py-4 flex flex-wrap items-end gap-3"
      >
        <label class="min-w-0 flex-1">
          <span class="block text-sm text-parchment mb-1">
            {gettext("What's your name? Your nutritionist sees it on your file.")}
          </span>
          <input
            type="text"
            name="name"
            required
            minlength="2"
            maxlength="80"
            autocomplete="name"
            class="w-full rounded-lg border border-ink-panel2 bg-ink px-3 py-2 text-sm text-parchment"
          />
        </label>
        <button
          type="submit"
          class="px-4 py-2 rounded-lg bg-paprika text-ink text-sm font-semibold hover:bg-paprika-soft"
        >
          {gettext("Save")}
        </button>
      </form>

      <%!-- The nutritionist's questionnaire, when they ask one. --%>
      <MehungryWeb.ClientQuestionnaireCard.card
        :if={@questionnaire}
        questionnaire={@questionnaire}
        href={~p"/nutritionist-onboarding/#{@questionnaire.professional_id}"}
      />

      <div :if={@assignment && @food_prefs_nudge?} class="mb-10">
        <MehungryWeb.FoodPreferencesComponents.nudge text={
          gettext(
            "Tell your nutritionist the foods you love, what you must avoid, and how much time you have to cook. Takes about a minute."
          )
        } />
      </div>

      <%!-- The next appointments, after the plan and before messages (8-E). --%>
      <section :if={@upcoming_appointments != []} id="upcoming-appointments" class="mb-10">
        <h2 class="text-xl font-display font-bold text-parchment mb-4">
          {gettext("Upcoming appointments")}
        </h2>
        <div class="space-y-3">
          <.appointment_row
            :for={appt <- @upcoming_appointments}
            appt={appt}
            current_user={@current_user}
            viewer_tz={@viewer_tz}
            from_package?={from_package?(appt, @packages)}
          />
        </div>
      </section>

      <%!-- Packages bought and the sessions left in each (C-4). --%>
      <section :if={@packages != []} id="my-packages" class="mb-10">
        <h2 class="text-xl font-display font-bold text-parchment mb-4">
          {gettext("Your packages")}
        </h2>
        <ul class="bg-ink-panel border border-ink-panel2 rounded-xl divide-y divide-ink-panel2">
          <li :for={package <- @packages} id={"my-package-#{package.id}"} class="p-4">
            <p class="text-parchment-dim text-xs break-words">
              {MehungryWeb.ProfessionalName.of(
                Map.get(@professionals, package.professional_id) || package.professional
              )}
            </p>
            <p class="text-parchment font-medium mt-0.5 break-words">
              {gettext("%{name}: %{left} of %{total} sessions left",
                name: package.name,
                left: package.left,
                total: package.total
              )}
            </p>
            <p class="text-parchment-dim text-sm mt-0.5">
              {gettext("%{used} used · %{booked} booked",
                used: package.used,
                booked: package.booked
              )}
            </p>
          </li>
        </ul>
        <p class="text-parchment-dim text-xs mt-2">
          {gettext("Your nutritionist counts each session against the package.")}
        </p>
      </section>

      <%!-- Messages — the client↔nutritionist thread, embedded here (no standalone
           page): messaging is only meaningful once a client is connected. --%>
      <section :if={@assignment} id="messages" class="mb-10">
        <h2 class="text-xl font-display font-bold text-parchment mb-4">{gettext("Messages")}</h2>
        <.live_component
          module={MehungryWeb.MyNutritionistLive.MessagesComponent}
          id="my-nutritionist-messages"
          assignment={@assignment}
          current_user={@current_user}
          tz={@viewer_tz || Mehungry.Time.tz(@connected_profile)}
        />
      </section>

      <%!-- Files past nutritionists keep (P2-04): download a copy, ask for deletion. --%>
      <section :if={@past_files != []} id="past-files" class="mb-10">
        <h2 class="text-xl font-display font-bold text-parchment mb-1">
          {gettext("Files kept by past nutritionists")}
        </h2>
        <p class="text-parchment-dim text-sm mb-4">
          {gettext(
            "When you stop working with a nutritionist, they keep your file but can no longer change it. You can download a copy or ask them to delete it; they may have to keep health records for a legal period."
          )}
        </p>
        <ul class="space-y-2">
          <li
            :for={file <- @past_files}
            id={"past-file-#{file.id}"}
            class="flex flex-wrap items-center gap-3 bg-ink-panel border border-ink-panel2 rounded-xl px-4 py-3"
          >
            <div class="flex-1 min-w-0">
              <p class="text-parchment font-medium truncate">
                {file.nutritionist_name || gettext("Your former nutritionist")}
              </p>
              <p :if={file.deletion_requested_at} class="text-xs text-parchment-dim">
                {gettext("Deletion requested on %{date}",
                  date: MehungryWeb.DateFmt.strftime(file.deletion_requested_at, "%b %-d, %Y")
                )}
              </p>
            </div>
            <div class="flex flex-wrap gap-2">
              <a
                href={~p"/my-nutritionist/files/#{file.id}/download"}
                download
                class="px-3 py-1.5 rounded-lg border border-ink-panel2 text-parchment hover:bg-ink-panel2 text-sm transition"
              >
                {gettext("Download a copy")}
              </a>
              <button
                :if={is_nil(file.deletion_requested_at)}
                type="button"
                phx-click="request_file_deletion"
                phx-value-id={file.id}
                data-confirm={
                  gettext("Ask this nutritionist to delete your file? They are told straight away.")
                }
                class="px-3 py-1.5 rounded-lg border border-ink-panel2 text-parchment-dim hover:text-paprika hover:border-paprika/40 text-sm transition"
              >
                {gettext("Request deletion")}
              </button>
            </div>
          </li>
        </ul>
      </section>

      <%!-- Appointments — secondary section --%>
      <section id="appointments">
        <h2
          :if={@upcoming_appointments == []}
          class="text-xl font-display font-bold text-parchment mb-4"
        >
          {gettext("Appointments")}
        </h2>

        <p
          :if={@upcoming_appointments == [] and @past_appointments == []}
          class="text-parchment-dim text-sm"
        >
          {gettext("You have no appointments yet.")}
        </p>

        <%!-- Upcoming ones lead the hub, after the plan (8-E). --%>

        <div :if={@past_appointments != []} id="past-appointments">
          <h3 class="text-sm font-semibold text-parchment-dim mb-2">
            {if @upcoming_appointments == [],
              do: gettext("Past"),
              else: gettext("Past appointments")}
          </h3>
          <div class="space-y-3 max-h-96 overflow-y-auto pr-1">
            <.appointment_row
              :for={appt <- @past_appointments}
              appt={appt}
              viewer_tz={@viewer_tz}
              from_package?={from_package?(appt, @packages)}
            />
          </div>
        </div>
      </section>

      <%!-- What the client has paid (C-2): the amount and any refund, never
           the platform fee or the nutritionist's net. --%>
      <section :if={@payments != []} id="payment-history" class="mt-10">
        <h2 class="text-xl font-display font-bold text-parchment">{gettext("Payments")}</h2>
        <p class="text-parchment-dim text-sm mt-1 mb-4">
          {gettext("What you have paid, online and at the practice.")}
        </p>
        <ul class="bg-ink-panel border border-ink-panel2 rounded-xl divide-y divide-ink-panel2">
          <li
            :for={payment <- @payments}
            id={"my-payment-#{payment.id}"}
            class="p-4 flex items-start justify-between gap-4"
          >
            <div class="min-w-0">
              <p class="text-parchment font-medium break-words">
                {MehungryWeb.ProfessionalName.of(Map.get(@professionals, payment.professional_id))}
              </p>
              <p class="text-parchment-dim text-sm mt-0.5 break-words">
                {payment_date(payment, @viewer_tz)}
                <span :if={payment_service(payment)}>· {payment_service(payment)}</span>
              </p>
              <p class="text-parchment-dim text-xs mt-1">{payment_status(payment)}</p>
            </div>
            <p class="flex-shrink-0 text-parchment font-semibold [font-variant-numeric:tabular-nums]">
              {euros(payment.gross_cents)}
            </p>
          </li>
        </ul>
        <button
          :if={@payments_more?}
          id="my-payments-more"
          type="button"
          phx-click="more_payments"
          class="mt-2 text-sm text-paprika hover:underline py-2"
        >
          {gettext("Show more")}
        </button>
      </section>
    </div>
    """
  end

  # Ending the relationship sits in a "⋯" menu, worded as what it is (9-E):
  # "Αποσύνδεση" beside "Message" read as "log out".
  defp end_relationship_menu(assigns) do
    ~H"""
    <details id="relationship-menu" class="relative">
      <summary
        class="list-none cursor-pointer px-2.5 py-1.5 rounded-lg border border-ink-panel2 text-parchment-dim hover:text-parchment text-sm transition [&::-webkit-details-marker]:hidden"
        aria-label={gettext("More")}
      >
        <.icon name="hero-ellipsis-horizontal" class="h-4 w-4" />
      </summary>
      <div class="absolute right-0 z-10 mt-1 w-64 rounded-lg border border-ink-panel2 bg-ink-panel p-1 shadow-lg">
        <button
          type="button"
          id="end-relationship"
          phx-click="unlink_nutritionist"
          data-confirm={
            gettext(
              "Stop working with this nutritionist? They will no longer plan your meals or see what you log. Your appointments and messages stay, and they keep your file read-only; you can download a copy or ask them to delete it."
            )
          }
          class="w-full text-left rounded-md px-3 py-2 text-sm text-paprika hover:bg-paprika/10"
        >
          {gettext("Stop working together")}
        </button>
      </div>
    </details>
    """
  end

  attr(:appt, :map, required: true)
  attr(:viewer_tz, :string, default: nil)
  attr(:from_package?, :boolean, default: false)
  # Given for upcoming appointments only: with it the client can move one (C-5).
  attr(:current_user, :map, default: nil)

  defp appointment_row(assigns) do
    assigns =
      assign(
        assigns,
        :move_check,
        if(assigns.current_user, do: Professionals.client_reschedule_check(assigns.appt))
      )

    ~H"""
    <div
      id={"my-appt-#{@appt.id}"}
      class="bg-ink-panel border border-ink-panel2 rounded-xl p-4 flex items-start justify-between gap-4"
    >
      <div class="min-w-0">
        <div class="flex items-center gap-2 flex-wrap">
          <span class="text-parchment font-medium">
            {MehungryWeb.ProfessionalName.of(@appt.professional)}
          </span>
          {appointment_status_badge(@appt.status)}
        </div>
        <p class="text-parchment-dim text-sm mt-1">
          {scheduled_line(@appt, @viewer_tz)}
        </p>
        <%!-- Online or in person, and where the call is (9-E): an online
             session with no link yet says the link will come. --%>
        <p class="text-parchment-dim text-xs mt-1 flex items-center gap-1.5">
          <%= if Map.get(@appt, :modality) == "online" do %>
            <.icon name="hero-video-camera" class="w-3.5 h-3.5 text-basil" />
            <span class="text-parchment">{gettext("Online")}</span>
            <span :if={@appt.status == "accepted" and not has_link?(@appt)}>
              · {gettext("your nutritionist will send the video link")}
            </span>
          <% else %>
            <.icon name="hero-building-office" class="w-3.5 h-3.5" />
            <span>{gettext("In person")}</span>
          <% end %>
        </p>
        <p :if={@appt.payment} class="text-parchment-dim text-xs mt-1">
          {payment_line(@appt.payment)}
        </p>
        <%!-- The cancellation rule this booking was made under (D-12). --%>
        <p
          :if={cancellable?(@appt) and cancellation_line(@appt)}
          data-role="cancellation-rule"
          class="text-parchment-dim text-xs mt-1"
        >
          {cancellation_line(@appt)}
        </p>
        <%!-- Paid at the practice, as the nutritionist recorded it (C-2). --%>
        <p :if={practice_line(@appt)} class="text-parchment-dim text-xs mt-1">
          {practice_line(@appt)}
        </p>
        <p :if={@from_package?} data-from-package class="text-parchment-dim text-xs mt-1">
          {gettext("From your package")}
        </p>
        <p
          :if={@move_check == {:error, :card_payment}}
          data-role="move-ask-nutritionist"
          class="text-parchment-dim text-xs mt-1"
        >
          {gettext(
            "This appointment has an online payment — ask your nutritionist to change the time."
          )}
        </p>
        <a
          :if={joinable?(@appt)}
          href={@appt.meeting_url}
          target="_blank"
          rel="noopener noreferrer"
          class="inline-flex items-center gap-1.5 mt-2 text-sm font-semibold text-basil hover:text-parchment transition"
        >
          <.icon name="hero-video-camera" class="w-4 h-4" /> {gettext("Join video call")}
        </a>
      </div>
      <div :if={cancellable?(@appt)} class="flex-shrink-0 flex flex-col gap-2">
        <.live_component
          :if={@move_check == :ok}
          module={MehungryWeb.MyNutritionistLive.RescheduleComponent}
          id={"move-appt-#{@appt.id}"}
          appointment={@appt}
          current_user={@current_user}
          viewer_tz={@viewer_tz}
        />
        <button
          type="button"
          phx-click="cancel"
          phx-value-id={@appt.id}
          data-confirm={cancel_confirm(@appt)}
          class="px-3 py-1.5 rounded-lg border border-paprika/40 text-paprika hover:bg-paprika/10 text-sm transition"
        >
          {gettext("Cancel")}
        </button>
      </div>
    </div>
    """
  end

  # ── View helpers ─────────────────────────────────────────────────────────────

  # A client can cancel a future appointment that hasn't already ended/been
  # declined or cancelled. scheduled_at is stored UTC — compared against UTC now.
  defp cancellable?(%{status: status, scheduled_at: at}) do
    status in ["requested", "accepted"] and
      NaiveDateTime.compare(at, NaiveDateTime.utc_now()) == :gt
  end

  # The video link is offered for a confirmed appointment until it is over
  # (an appointment with no recorded end is treated as one hour long).
  defp joinable?(%{status: "accepted", meeting_url: url, scheduled_at: at} = appt)
       when is_binary(url) and url != "" do
    ends_at = Map.get(appt, :ends_at) || NaiveDateTime.add(at, 3600)
    NaiveDateTime.compare(ends_at, NaiveDateTime.utc_now()) == :gt
  end

  defp joinable?(_appt), do: false

  defp has_link?(%{meeting_url: url}) when is_binary(url) and url != "", do: true
  defp has_link?(_appt), do: false

  defp cancel_confirm(appt) do
    refund = Professionals.client_cancellation_refund_cents(appt)

    case appt.payment do
      nil ->
        gettext("Cancel this appointment?")

      %{status: "paid", amount_cents: total} when is_integer(total) and refund < total ->
        gettext("Cancel this appointment? You'll be refunded %{amount} of the %{total} you paid.",
          amount: euros(refund),
          total: euros(total)
        )

      _ ->
        gettext("Cancel this appointment? You'll be refunded %{amount}.", amount: euros(refund))
    end
  end

  # Appointment times are stored as UTC. They are shown on the client's own
  # clock (the browser's zone, 8-A); the zone is named only when it differs
  # from the practice's, or when the browser's zone isn't known yet (then the
  # practice's clock is used, tagged so it isn't misread).
  defp scheduled_line(appt, viewer_tz) do
    practice_tz = professional_tz(appt)
    tz = viewer_tz || practice_tz
    dt = Mehungry.Time.to_local_dt(appt.scheduled_at, tz)
    line = MehungryWeb.DateFmt.strftime(dt, "%a %-d %b %Y · %H:%M")

    if viewer_tz == practice_tz, do: line, else: line <> " " <> dt.zone_abbr
  end

  # The timezone lives on the ProfessionalProfile (not the consumer UserProfile).
  defp professional_tz(%{professional: %{professional_profile: %{} = profile}}),
    do: Mehungry.Time.tz(profile)

  defp professional_tz(_), do: Mehungry.Time.tz(nil)

  # A session counted against one of the client's live packages (C-4), with
  # no payment line of its own (the session that paid for the package has one).
  defp from_package?(appt, packages) do
    not is_nil(appt.client_package_id) and
      Enum.any?(packages, &(&1.id == appt.client_package_id)) and
      is_nil(practice_line(appt)) and
      not match?(
        %{status: status} when status in ~w(authorized paid partially_refunded refunded),
        appt.payment
      )
  end

  defp payment_line(%{status: "paid", amount_cents: amount}),
    do: gettext("Paid %{amount}", amount: euros(amount))

  defp payment_line(%{status: "authorized", amount_cents: amount}),
    do: gettext("%{amount} on hold (captured when accepted)", amount: euros(amount))

  defp payment_line(%{status: "partially_refunded", refunded_amount_cents: r}),
    do: gettext("Partially refunded %{amount}", amount: euros(r))

  defp payment_line(%{status: "refunded"}), do: gettext("Refunded")
  defp payment_line(%{status: "canceled"}), do: gettext("Hold released")
  defp payment_line(_), do: ""

  # What cancelling an online-paid appointment gives back, by the rule the
  # booking carries — never the nutritionist's current setting. Nil when there
  # is no card payment to refund.
  defp cancellation_line(%{payment: %{status: "paid"}} = appt) do
    rule = Professionals.cancellation_policy_for_appointment(appt)

    gettext(
      "Cancelling: %{full}h or more before, you get everything back except the booking fee; between %{partial} and %{full}h before, half; under %{partial}h or for a no-show, nothing.",
      full: rule.full_hours,
      partial: rule.half_hours
    )
  end

  defp cancellation_line(%{payment: %{status: "authorized"}} = appt) do
    rule = Professionals.cancellation_policy_for_appointment(appt)

    gettext(
      "Nothing is charged until your nutritionist accepts; cancelling before that releases the hold. After that: %{full}h or more before, everything back except the booking fee; between %{partial} and %{full}h before, half; under %{partial}h or for a no-show, nothing.",
      full: rule.full_hours,
      partial: rule.half_hours
    )
  end

  defp cancellation_line(_appt), do: nil

  # A session the nutritionist recorded as paid at the practice: "€50.00 · Paid
  # at the practice · cash". Nothing for a no-charge session.
  defp practice_line(%{practice_paid_at: %NaiveDateTime{}, practice_amount_cents: cents} = appt)
       when is_integer(cents) and cents > 0,
       do: euros(cents) <> " · " <> practice_status(appt.practice_payment_method)

  defp practice_line(_appt), do: nil

  defp practice_status(method),
    do:
      gettext("Paid at the practice · %{method}",
        method: String.downcase(MehungryWeb.PracticePaymentLabels.method_label(method))
      )

  # The day a payment is about, on the client's clock. An online payment is
  # dated when it was taken; one made at the practice by its session — the
  # moment the nutritionist typed it in is their bookkeeping, not the client's.
  defp payment_date(%{source: "practice", session_at: %NaiveDateTime{} = at}, tz),
    do: local_day(at, tz)

  defp payment_date(%{ts: ts}, tz), do: local_day(ts, tz)

  defp local_day(utc, tz),
    do: utc |> Mehungry.Time.to_local(tz) |> MehungryWeb.DateFmt.strftime("%-d %b %Y")

  defp payment_service(%{service: %{name: name} = service}) when is_binary(name) and name != "",
    do: MehungryWeb.SessionTitle.service_label(service)

  defp payment_service(_payment), do: nil

  defp payment_status(%{source: "practice", method: method}), do: practice_status(method)

  defp payment_status(%{status: "partially_refunded", refunded_cents: refunded}),
    do: gettext("Partly refunded %{amount}", amount: euros(refunded))

  defp payment_status(%{status: "refunded", refunded_cents: refunded}),
    do: gettext("Refunded %{amount}", amount: euros(refunded))

  defp payment_status(_payment), do: gettext("Paid online")

  defp appointment_status_badge(status) do
    {label, classes} =
      case status do
        "requested" -> {gettext("Awaiting confirmation"), "text-amber-300 border-amber-400/40"}
        "accepted" -> {gettext("Confirmed"), "text-basil border-basil/40"}
        "declined" -> {gettext("Declined"), "text-parchment-dim border-ink-panel2"}
        "cancelled" -> {gettext("Cancelled"), "text-parchment-dim border-ink-panel2"}
        "no_show" -> {gettext("No-show"), "text-parchment-dim border-ink-panel2"}
        _ -> {status, "text-parchment-dim border-ink-panel2"}
      end

    assigns = %{label: label, classes: classes}

    ~H"""
    <span class={["text-xs border rounded px-1.5 py-0.5", @classes]}>{@label}</span>
    """
  end

  # One format per locale ("€50.00" / "50,00 €"), 6-F.
  defp euros(cents), do: MehungryWeb.NumFmt.euros(cents)
end
