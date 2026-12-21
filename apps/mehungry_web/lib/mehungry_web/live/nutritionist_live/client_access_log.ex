defmodule MehungryWeb.NutritionistLive.ClientAccessLog do
  @moduledoc """
  The access log of a client's file (outside review D-8): when the file or one
  of its printable pages was opened, when it was changed or exported, and by
  which account (`Mehungry.Professionals.AccessLog`). Read-only, no links.

  A LiveView using it:

    * assigns `:access_log` nil in mount (the panel starts collapsed) and the
      client's user id as `:client_id`;
    * renders `<.access_log access_log={@access_log}
      current_user_id={@current_user.id} tz={@tz} />`;
    * routes `"access_log_" <> _` events to `handle_event/3`, which returns the socket.

  The log is read only when "Show access log" is pressed. "Load older"
  continues from the place kept on the server; the browser sends no id.
  """
  use MehungryWeb, :html

  alias Mehungry.Professionals
  alias MehungryWeb.{DateFmt, LocalTime}

  @doc "Loads page one of the file's access log into `:access_log`."
  def assign_access_log(socket) do
    %{current_user: %{id: professional_id}, client_id: client_id} = socket.assigns

    Phoenix.Component.assign(
      socket,
      :access_log,
      Professionals.client_access_log(professional_id, client_id)
    )
  end

  # ── Events ───────────────────────────────────────────────────────────────────

  def handle_event("access_log_show", _params, socket), do: assign_access_log(socket)

  def handle_event("access_log_more", _params, %{assigns: %{access_log: %{more?: true}}} = socket) do
    %{current_user: %{id: professional_id}, client_id: client_id, access_log: log} =
      socket.assigns

    page = Professionals.client_access_log(professional_id, client_id, cursor: log.next_cursor)

    Phoenix.Component.assign(socket, :access_log, %{page | entries: log.entries ++ page.entries})
  end

  def handle_event(_event, _params, socket), do: socket

  # ── View ─────────────────────────────────────────────────────────────────────

  attr(:access_log, :any,
    default: nil,
    doc: "`Professionals.client_access_log/3`, or nil while collapsed"
  )

  attr(:current_user_id, :any, required: true)
  attr(:tz, :string, default: nil)
  attr(:class, :string, default: nil)

  def access_log(assigns) do
    ~H"""
    <.panel_card id="client-access-log" class={@class}>
      <h2 class="text-base font-semibold text-parchment">{gettext("Access log")}</h2>
      <p class="mt-1 text-xs text-parchment-dim">
        {gettext("Who opened or changed this file, newest first. Kept for 24 months.")}
      </p>

      <.action
        :if={is_nil(@access_log)}
        id="access-log-show"
        variant={:ghost}
        size={:sm}
        phx-click="access_log_show"
        class="mt-3"
      >
        {gettext("Show access log")}
      </.action>

      <p
        :if={@access_log && @access_log.entries == []}
        id="access-log-empty"
        class="mt-3 text-sm text-parchment-dim"
      >
        {gettext("Nothing logged yet.")}
      </p>

      <ol
        :if={@access_log && @access_log.entries != []}
        id="access-log-entries"
        class="mt-3 divide-y divide-ink-panel2"
      >
        <li
          :for={event <- @access_log.entries}
          id={"access-log-#{event.id}"}
          data-action={event.action}
          class="flex min-h-[44px] flex-col gap-0.5 py-2.5 sm:flex-row sm:items-start sm:gap-3"
        >
          <span class="min-w-0 flex-1">
            <span class="block break-words text-sm font-medium text-parchment">
              {action_label(event)}
            </span>
            <span class="block text-xs text-parchment-dim">{actor_label(event, @current_user_id)}</span>
          </span>
          <span class="shrink-0 whitespace-nowrap text-xs tabular-nums text-parchment-dim sm:pt-0.5">
            {LocalTime.strftime(event.inserted_at, @tz, "%b %d, %Y · %H:%M")}
          </span>
        </li>
      </ol>

      <.action
        :if={@access_log && @access_log.more?}
        id="access-log-more"
        variant={:ghost}
        size={:sm}
        phx-click="access_log_more"
        class="mt-3"
      >
        {gettext("Load older")}
      </.action>
    </.panel_card>
    """
  end

  # ── What a row says ──────────────────────────────────────────────────────────

  defp actor_label(%{actor_id: nil}, _current_user_id), do: gettext("Deleted account")
  defp actor_label(%{actor_id: id}, id), do: gettext("You")
  defp actor_label(%{actor_role: "client"}, _current_user_id), do: gettext("The client")
  defp actor_label(_event, _current_user_id), do: gettext("Someone else")

  defp action_label(%{action: "visit_added"} = event),
    do: with_date(gettext("Added a visit"), event, "on")

  defp action_label(%{action: "visit_edited"} = event),
    do: with_date(gettext("Edited a visit"), event, "on")

  defp action_label(%{action: "visit_deleted"} = event),
    do: with_date(gettext("Deleted a visit"), event, "on")

  defp action_label(%{action: "attachment_added"} = event),
    do: with_date(gettext("Added a document"), event, "on")

  defp action_label(%{action: "attachment_deleted"} = event),
    do: with_date(gettext("Deleted a document"), event, "on")

  defp action_label(%{action: "lab_values_added"} = event),
    do: with_date(gettext("Added lab values"), event, "on")

  defp action_label(%{action: "lab_value_deleted"} = event),
    do: with_date(gettext("Deleted a lab value"), event, "on")

  defp action_label(%{action: "plan_approved"} = event) do
    case detail_date(event, "week") do
      nil -> gettext("Approved a plan")
      date -> gettext("Approved a plan for the week of %{date}", date: date)
    end
  end

  defp action_label(%{action: "plan_sent"} = event) do
    case detail_date(event, "week") do
      nil -> gettext("Sent a week")
      date -> gettext("Sent the week of %{date}", date: date)
    end
  end

  defp action_label(%{action: action}), do: plain_label(action)

  defp plain_label("opened"), do: gettext("Opened the file")
  defp plain_label("opened_record"), do: gettext("Opened the printable record")
  defp plain_label("opened_progress_report"), do: gettext("Opened the progress report")
  defp plain_label("opened_plan_print"), do: gettext("Opened the printable plan")

  defp plain_label("viewed_shared_photos"),
    do: gettext("Viewed the progress photos the client shared")

  defp plain_label("attachment_opened"), do: gettext("Opened a document")
  defp plain_label("file_created"), do: gettext("File created")
  defp plain_label("details_edited"), do: gettext("Edited the client's details")
  defp plain_label("intake_added"), do: gettext("Added an assessment")
  defp plain_label("intake_edited"), do: gettext("Edited the assessment")
  defp plain_label("conditions_changed"), do: gettext("Changed the conditions")
  defp plain_label("allergies_changed"), do: gettext("Changed the allergies")
  defp plain_label("diet_settings_changed"), do: gettext("Changed the diet settings")
  defp plain_label("food_notes_changed"), do: gettext("Changed the food notes")
  defp plain_label("questionnaire_changed"), do: gettext("Changed the questionnaire answers")
  defp plain_label("csv_imported"), do: gettext("Imported from a CSV file")
  defp plain_label("file_deleted"), do: gettext("File deleted")
  defp plain_label("exported_visits"), do: gettext("Exported the visits (CSV)")
  defp plain_label("exported_labs"), do: gettext("Exported the lab values (CSV)")

  defp plain_label("exported_client_list"),
    do: gettext("Included in the client list export (CSV)")

  defp plain_label("client_downloaded_copy"), do: gettext("Downloaded a copy of the file")
  # A kind written by a newer release (rolling deploy): shown as it is stored.
  defp plain_label(other), do: other

  defp with_date(text, event, key) do
    case detail_date(event, key) do
      nil -> text
      date -> "#{text} · #{date}"
    end
  end

  defp detail_date(%{details: %{} = details}, key) do
    with iso when is_binary(iso) <- details[key],
         {:ok, date} <- Date.from_iso8601(iso) do
      DateFmt.short(date)
    else
      _ -> nil
    end
  end

  defp detail_date(_event, _key), do: nil
end
