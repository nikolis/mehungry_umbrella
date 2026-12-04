defmodule MehungryWeb.NutritionistLive.PlanDraftReview do
  @moduledoc """
  The review step for a nutritionist's AI meal-plan draft, shared by the client
  file (Planning tab) and the client calendar.

  A finished draft waits in `Mehungry.Professionals.PlanDrafts` — the client
  sees nothing until the nutritionist approves it here. The panel lists each
  day's drafted meals; the nutritionist can remove single meals, then **Approve**
  (writes it to the client's calendar) or **Discard**.

  A LiveView using it:

    * calls `assign_draft/1` on mount and when a draft finishes (`{:done, _}`);
    * renders `<.review draft={@plan_draft} preview={@plan_draft_preview} />`;
    * routes the `"draft_remove_entry"`, `"draft_approve"` and `"draft_discard"`
      events to `handle_event/3`, which returns `{socket, outcome}` —
      `:approved` tells the page its calendar changed.
  """
  use MehungryWeb, :html

  alias Mehungry.Professionals.PlanDrafts
  alias MehungryWeb.CalendarLive.Calendar.Locale
  alias MehungryWeb.MealTypeLabels

  @events ~w(draft_remove_entry draft_approve draft_discard)

  @doc "The events `handle_event/3` handles."
  def events, do: @events

  @doc "Loads the client's pending draft (or nil) into `:plan_draft` + `:plan_draft_preview`."
  def assign_draft(socket) do
    draft = PlanDrafts.get_pending(socket.assigns.current_user.id, socket.assigns.client_id)
    put_draft(socket, draft)
  end

  defp put_draft(socket, nil),
    do: Phoenix.Component.assign(socket, plan_draft: nil, plan_draft_preview: [])

  defp put_draft(socket, draft),
    do:
      Phoenix.Component.assign(socket,
        plan_draft: draft,
        plan_draft_preview: PlanDrafts.preview(draft)
      )

  @doc """
  Handles a review event. Returns `{socket, :approved | :changed | :noop}`.
  The draft is always re-read by id for the signed-in nutritionist, so a stale
  page or a forged id can't act on someone else's draft.
  """
  def handle_event(event, %{"id" => id} = params, socket) when event in @events do
    pro_id = socket.assigns.current_user.id

    case parse_int(id) && PlanDrafts.get_pending_for(pro_id, parse_int(id)) do
      nil ->
        {socket
         |> assign_draft()
         |> Phoenix.LiveView.put_flash(
           :error,
           gettext("This draft is no longer awaiting review.")
         ), :changed}

      draft ->
        act(event, draft, params, socket)
    end
  end

  def handle_event(_event, _params, socket), do: {socket, :noop}

  defp act("draft_remove_entry", draft, %{"index" => index}, socket) do
    case parse_int(index) && PlanDrafts.remove_entry(draft, parse_int(index)) do
      {:ok, %{entries: []} = draft} ->
        {:ok, _} = PlanDrafts.discard(draft)

        {socket
         |> put_draft(nil)
         |> Phoenix.LiveView.put_flash(:info, gettext("Draft discarded — it had no meals left.")),
         :changed}

      {:ok, draft} ->
        {put_draft(socket, draft), :changed}

      _ ->
        {socket, :noop}
    end
  end

  defp act("draft_approve", draft, _params, socket) do
    case PlanDrafts.approve(draft) do
      {:ok, approved} ->
        {socket
         |> put_draft(nil)
         |> Phoenix.LiveView.put_flash(
           :info,
           ngettext(
             "Approved — 1 meal added to the client's calendar.",
             "Approved — %{count} meals added to the client's calendar.",
             approved.meals_created
           )
         ), :approved}

      {:error, reason} ->
        {socket
         |> assign_draft()
         |> Phoenix.LiveView.put_flash(:error, approve_error(reason)), :changed}
    end
  end

  defp act("draft_discard", draft, _params, socket) do
    {:ok, _} = PlanDrafts.discard(draft)

    {socket
     |> put_draft(nil)
     |> Phoenix.LiveView.put_flash(
       :info,
       gettext("Draft discarded. The client's calendar is unchanged.")
     ), :changed}
  end

  defp act(_event, _draft, _params, socket), do: {socket, :noop}

  defp approve_error(:week_in_past),
    do:
      gettext(
        "That week is over, so the draft can no longer be added. Discard it and draft a new week."
      )

  defp approve_error(:no_meals_created),
    do:
      gettext(
        "Nothing was added: every drafted meal falls on a past day or a slot the client already has filled."
      )

  defp approve_error(:not_assigned), do: gettext("This person is no longer your client.")
  defp approve_error(:not_pending), do: gettext("This draft is no longer awaiting review.")
  defp approve_error(_), do: gettext("Could not add the draft to the calendar. Please try again.")

  defp parse_int(v) when is_integer(v), do: v

  defp parse_int(v) when is_binary(v) do
    case Integer.parse(v) do
      {n, ""} -> n
      _ -> nil
    end
  end

  defp parse_int(_), do: nil

  # ── View ─────────────────────────────────────────────────────────────────────

  attr :draft, :any, required: true
  attr :preview, :list, default: []
  attr :client_name, :string, default: nil
  attr :class, :string, default: nil
  # The client file already has one :primary action (View Plan) per the
  # one-primary-per-screen rule; it passes :secondary.
  attr :approve_variant, :atom, default: :primary

  def review(assigns) do
    assigns = assign(assigns, :locale, Gettext.get_locale(MehungryWeb.Gettext))

    ~H"""
    <section
      id="plan-draft-review"
      class={["rounded-xl border border-paprika/40 bg-paprika/5 p-4", @class]}
      aria-labelledby="plan-draft-title"
    >
      <div class="flex flex-wrap items-start justify-between gap-3 mb-3">
        <div>
          <p class="text-paprika text-[11px] font-semibold uppercase tracking-wider">
            {gettext("Draft · not visible to the client")}
          </p>
          <h3 id="plan-draft-title" class="font-display text-parchment text-base font-semibold mt-0.5">
            <%= if @client_name do %>
              {gettext("Review the AI draft for %{name}", name: @client_name)}
            <% else %>
              {gettext("Review the AI draft")}
            <% end %>
          </h3>
          <p class="text-parchment-dim text-xs mt-1">
            {gettext("Week of %{date}", date: Calendar.strftime(@draft.start_date, "%d/%m/%Y"))} ·
            <%= if @draft.mode == "replace_week" do %>
              {gettext("approving replaces the client's meals from today to the end of that week")}
            <% else %>
              {gettext("approving fills only empty meal slots; existing meals stay")}
            <% end %>
          </p>
        </div>
      </div>

      <div :if={@draft.summary} class="text-parchment-dim text-xs mb-3 space-y-0.5">
        <p :for={line <- String.split(String.trim(@draft.summary), "\n")} class="min-h-[0.5rem]">
          {line}
        </p>
      </div>

      <ol class="space-y-3">
        <li :for={day <- @preview} class="rounded-lg bg-ink-panel border border-ink-panel2 p-3">
          <p class="text-parchment text-sm font-medium mb-1.5">
            {Locale.day_name(day.date, @locale)}
            <span class="text-parchment-dim font-normal">
              {Calendar.strftime(day.date, "%d/%m")}
            </span>
          </p>
          <ul class="divide-y divide-ink-panel2">
            <li :for={meal <- day.meals} class="flex items-start gap-3 py-1.5">
              <span class="w-28 shrink-0 text-parchment-dim text-xs pt-0.5">
                {MealTypeLabels.label(meal.meal_type)}
              </span>
              <span class="flex-1 text-parchment text-sm">{Enum.join(meal.items, " + ")}</span>
              <button
                type="button"
                phx-click="draft_remove_entry"
                phx-value-id={@draft.id}
                phx-value-index={meal.index}
                class="shrink-0 text-parchment-dim hover:text-paprika text-xs"
                aria-label={
                  gettext("Remove %{meal} on %{day} from the draft",
                    meal: MealTypeLabels.label(meal.meal_type),
                    day: Locale.day_name(day.date, @locale)
                  )
                }
              >
                <.icon name="hero-x-mark" class="w-4 h-4" />
              </button>
            </li>
          </ul>
        </li>
      </ol>

      <p class="mt-4 text-xs text-parchment-dim">
        {gettext(
          "Check allergens before you approve. The draft leaves out the foods on the client's avoid list by name; it does not check every ingredient of a recipe or other names for the same food."
        )}
      </p>

      <div class="mt-4 flex flex-wrap items-center gap-2">
        <.action
          variant={@approve_variant}
          size={:sm}
          phx-click="draft_approve"
          phx-value-id={@draft.id}
          phx-disable-with={gettext("Adding…")}
        >
          {gettext("Approve and add to calendar")}
        </.action>
        <.action
          variant={:ghost}
          size={:sm}
          phx-click="draft_discard"
          phx-value-id={@draft.id}
          data-confirm={gettext("Discard this draft? The client's calendar stays as it is.")}
        >
          {gettext("Discard")}
        </.action>
        <p class="text-parchment-dim text-xs">
          {gettext("After approving you can still change any meal on the calendar.")}
        </p>
      </div>
    </section>
    """
  end
end
