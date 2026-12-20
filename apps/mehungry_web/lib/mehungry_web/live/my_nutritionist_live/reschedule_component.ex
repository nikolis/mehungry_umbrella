defmodule MehungryWeb.MyNutritionistLive.RescheduleComponent do
  @moduledoc """
  The "Move" button of one upcoming appointment on the client's hub, and its
  dialog (outside review C-5): pick another free day and time, confirm.

  Rendered only for an appointment the client may move
  (`Professionals.client_reschedulable?/1`). The free times come from
  `Professionals.client_reschedule_slots/3` — loaded when the dialog opens —
  and the move itself is `Professionals.reschedule_appointment_by_client/3`,
  the same function the mobile API calls. The appointment is fetched again
  through the signed-in client on every confirm; the host is told with
  `{:appointment_rescheduled, appointment}`.
  """
  use MehungryWeb, :live_component

  alias Mehungry.Professionals

  @window_days 30

  # ── Render ─────────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id}>
      <button
        type="button"
        phx-click="open_move"
        phx-target={@myself}
        data-role="move-appointment"
        class="w-full px-3 py-1.5 rounded-lg border border-ink-panel2 text-parchment hover:border-paprika/50 text-sm transition"
      >
        {pgettext("client appointment", "Move")}
      </button>

      <.modal
        :if={@open?}
        id={"move-appointment-#{@appointment.id}"}
        size={:sm}
        title={gettext("Move this appointment")}
        show
        on_cancel={JS.push("close_move", target: @myself)}
      >
        <p
          :if={@error}
          data-role="move-error"
          class="mb-4 rounded-lg border border-paprika/40 bg-paprika/10 px-3 py-2 text-sm text-paprika"
        >
          {@error}
        </p>

        <p :if={@slots_by_date == []} class="text-sm text-parchment-dim">
          {gettext("No free times in the next 30 days.")}
        </p>

        <div :if={@slots_by_date != []}>
          <p class="text-[11px] font-semibold text-parchment-dim uppercase tracking-wide mb-2">
            {gettext("Choose a new day")}
          </p>
          <div class="flex gap-2 overflow-x-auto pb-2 mb-5 m3-scrollbar">
            <button
              :for={{date, _slots} <- @slots_by_date}
              type="button"
              phx-click="select_move_date"
              phx-value-date={Date.to_iso8601(date)}
              phx-target={@myself}
              class={[
                "flex-none w-16 py-2 rounded-lg border text-center transition",
                if(@date == date,
                  do: "border-paprika bg-paprika/10 text-paprika",
                  else:
                    "border-ink-panel2 text-parchment-dim hover:border-paprika/50 hover:text-parchment"
                )
              ]}
            >
              <span class="block text-xs uppercase tracking-wide">
                {MehungryWeb.DateFmt.strftime(date, "%a")}
              </span>
              <span class="block text-sm font-semibold">
                {MehungryWeb.DateFmt.strftime(date, "%-d")}
              </span>
              <span class="block text-xs text-parchment-dim">
                {MehungryWeb.DateFmt.strftime(date, "%b")}
              </span>
            </button>
          </div>

          <div :if={@date}>
            <p class="text-[11px] font-semibold text-parchment-dim uppercase tracking-wide mb-2">
              {gettext("Choose a new time")}
            </p>
            <p class="text-xs text-parchment-dim mb-2" data-role="move-zone-note">
              {zone_note(@view_tz, @tz, slots_for(@slots_by_date, @date))}
            </p>
            <div class="flex flex-wrap gap-2 mb-5 max-h-40 overflow-y-auto m3-scrollbar">
              <button
                :for={slot <- slots_for(@slots_by_date, @date)}
                type="button"
                phx-click="select_move_slot"
                phx-value-at={NaiveDateTime.to_iso8601(slot)}
                phx-target={@myself}
                class={[
                  "px-3 py-1.5 rounded-md border text-sm transition",
                  if(@slot == slot,
                    do: "border-paprika bg-paprika text-ink font-medium",
                    else: "border-paprika/40 text-paprika hover:bg-paprika/10"
                  )
                ]}
              >
                {local_time(slot, @view_tz)}
              </button>
            </div>
          </div>

          <div :if={@slot} class="border-t border-ink-panel2 pt-4">
            <p class="text-sm text-parchment mb-2" data-role="move-summary">
              {MehungryWeb.AppointmentBookingComponent.when_label(@slot, @tz, @view_tz)}
            </p>
            <p class="text-xs text-parchment-dim mb-1 leading-relaxed" data-role="move-warning">
              {move_warning(@appointment, @instant?)}
            </p>
            <p class="text-xs text-parchment-dim mb-4">
              {ngettext(
                "You can move this appointment %{n} more time.",
                "You can move this appointment %{n} more times.",
                @moves_left,
                n: @moves_left
              )}
            </p>
            <button
              type="button"
              phx-click="confirm_move"
              phx-value-id={@appointment.id}
              phx-target={@myself}
              phx-disable-with={gettext("Move appointment")}
              data-role="confirm-move"
              class="w-full px-4 py-2 rounded-lg bg-paprika text-ink font-semibold text-sm hover:opacity-90 transition"
            >
              {gettext("Move appointment")}
            </button>
          </div>
        </div>
      </.modal>
    </div>
    """
  end

  # A confirmed appointment stays confirmed only for a client who may book
  # instantly — then there is nothing to warn about.
  defp move_warning(%{status: "accepted"}, true), do: nil

  defp move_warning(%{status: "accepted"}, _instant?),
    do:
      gettext(
        "Your current time is released as soon as you move. Your nutritionist has to accept the new time, and can decline it."
      )

  defp move_warning(_appointment, _instant?),
    do: gettext("Your nutritionist still has to accept the new time.")

  defp zone_note(_view_tz, _tz, []), do: nil

  defp zone_note(view_tz, tz, [slot | _]) do
    abbr = Mehungry.Time.to_local_dt(slot, view_tz).zone_abbr

    if view_tz == tz,
      do: gettext("Times are the practice's local time (%{zone}).", zone: abbr),
      else: gettext("Times are on your clock (%{zone}).", zone: abbr)
  end

  defp local_time(slot, tz) do
    slot |> Mehungry.Time.to_local_dt(tz) |> MehungryWeb.DateFmt.strftime("%H:%M")
  end

  defp slots_for(slots_by_date, date) do
    case List.keyfind(slots_by_date, date, 0) do
      {_date, slots} -> slots
      nil -> []
    end
  end

  # ── Update ─────────────────────────────────────────────────────────────────────

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> assign(:open?, false)
     |> assign(:slots_by_date, [])
     |> assign(:date, nil)
     |> assign(:slot, nil)
     |> assign(:error, nil)
     |> assign(:tz, nil)
     |> assign(:view_tz, nil)
     |> assign(:instant?, false)}
  end

  @impl true
  def update(assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign(:moves_left, Professionals.client_reschedules_left(assigns.appointment))}
  end

  @impl true
  def handle_event("open_move", _params, socket) do
    {:noreply,
     socket
     |> assign(open?: true, date: nil, slot: nil, error: nil)
     |> load_slots()}
  end

  def handle_event("close_move", _params, socket) do
    {:noreply, assign(socket, open?: false, error: nil)}
  end

  def handle_event("select_move_date", %{"date" => iso}, socket) do
    case Date.from_iso8601(iso) do
      {:ok, date} -> {:noreply, assign(socket, date: date, slot: nil, error: nil)}
      _ -> {:noreply, socket}
    end
  end

  def handle_event("select_move_slot", %{"at" => iso}, socket) do
    with {:ok, slot} <- NaiveDateTime.from_iso8601(iso),
         true <- slot in slots_for(socket.assigns.slots_by_date, socket.assigns.date) do
      {:noreply, assign(socket, slot: slot, error: nil)}
    else
      _ -> {:noreply, socket}
    end
  end

  # The id sent by the browser must be this component's own appointment, and
  # the appointment is fetched again through the signed-in client.
  def handle_event("confirm_move", params, socket) do
    %{appointment: appointment, current_user: user, slot: slot} = socket.assigns

    with true <- param_id(params["id"]) == appointment.id,
         %NaiveDateTime{} <- slot,
         %{} = fresh <- Professionals.get_appointment_for_client(user.id, appointment.id),
         {:ok, moved} <- Professionals.reschedule_appointment_by_client(fresh, user.id, slot) do
      send(self(), {:appointment_rescheduled, moved})
      {:noreply, assign(socket, open?: false, error: nil)}
    else
      {:error, :slot_unavailable} ->
        {:noreply,
         socket
         |> assign(slot: nil, error: error_message(:slot_unavailable))
         |> load_slots()}

      {:error, reason} ->
        {:noreply, assign(socket, :error, error_message(reason))}

      _ ->
        {:noreply, assign(socket, :error, error_message(:other))}
    end
  end

  defp param_id(value) when is_binary(value) do
    case Integer.parse(value) do
      {id, ""} -> id
      _ -> nil
    end
  end

  defp param_id(value) when is_integer(value), do: value
  defp param_id(_value), do: nil

  # Slots are UTC; days are grouped and times shown on the client's own clock
  # (the browser's zone), or the practice's when that is unknown.
  defp load_slots(socket) do
    appointment = socket.assigns.appointment
    profile = Professionals.get_professional_profile(appointment.professional_id)
    tz = Mehungry.Time.tz(profile)
    viewer_tz = socket.assigns[:viewer_tz]
    view_tz = if Mehungry.Time.valid_zone?(viewer_tz), do: viewer_tz, else: tz
    today = Mehungry.Time.local_today(tz)

    slots_by_date =
      appointment
      |> Professionals.client_reschedule_slots(today, Date.add(today, @window_days))
      |> Enum.group_by(&(&1 |> Mehungry.Time.to_local(view_tz) |> NaiveDateTime.to_date()))
      |> Enum.sort_by(fn {date, _} -> date end, Date)

    socket
    |> assign(:tz, tz)
    |> assign(:view_tz, view_tz)
    |> assign(:slots_by_date, slots_by_date)
    |> assign(:instant?, Professionals.client_move_stays_confirmed?(appointment))
  end

  defp error_message(:slot_unavailable),
    do: gettext("That time was just taken. Please pick another.")

  defp error_message(:too_late),
    do: gettext("An appointment can be moved up to 24 hours before it starts.")

  defp error_message(:reschedule_limit_reached),
    do: gettext("You have already moved this appointment twice.")

  defp error_message(:card_payment),
    do:
      gettext(
        "This appointment has an online payment — ask your nutritionist to change the time."
      )

  defp error_message(_reason), do: gettext("Could not move the appointment.")
end
