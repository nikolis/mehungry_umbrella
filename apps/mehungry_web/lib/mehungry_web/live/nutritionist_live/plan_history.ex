defmodule MehungryWeb.NutritionistLive.PlanHistory do
  @moduledoc """
  The plan history on the client's file (Plan tab, outside review D-5): the
  weeks the nutritionist sent to this client, each kept as it stood when sent
  (`Mehungry.Professionals.SentPlans`). A week can be opened to read, and
  reopened as a draft for another week — the draft then goes through the normal
  review before it reaches the client.

  A LiveView using it:

    * calls `assign_history/1` when the Plan tab opens and after a draft is approved;
    * renders `<.history plans={@plan_history} open={@plan_history_open}
      limit={@plan_history_limit} draft={@plan_draft} tz={@tz} />`;
    * routes `events/0` to `handle_event/3`, which returns the socket.

  Every event reads the sent week again for the signed-in nutritionist **and**
  this client, so a forged id opens nothing.
  """
  use MehungryWeb, :html

  alias Mehungry.Professionals.SentPlans
  alias MehungryWeb.CalendarLive.Calendar.Locale
  alias MehungryWeb.MealTypeLabels
  alias MehungryWeb.NutritionistLive.PlanDraftReview

  @events ~w(plan_history_open plan_history_close plan_history_more plan_history_reopen)
  @page 20
  # A week can be reopened for this week or one of the next five.
  @weeks_ahead 5

  @doc "The events `handle_event/3` handles."
  def events, do: @events

  @doc "Loads the client's sent weeks into `:plan_history` (newest first)."
  def assign_history(socket) do
    limit = socket.assigns[:plan_history_limit] || @page

    socket
    |> Phoenix.Component.assign(:plan_history_limit, limit)
    |> Phoenix.Component.assign(
      :plan_history,
      SentPlans.list(socket.assigns.current_user.id, socket.assigns.client_id, limit)
    )
    |> Phoenix.Component.assign_new(:plan_history_open, fn -> nil end)
  end

  # ── Events ───────────────────────────────────────────────────────────────────

  def handle_event("plan_history_close", _params, socket),
    do: Phoenix.Component.assign(socket, :plan_history_open, nil)

  def handle_event("plan_history_more", _params, socket) do
    socket
    |> Phoenix.Component.assign(:plan_history_limit, socket.assigns.plan_history_limit + @page)
    |> assign_history()
  end

  def handle_event("plan_history_open", %{"id" => id}, socket) do
    case sent_plan(socket, id) do
      nil ->
        not_found(socket)

      sent ->
        Phoenix.Component.assign(socket, :plan_history_open, %{
          sent: sent,
          days: SentPlans.days(sent, PlanDraftReview.draft_opts())
        })
    end
  end

  def handle_event("plan_history_reopen", %{"sent_id" => id} = params, socket) do
    %{current_user: %{id: professional_id}, client_id: client_id} = socket.assigns

    with id when is_integer(id) <- parse_int(id) || :not_found,
         {:ok, monday} <- Date.from_iso8601(to_string(params["week"])),
         {:ok, _draft, left_out} <-
           SentPlans.reopen(professional_id, client_id, id, monday, to_string(params["mode"])) do
      socket
      |> Phoenix.LiveView.put_flash(:info, reopened_text(left_out))
      |> Phoenix.LiveView.push_navigate(
        to: ~p"/nutritionist/clients/#{client_id}/plan/#{Date.to_iso8601(monday)}"
      )
    else
      :not_found -> not_found(socket)
      {:error, :not_found} -> not_found(socket)
      {:error, reason} -> Phoenix.LiveView.put_flash(socket, :error, error_text(reason))
    end
  end

  def handle_event(_event, _params, socket), do: socket

  defp sent_plan(socket, id) do
    case parse_int(id) do
      nil -> nil
      id -> SentPlans.get(socket.assigns.current_user.id, socket.assigns.client_id, id)
    end
  end

  defp not_found(socket) do
    socket
    |> Phoenix.Component.assign(:plan_history_open, nil)
    |> assign_history()
    |> Phoenix.LiveView.put_flash(:error, gettext("This sent week was not found."))
  end

  defp reopened_text(%{dropped: dropped, past: past, from: from}) do
    [
      gettext("Draft made from the week of %{date}. Review it, then approve.",
        date: MehungryWeb.DateFmt.strftime(from, "%-d %b %Y")
      ),
      dropped > 0 &&
        ngettext(
          "1 item could not be copied (a deleted recipe or a free-text food).",
          "%{count} items could not be copied (a deleted recipe or a free-text food).",
          dropped
        ),
      past > 0 && gettext("Days already over in the chosen week were left out.")
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(" ")
  end

  defp error_text(:not_assigned), do: gettext("This person is no longer your client.")

  defp error_text(:ai_running),
    do:
      gettext("An AI draft is being written for this client. Wait for it to finish, then reopen.")

  defp error_text(:week_in_past),
    do: gettext("That week is over. Choose this week or a later one.")

  defp error_text(:nothing_to_copy),
    do: gettext("Nothing in that week can be copied to the days left.")

  # A week or mode the form does not offer, or a draft that could not be stored.
  defp error_text(_reason), do: gettext("Something went wrong. Please try again.")

  defp parse_int(v) when is_integer(v), do: v

  defp parse_int(v) when is_binary(v) do
    case Integer.parse(v) do
      {n, ""} -> n
      _ -> nil
    end
  end

  defp parse_int(_), do: nil

  # ── View ─────────────────────────────────────────────────────────────────────

  attr(:plans, :list, default: [], doc: "`SentPlans.list/3`")
  attr(:open, :any, default: nil, doc: "the week being read: `%{sent, days}`, or nil")
  attr(:limit, :integer, default: 20)
  attr(:draft, :any, default: nil, doc: "the client's pending draft, if any")
  attr(:tz, :string, default: nil)

  def history(assigns) do
    assigns =
      assigns
      |> assign(:locale, Gettext.get_locale(MehungryWeb.Gettext))
      |> assign(:weeks, reopen_weeks(assigns.tz))
      |> assign(:open_id, assigns.open && assigns.open.sent.id)

    ~H"""
    <.panel_card id="plan-history" class="mt-6 scroll-mt-20">
      <h2 class="text-base font-semibold text-parchment">
        {gettext("Weeks sent to the client")}
      </h2>
      <p class="mt-1 mb-4 text-xs text-parchment-dim">
        {gettext(
          "This list starts in December 2026, when the history was added. Weeks sent before that are not listed. It shows the meals you planned, not what the client logged."
        )}
      </p>

      <p :if={@plans == []} id="plan-history-empty" class="text-sm text-parchment-dim">
        {gettext("No week has been sent yet.")}
      </p>

      <ul :if={@plans != []} class="divide-y divide-line">
        <li :for={plan <- @plans} id={"plan-history-#{plan.id}"} class="py-2">
          <div class="flex flex-wrap items-center justify-between gap-x-3 gap-y-1">
            <p class="min-w-0 text-sm text-parchment tabular-nums">
              <span class="font-medium">
                {gettext("Week %{from} – %{to}",
                  from: MehungryWeb.DateFmt.strftime(plan.start_date, "%-d %b"),
                  to: MehungryWeb.DateFmt.strftime(Date.add(plan.start_date, 6), "%-d %b %Y")
                )}
              </span>
              <span class="text-parchment-dim">
                · {gettext("sent %{date}",
                  date: MehungryWeb.LocalTime.strftime(plan.sent_at, @tz, "%-d %b %Y, %H:%M")
                )} · {ngettext("1 meal", "%{count} meals", plan.meals_count)} · {source_text(
                  plan.source
                )}
              </span>
            </p>
            <%= if @open_id == plan.id do %>
              <.action
                id={"plan-history-close-#{plan.id}"}
                variant={:ghost}
                size={:sm}
                phx-click="plan_history_close"
                aria-expanded="true"
              >
                {gettext("Close")}
              </.action>
            <% else %>
              <.action
                id={"plan-history-view-#{plan.id}"}
                variant={:secondary}
                size={:sm}
                phx-click="plan_history_open"
                phx-value-id={plan.id}
                aria-expanded="false"
              >
                {gettext("View")}
              </.action>
            <% end %>
          </div>

          <.sent_week
            :if={@open_id == plan.id}
            open={@open}
            weeks={@weeks}
            draft={@draft}
            locale={@locale}
          />
        </li>
      </ul>

      <.action
        :if={length(@plans) >= @limit}
        id="plan-history-more"
        variant={:ghost}
        size={:sm}
        phx-click="plan_history_more"
        class="mt-2"
      >
        {gettext("Show older")}
      </.action>
    </.panel_card>
    """
  end

  attr(:open, :map, required: true)
  attr(:weeks, :list, required: true)
  attr(:draft, :any, default: nil)
  attr(:locale, :string, required: true)

  # One sent week, read-only: no links and no buttons on its meals.
  defp sent_week(assigns) do
    ~H"""
    <div id="plan-history-week" class="mt-3 rounded-lg border border-line bg-ink p-3">
      <p class="mb-2 text-xs text-parchment-dim">
        {gettext("As it stood when sent. Later changes on the calendar are not shown.")}
      </p>
      <ol class="space-y-3">
        <li :for={day <- @open.days}>
          <p class="text-sm font-medium text-parchment">
            {Locale.day_name(day.date, @locale)}
            <span class="font-normal text-parchment-dim">
              {MehungryWeb.DateFmt.strftime(day.date, "%d/%m")}
            </span>
          </p>
          <ul class="divide-y divide-ink-panel2">
            <li :for={meal <- day.meals} class="flex items-start gap-3 py-1.5">
              <span class="w-28 shrink-0 pt-0.5 text-xs text-parchment-dim">
                {meal_label(meal)}
              </span>
              <span class="min-w-0 flex-1 break-words text-sm text-parchment">
                {Enum.join(meal.items, " + ")}
              </span>
            </li>
          </ul>
        </li>
      </ol>

      <form
        id="plan-history-reopen"
        phx-submit="plan_history_reopen"
        class="mt-3 flex flex-col gap-2 border-t border-line pt-3 sm:flex-row sm:flex-wrap sm:items-end"
      >
        <input type="hidden" name="sent_id" value={@open.sent.id} />
        <label class="block text-xs text-parchment-dim">
          {gettext("Reopen for the week of")}
          <select
            name="week"
            class="mt-1 block w-full rounded-lg border border-line bg-ink-panel px-2 py-1.5 text-sm text-parchment sm:w-auto"
          >
            <option :for={monday <- @weeks} value={Date.to_iso8601(monday)}>
              {MehungryWeb.DateFmt.strftime(monday, "%-d %b")} – {MehungryWeb.DateFmt.strftime(
                Date.add(monday, 6),
                "%-d %b"
              )}
            </option>
          </select>
        </label>
        <label class="block text-xs text-parchment-dim">
          <span class="sr-only">{gettext("Existing meals")}</span>
          <select
            name="mode"
            class="mt-1 block w-full rounded-lg border border-line bg-ink-panel px-2 py-1.5 text-sm text-parchment sm:w-auto"
          >
            <option value="fill_gaps">{gettext("Fill only empty slots")}</option>
            <option value="replace_week">{gettext("Replace the week from today")}</option>
          </select>
        </label>
        <.action
          id="plan-history-reopen-submit"
          type="submit"
          variant={:secondary}
          size={:sm}
          data-confirm={
            @draft && gettext("A draft is already waiting for review. Reopening discards it.")
          }
        >
          {gettext("Reopen as a draft")}
        </.action>
      </form>
    </div>
    """
  end

  # A meal that sat outside the meal slots keeps the title it had.
  defp meal_label(%{meal_type: nil, title: title}) when is_binary(title) and title != "",
    do: title

  defp meal_label(%{meal_type: meal_type}), do: MealTypeLabels.label(meal_type)

  defp source_text("draft"), do: gettext("approved draft")
  defp source_text(_calendar), do: gettext("sent from the plan")

  # This week's Monday (workspace time) and the next five.
  defp reopen_weeks(tz) do
    monday = Date.beginning_of_week(MehungryWeb.LocalTime.today(tz))
    for week <- 0..@weeks_ahead, do: Date.add(monday, week * 7)
  end
end
