defmodule MehungryWeb.NutritionistLive.AiDraftStatus do
  @moduledoc """
  Where a client's AI draft run stands, shown the same way on the Plan, the
  client file's Planning tab and Today (worklist 7-D): "Drafting…" while it
  runs, and — when it failed — why, in the workspace language, with what to do
  next. Read from `NutritionistAgentWorker.status/3` (the job table), so a run
  that ended while the page was closed is still reported.

  The failure names the client's limits the draft had to respect (allergies,
  intolerances, dietary phase) in words, not the planner's internal word stems.
  """
  use MehungryWeb, :html

  alias Mehungry.ObanWorkers.NutritionistAgentWorker
  alias Mehungry.Professionals.ClientMealContext

  @doc """
  The status to show for this client: nil, `%{state: :running}` or
  `%{state: :failed, reason, message, limits}`.
  """
  def load(professional_id, client_id) do
    case NutritionistAgentWorker.status(professional_id, client_id) do
      :running ->
        %{state: :running}

      {:failed, reason, _at} ->
        reason
        |> failed(professional_id, client_id)
        # The week it was for (10-D): shown on that week only.
        |> Map.put(:week, NutritionistAgentWorker.latest_week(professional_id, client_id))

      _ ->
        nil
    end
  end

  @doc """
  Whether to show `status` on the week starting `monday` (10-D): a run in
  progress everywhere, a failure only on its own week (or when its week isn't
  known).
  """
  def for_week?(nil, _monday), do: false
  def for_week?(%{state: :failed, week: %Date{} = week}, %Date{} = monday), do: week == monday
  def for_week?(_status, _monday), do: true

  @doc "A failure just reported (before the job row says why): a generic one."
  def failed_now, do: %{state: :failed, reason: :unknown, message: message(:unknown), limits: nil}

  @doc "A failed status for `reason`, with the client's limits when they matter."
  def failed(reason, professional_id, client_id) do
    %{
      state: :failed,
      reason: reason,
      message: message(reason),
      limits:
        if(reason in [:no_plan_submitted, :max_iterations_reached],
          do: limits(professional_id, client_id)
        )
    }
  end

  @doc "Why the draft failed and what to do, in the workspace language."
  def message(reason) when reason in [:no_plan_submitted, :max_iterations_reached],
    do:
      gettext(
        "The AI couldn't put together a full week from the dishes that fit this client's limits. Add dishes that fit, loosen a limit, or give a shorter brief, then try again."
      )

  def message(:no_meals_created),
    do:
      gettext(
        "The draft had no meals for the days left in that week. Pick the next week and try again."
      )

  def message(:week_in_past),
    do: gettext("That week is already over. Pick the current or a future week.")

  def message(_reason),
    do:
      gettext(
        "Something went wrong while drafting. Try again in a minute; if it keeps failing, let us know."
      )

  # The limits a draft must respect, in words: allergies and intolerances, the
  # dietary phase. Nil when there are none.
  defp limits(professional_id, client_id) do
    locale = Gettext.get_locale(MehungryWeb.Gettext)

    allergies =
      professional_id
      |> ClientMealContext.enforced_allergies(client_id)
      |> case do
        %{allergens: _} = a ->
          Enum.map(a.allergens, &Mehungry.Food.Allergens.label(&1, locale)) ++
            Enum.map(
              a.intolerances,
              &gettext("%{name} intolerance", name: Mehungry.Food.Allergens.label(&1, locale))
            ) ++ Map.get(a, :unchecked, [])

        _ ->
          []
      end

    record = Mehungry.Professionals.get_client_record_by_user(professional_id, client_id)

    phase =
      record && record.dietary_phase &&
        MehungryWeb.NutritionistLive.ClientDetailComponents.dietary_phase_label(
          record.dietary_phase
        )

    # Every constraint the run had (10-D): the foods to avoid that aren't
    # allergies, and the kcal range each day had to land in, too.
    soft =
      case record && Mehungry.Professionals.ClientFoodNotes.avoid_foods(record.id, locale) do
        foods when is_list(foods) ->
          for f <- foods, f.strength == "soft", do: gettext("avoid: %{food}", food: f.label)

        _ ->
          []
      end

    band =
      case Mehungry.Professionals.client_calorie_band(professional_id, client_id) do
        %{min: min, max: max} -> [gettext("%{min}–%{max} kcal a day", min: min, max: max)]
        _ -> []
      end

    parts =
      allergies ++
        soft ++
        if(phase, do: [gettext("dietary phase: %{phase}", phase: phase)], else: []) ++ band

    if parts == [], do: nil, else: Enum.join(parts, " · ")
  end

  attr :status, :any, required: true, doc: "`load/2`, `failed_now/0` or nil"
  attr :id, :string, default: "ai-draft-status"
  attr :retry_href, :string, default: nil, doc: "where to try again (another page)"
  attr :retry_event, :string, default: nil, doc: "the event that reopens the draft form"
  attr :retry_label, :string, default: nil
  attr :dismiss_event, :string, default: nil
  attr :class, :any, default: nil

  @doc "The banner: drafting, or failed with why and what to do."
  def banner(assigns) do
    ~H"""
    <div
      :if={@status && @status.state == :running}
      id={@id}
      role="status"
      class={[
        "flex flex-wrap items-center gap-2 rounded-xl border border-ink-panel2 bg-ink-panel px-4 py-3 text-sm text-parchment",
        @class
      ]}
    >
      <.icon name="hero-arrow-path" class="w-4 h-4 animate-spin motion-reduce:animate-none" />
      <span class="font-medium">{gettext("Drafting the week with AI…")}</span>
      <span class="text-parchment-dim">
        {gettext("You can leave this page; the draft will be waiting on the Plan.")}
      </span>
    </div>
    <div
      :if={@status && @status.state == :failed}
      id={@id}
      role="alert"
      class={["rounded-xl border border-status-crit/40 bg-status-crit/10 px-4 py-3 text-sm", @class]}
    >
      <div class="flex flex-wrap items-start justify-between gap-3">
        <div class="min-w-0">
          <p class="font-semibold text-status-crit inline-flex items-center gap-1.5">
            <.icon name="hero-exclamation-triangle" class="w-4 h-4" />
            {gettext("The AI draft didn't finish")}
          </p>
          <p class="mt-1 text-parchment">{@status.message}</p>
          <p :if={@status[:limits]} class="mt-1 text-xs text-parchment-dim">
            {gettext("Limits it had to respect: %{limits}", limits: @status.limits)}
          </p>
        </div>
        <div class="flex items-center gap-2">
          <.action :if={@retry_href} variant={:secondary} size={:sm} navigate={@retry_href}>
            {@retry_label || gettext("Try again")}
          </.action>
          <button
            :if={@retry_event}
            type="button"
            phx-click={@retry_event}
            class="rounded-lg border border-line px-3 py-1.5 text-xs font-semibold text-parchment hover:bg-ink-panel2"
          >
            {@retry_label || gettext("Try again")}
          </button>
          <button
            :if={@dismiss_event}
            type="button"
            phx-click={@dismiss_event}
            class="text-xs text-parchment-dim hover:text-parchment"
            aria-label={gettext("Dismiss")}
          >
            <.icon name="hero-x-mark" class="w-4 h-4" />
          </button>
        </div>
      </div>
    </div>
    """
  end
end
