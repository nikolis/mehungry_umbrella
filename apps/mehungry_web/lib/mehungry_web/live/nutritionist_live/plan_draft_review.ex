defmodule MehungryWeb.NutritionistLive.PlanDraftReview do
  @moduledoc """
  The review step for a nutritionist's AI meal-plan draft, shared by the client
  file (Planning tab) and the client calendar.

  A finished draft waits in `Mehungry.Professionals.PlanDrafts` — the client
  sees nothing until the nutritionist approves it here. The panel lists each
  day's drafted meals with that day's calories and macros (flagged against the
  client's calorie range) and links to the recipes; the nutritionist can remove
  single meals (with one-step undo), then **Approve** (writes it to the client's
  calendar) or **Discard**.

  A LiveView using it:

    * calls `assign_draft/1` on mount and when a draft finishes (`{:done, _}`);
    * renders `<.review draft={@plan_draft} preview={@plan_draft_preview}
      nutrition={@plan_draft_nutrition} band={@plan_draft_band} check={@plan_draft_check}
      allergies={@plan_draft_allergies} allergen_hits={@plan_draft_allergen_hits}
      undo={@plan_draft_undo} />`;
    * routes the `"draft_remove_entry"`, `"draft_undo_remove"`, `"draft_approve"`
      and `"draft_discard"` events to `handle_event/3`, which returns `{socket, outcome}` —
      `:approved` tells the page its calendar changed.
  """
  use MehungryWeb, :html

  alias Mehungry.Professionals.PlanDrafts
  alias MehungryWeb.CalendarLive.Calendar.Locale
  alias MehungryWeb.MealTypeLabels

  @events ~w(draft_remove_entry draft_undo_remove draft_approve draft_discard)

  @doc "The events `handle_event/3` handles."
  def events, do: @events

  # The allergy hits that matter: on days approving still adds. The panel and
  # the approve check use the same list, so the gate's fingerprint matches.
  defp allergen_hits(draft, allergies, opts),
    do: draft |> PlanDrafts.allergen_hits(allergies, opts) |> upcoming_days()

  defp upcoming_days(days) when is_list(days),
    do: Enum.reject(days, &(Date.compare(&1.date, Date.utc_today()) == :lt))

  defp upcoming_days(by_date) when is_map(by_date),
    do: Map.reject(by_date, fn {date, _} -> Date.compare(date, Date.utc_today()) == :lt end)

  @doc """
  How a draft's dishes and foods are named on screen (7-C): in the workspace
  language, foods still waiting for verification under their AI draft. The
  preview, the marks and the approve gate's hits all use it, so their labels match.
  """
  def draft_opts,
    do: [locale: Gettext.get_locale(MehungryWeb.Gettext), leftovers: gettext("leftovers")]

  @doc "Loads the client's pending draft (or nil) into `:plan_draft` + `:plan_draft_preview`."
  def assign_draft(socket) do
    draft = PlanDrafts.get_pending(socket.assigns.current_user.id, socket.assigns.client_id)
    put_draft(socket, draft)
  end

  defp put_draft(socket, nil),
    do:
      Phoenix.Component.assign(socket,
        plan_draft: nil,
        plan_draft_preview: [],
        plan_draft_nutrition: %{},
        plan_draft_meals: %{},
        plan_draft_micros: %{},
        plan_draft_band: nil,
        plan_draft_check: [],
        plan_draft_allergies: nil,
        plan_draft_allergen_hits: [],
        plan_draft_marks: %{},
        plan_draft_undo: nil
      )

  # Each day's energy + macros and the client's calorie range ride along with
  # the preview, so the nutritionist judges the draft's numbers, not just names.
  # The per-day check (5-A) counts the meals a fill-gaps draft keeps, and gates
  # Approve when a day lands outside the range or lacks a main meal. The allergy
  # check (5-B) flags drafted dishes with one of the client's allergens.
  defp put_draft(socket, draft) do
    band =
      Mehungry.Professionals.ClientMealContext.calorie_band(
        draft.professional_id,
        draft.client_id
      )

    allergies =
      Mehungry.Professionals.ClientMealContext.enforced_allergies(
        draft.professional_id,
        draft.client_id
      )

    opts = draft_opts()
    marks = draft |> PlanDrafts.item_marks(allergies, opts) |> upcoming_days()
    meals = draft |> PlanDrafts.day_meals() |> upcoming_days()

    socket
    |> Phoenix.Component.assign(
      plan_draft: draft,
      # Days that passed while the draft waited are not shown: approving never
      # adds them (7-E — they read as drafted at a few hundred kcal).
      plan_draft_preview: draft |> PlanDrafts.preview(opts) |> upcoming_days(),
      plan_draft_nutrition: PlanDrafts.day_nutrition_from_meals(meals),
      plan_draft_meals: meals,
      # Vitamins & minerals per drafted day, when the page compares them.
      plan_draft_micros:
        case socket.assigns[:micro_ref] do
          nil -> %{}
          ref -> Mehungry.Professionals.DayMicronutrients.days(meals, ref)
        end,
      plan_draft_band: band,
      plan_draft_check: PlanDrafts.check(draft, band),
      plan_draft_allergies: allergies,
      plan_draft_allergen_hits: allergen_hits(draft, allergies, opts),
      # Every drafted item's mark, so each view of it names the allergy (7-B).
      plan_draft_marks: PlanDrafts.marks_by_item(marks)
    )
    |> Phoenix.Component.assign_new(:plan_draft_undo, fn -> nil end)
  end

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
    index = parse_int(index)
    removed = index && PlanDrafts.raw_entry(draft, index)

    case index && PlanDrafts.remove_entry(draft, index) do
      {:ok, %{entries: []} = draft} ->
        {:ok, _} = PlanDrafts.discard(draft)

        {socket
         |> put_draft(nil)
         |> Phoenix.LiveView.put_flash(:info, gettext("Draft discarded — it had no meals left.")),
         :changed}

      {:ok, draft} ->
        # Remember what was removed so one click can put it back.
        {socket
         |> put_draft(draft)
         |> Phoenix.Component.assign(:plan_draft_undo, %{index: index, entry: removed}), :changed}

      _ ->
        {socket, :noop}
    end
  end

  defp act("draft_undo_remove", draft, _params, socket) do
    case socket.assigns[:plan_draft_undo] do
      %{index: index, entry: entry} when is_map(entry) ->
        case PlanDrafts.restore_entry(draft, index, entry) do
          {:ok, draft} ->
            {socket
             |> Phoenix.Component.assign(:plan_draft_undo, nil)
             |> put_draft(draft), :changed}

          _ ->
            {socket, :noop}
        end

      _ ->
        {socket, :noop}
    end
  end

  # A draft with days outside the calorie range or missing a main meal (5-A), or
  # with a dish holding one of the client's allergens (5-B), is approved only on
  # an explicit "approve anyway" — checked again here, so a stale page can't
  # skip the gate.
  defp act("draft_approve", draft, params, socket) do
    alias Mehungry.Professionals.ClientMealContext

    band = ClientMealContext.calorie_band(draft.professional_id, draft.client_id)
    issues = draft |> PlanDrafts.check(band) |> PlanDrafts.issues()

    hits =
      allergen_hits(
        draft,
        ClientMealContext.enforced_allergies(draft.professional_id, draft.client_id),
        draft_opts()
      )

    cond do
      issues == [] and hits == [] ->
        do_approve(draft, socket)

      # "Approve anyway" carries what the page showed; when the checks have
      # changed since (an allergy recorded, a meal swapped), it doesn't cover
      # them and the panel is shown again.
      params["anyway"] == "true" and params["acknowledged"] == gate_key(issues, hits) ->
        do_approve(draft, socket)

      params["anyway"] == "true" ->
        {socket
         |> put_draft(draft)
         |> Phoenix.LiveView.put_flash(
           :error,
           gettext("The checks on this draft have changed. Look at them again before approving.")
         ), :changed}

      true ->
        {socket
         |> put_draft(draft)
         |> Phoenix.LiveView.put_flash(
           :error,
           gettext(
             "Some days need a look before this draft can be approved. See the list above the buttons."
           )
         ), :changed}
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

  @doc """
  A short fingerprint of the problems a draft's review shows (days outside the
  range, allergen hits). "Approve anyway" sends it, and approving needs it to
  match the problems found again on the server.
  """
  def gate_key(issues, hits) do
    {Enum.map(issues, &{&1.date, &1.fit, &1.missing}),
     Enum.map(hits, &{&1.date, &1.meal_type, &1.item, Enum.sort(&1.codes)})}
    |> :erlang.phash2()
    |> Integer.to_string()
  end

  defp do_approve(draft, socket) do
    case PlanDrafts.approve(draft) do
      {:ok, approved} ->
        reach = approved.client_id |> Mehungry.Accounts.get_user!() |> PlanDrafts.client_reach()

        added =
          ngettext(
            "Approved — 1 meal added to the client's calendar.",
            "Approved — %{count} meals added to the client's calendar.",
            approved.meals_created
          )

        # Say how the plan reached the client, not just that it was saved (8-E).
        {socket
         |> put_draft(nil)
         |> Phoenix.LiveView.put_flash(:info, added <> " " <> sent_message(reach)), :approved}

      {:error, reason} ->
        {socket
         |> assign_draft()
         |> Phoenix.LiveView.put_flash(:error, approve_error(reason)), :changed}
    end
  end

  @doc "What reached the client when a week was sent (8-E), for the flash."
  def sent_message(:app_and_email),
    do: gettext("The client was told in the app and by email.")

  def sent_message(:app), do: gettext("The client was told in the app.")

  def sent_message(:no_login),
    do:
      gettext(
        "The client has no login yet, so the plan will be sent as a PDF: print it from the Plan."
      )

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

  attr(:draft, :any, required: true)
  attr(:preview, :list, default: [])
  attr(:nutrition, :map, default: %{}, doc: "PlanDrafts.day_nutrition/1")
  attr(:band, :any, default: nil, doc: "the client's calorie band (CalorieBand), or nil")
  attr(:check, :list, default: [], doc: "PlanDrafts.check/3 — the week's days once approved")

  attr(:allergies, :any,
    default: nil,
    doc: "ClientMealContext.enforced_allergies/2 — what the draft is checked against"
  )

  attr(:allergen_hits, :list, default: [], doc: "PlanDrafts.allergen_hits/2")

  attr(:marks, :map,
    default: %{},
    doc: "`PlanDrafts.marks_by_item/1` — each drafted item's allergy mark (7-B)"
  )

  attr(:undo, :any, default: nil, doc: "the meal just removed, while it can be put back")
  attr(:client_name, :string, default: nil)
  attr(:class, :string, default: nil)
  # Approving is the clinical next step, so it is the primary action by default.
  attr(:approve_variant, :atom, default: :primary)
  # When set, each drafted recipe gets an "adapt to macros" button sending this
  # event with the draft id, entry index and recipe id (the client calendar).
  attr(:adapt_event, :string, default: nil)

  def review(assigns) do
    assigns =
      assigns
      |> assign(:locale, Gettext.get_locale(MehungryWeb.Gettext))
      |> assign(:checked, Map.new(assigns.check, &{&1.date, &1}))
      |> assign(:issues, PlanDrafts.issues(assigns.check))
      |> assign(:kcal_range, kcal_range(assigns.nutrition))
      |> then(&assign(&1, :blocked?, &1.issues != [] or &1.allergen_hits != []))

    ~H"""
    <section
      id="plan-draft-review"
      class={["rounded-xl border border-line bg-ink-panel p-4", @class]}
      aria-labelledby="plan-draft-title"
    >
      <div class="flex flex-wrap items-start justify-between gap-3 mb-3">
        <div>
          <p class="inline-flex items-center gap-1 text-parchment-dim text-xs font-semibold uppercase tracking-wider">
            <.icon name="hero-eye-slash" class="w-3.5 h-3.5" />
            {gettext("Draft · not visible to the client")}
          </p>
          <h3 id="plan-draft-title" class="text-parchment text-base font-semibold mt-0.5">
            <%= cond do %>
              <% @draft.reopened_from_id && @client_name -> %>
                {gettext("Review the reopened week for %{name}", name: @client_name)}
              <% @draft.reopened_from_id -> %>
                {gettext("Review the reopened week")}
              <% @client_name -> %>
                {gettext("Review the AI draft for %{name}", name: @client_name)}
              <% true -> %>
                {gettext("Review the AI draft")}
            <% end %>
          </h3>
          <p class="text-parchment-dim text-xs mt-1">
            {gettext("Week of %{date}",
              date: MehungryWeb.DateFmt.strftime(@draft.start_date, "%d/%m/%Y")
            )} ·
            <%= if @draft.mode == "replace_week" do %>
              {gettext("approving replaces the client's meals from today to the end of that week")}
            <% else %>
              {gettext("approving fills only empty meal slots; existing meals stay")}
            <% end %>
          </p>
        </div>
      </div>

      <%!-- One checklist instead of nested warning cards (7-E): each check a
           row, its details one tap away. --%>
      <ul id="plan-draft-checks" class="mb-3 divide-y divide-line rounded-lg border border-line">
        <li class="px-3 py-2 text-sm">
          <%= if @issues == [] do %>
            <p class="inline-flex items-start gap-1.5 text-parchment">
              <.icon name="hero-check-circle" class="w-4 h-4 mt-0.5 shrink-0 text-status-ok" />
              <span>
                <%= if @band do %>
                  {gettext("Every day is within %{min}–%{max} kcal and has its main meals.",
                    min: @band.min,
                    max: @band.max
                  )}
                <% else %>
                  {gettext("Every day has its main meals.")}
                <% end %>
              </span>
            </p>
          <% else %>
            <details id="plan-draft-issues" class="group">
              <summary class="cursor-pointer list-none inline-flex items-start gap-1.5 font-semibold text-parchment [&::-webkit-details-marker]:hidden">
                <.icon
                  name="hero-exclamation-triangle"
                  class="w-4 h-4 mt-0.5 shrink-0 text-status-warn"
                />
                <span>
                  {ngettext(
                    "1 day needs a look before you approve",
                    "%{count} days need a look before you approve",
                    length(@issues)
                  )}
                  <span :if={@band} class="font-normal text-parchment-dim">
                    · {gettext("range %{min}–%{max} kcal", min: @band.min, max: @band.max)}
                  </span>
                </span>
                <.icon
                  name="hero-chevron-down"
                  class="w-4 h-4 mt-0.5 shrink-0 text-parchment-dim transition-transform group-open:rotate-180"
                />
              </summary>
              <ul class="mt-1 ml-6 space-y-0.5 text-parchment-dim text-xs">
                <li :for={day <- @issues}>
                  <span class="text-parchment">
                    {Locale.day_name(day.date, @locale)} {MehungryWeb.DateFmt.strftime(
                      day.date,
                      "%d/%m"
                    )}:
                  </span>
                  {issue_text(day, @band)}
                </li>
              </ul>
            </details>
          <% end %>
          <%!-- The computed figures, not the AI's own claim (7-E). --%>
          <p :if={@kcal_range} id="plan-draft-kcal-range" class="ml-6 text-xs text-parchment-dim">
            {gettext("Computed from the recipes: %{low}–%{high} kcal a day.",
              low: elem(@kcal_range, 0),
              high: elem(@kcal_range, 1)
            )}
          </p>
        </li>
        <li class="px-3 py-2 text-sm">
          <.allergy_check allergies={@allergies} hits={@allergen_hits} locale={@locale} />
        </li>
      </ul>

      <div
        :if={@undo}
        id="plan-draft-undo"
        class="flex items-center justify-between gap-3 mb-3 rounded-lg border border-ink-panel2 bg-ink-panel px-3 py-2 text-sm"
      >
        <span class="text-parchment">{gettext("Meal removed from the draft.")}</span>
        <button
          type="button"
          phx-click="draft_undo_remove"
          phx-value-id={@draft.id}
          class="text-paprika hover:text-paprika-soft font-medium"
        >
          {gettext("Undo")}
        </button>
      </div>

      <%!-- The model's own words — its rationale may state calories the
           recipes don't add up to, so it is folded and labelled (7-E). --%>
      <details :if={@draft.summary} id="plan-draft-ai-notes" class="mb-3 text-xs">
        <summary class="cursor-pointer text-parchment-dim hover:text-parchment">
          {gettext("The AI's notes (not checked — the figures above are)")}
        </summary>
        <div class="mt-1 space-y-0.5 text-parchment-dim">
          <p :for={line <- String.split(String.trim(@draft.summary), "\n")} class="min-h-[0.5rem]">
            {line}
          </p>
        </div>
      </details>

      <%!-- The day list is where meals are removed or adapted — the review
           itself — so it opens unfolded (8-H; folded since 6-C). --%>
      <details id="plan-draft-days" class="group" open>
        <summary class="mb-2 cursor-pointer text-sm font-medium text-paprika">
          {gettext("The draft day by day — remove or adapt a meal")}
        </summary>
        <ol class="space-y-3">
          <li :for={day <- @preview} class="rounded-lg bg-ink border border-line p-3">
            <div class="flex flex-wrap items-baseline justify-between gap-x-3 gap-y-1 mb-1.5">
              <p class="text-parchment text-sm font-medium">
                {Locale.day_name(day.date, @locale)}
                <span class="text-parchment-dim font-normal">
                  {MehungryWeb.DateFmt.strftime(day.date, "%d/%m")}
                </span>
              </p>
              <.day_totals totals={Map.get(@nutrition, day.date)} checked={@checked[day.date]} />
            </div>
            <ul class="divide-y divide-ink-panel2">
              <li :for={meal <- day.meals} class="flex items-start gap-3 py-1.5">
                <span class="w-28 shrink-0 text-parchment-dim text-xs pt-0.5">
                  {MealTypeLabels.label(meal.meal_type)}
                </span>
                <span class="flex-1 text-parchment text-sm">
                  <%= for {{label, recipe_id}, i} <- Enum.with_index(Enum.zip(meal.items, meal.recipe_ids)) do %>
                    <span :if={i > 0} class="text-parchment-dim">+</span>
                    <%= if recipe_id do %>
                      <a
                        href={"/#{@locale}/browse/#{recipe_id}"}
                        target="_blank"
                        rel="noopener"
                        class="hover:text-paprika underline decoration-ink-panel2 underline-offset-2"
                      >{label}</a>
                      <button
                        :if={@adapt_event}
                        type="button"
                        phx-click={@adapt_event}
                        phx-value-id={@draft.id}
                        phx-value-index={meal.index}
                        phx-value-recipe={recipe_id}
                        class="ml-0.5 align-middle text-parchment-dim hover:text-basil"
                        title={gettext("Adapt to macros")}
                        aria-label={gettext("Adapt %{recipe} to macros", recipe: label)}
                      >
                        <.icon name="hero-adjustments-horizontal" class="w-3.5 h-3.5" />
                      </button>
                    <% else %>
                      {label}
                    <% end %>
                    <MehungryWeb.AllergenMarks.allergen_mark
                      item_name={label}
                      codes={item_mark(@marks, day.date, meal.meal_type, label).codes}
                      low_lactose={item_mark(@marks, day.date, meal.meal_type, label).low_lactose}
                      class="ml-1 text-xs"
                    />
                  <% end %>
                </span>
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
      </details>

      <div class="mt-4 flex flex-wrap items-center gap-2">
        <.action
          :if={not @blocked?}
          id="plan-draft-approve"
          variant={@approve_variant}
          size={:sm}
          phx-click="draft_approve"
          phx-value-id={@draft.id}
          phx-disable-with={gettext("Adding…")}
        >
          {gettext("Approve and add to calendar")}
        </.action>
        <.action
          :if={@blocked?}
          id="plan-draft-approve"
          variant={:danger}
          size={:sm}
          phx-click="draft_approve"
          phx-value-id={@draft.id}
          phx-value-anyway="true"
          phx-value-acknowledged={gate_key(@issues, @allergen_hits)}
          phx-disable-with={gettext("Adding…")}
          data-confirm={approve_anyway_confirm(@issues, @allergen_hits)}
        >
          {gettext("Approve anyway")}
        </.action>
        <.action
          variant={:secondary}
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

  # Names the flagged meals, so "OK" is a decision about them (7-E).
  defp approve_anyway_confirm(_issues, [_ | _] = hits) do
    locale = Gettext.get_locale(MehungryWeb.Gettext)

    meals =
      hits
      |> Enum.take(5)
      |> Enum.map_join("\n", fn hit ->
        "• #{Locale.day_name(hit.date, locale)} #{MehungryWeb.DateFmt.strftime(hit.date, "%d/%m")}, " <>
          "#{MealTypeLabels.label(hit.meal_type)}: #{hit.item} (" <>
          Enum.map_join(hit.codes, ", ", &Mehungry.Food.Allergens.label(&1, locale)) <> ")"
      end)

    more = if length(hits) > 5, do: "\n…", else: ""

    ngettext(
      "1 dish contains one of the client's allergens:",
      "%{count} dishes contain one of the client's allergens:",
      length(hits)
    ) <>
      "\n" <>
      meals <>
      more <>
      "\n\n" <> gettext("Add the draft to the client's calendar anyway?")
  end

  defp approve_anyway_confirm(issues, []),
    do:
      ngettext(
        "1 day is outside the calorie range or missing a main meal. Add the draft to the client's calendar anyway?",
        "%{count} days are outside the calorie range or missing a main meal. Add the draft to the client's calendar anyway?",
        length(issues)
      )

  attr(:allergies, :any, default: nil)
  attr(:hits, :list, default: [])
  attr(:locale, :string, default: "en")

  # What the draft was checked against: dishes holding one of the client's
  # allergens, the allergens checked, and the free-text entries that name no
  # known allergen (so nothing could check them against a recipe's ingredients).
  defp allergy_check(assigns) do
    assigns =
      assigns
      |> assign(:checked_labels, allergy_labels(assigns.allergies, assigns.locale))
      |> assign(:unchecked_labels, unchecked_labels(assigns.allergies, assigns.locale))
      |> assign(:by_name_labels, by_name_labels(assigns.allergies))

    ~H"""
    <p
      :if={@hits == []}
      id="plan-draft-allergens-ok"
      class="inline-flex items-start gap-1.5 text-parchment"
    >
      <.icon name="hero-check-circle" class="w-4 h-4 mt-0.5 shrink-0 text-status-ok" />
      <span>
        <%= if @checked_labels == [] and @by_name_labels == [] do %>
          {gettext("No allergies recorded on the file.")}
        <% else %>
          {gettext("No dish holds the client's allergies.")}
        <% end %>
      </span>
    </p>
    <details :if={@hits != []} id="plan-draft-allergens" class="group" open>
      <summary class="cursor-pointer list-none inline-flex items-start gap-1.5 font-semibold text-status-crit [&::-webkit-details-marker]:hidden">
        <.icon name="hero-exclamation-triangle" class="w-4 h-4 mt-0.5 shrink-0" />
        <span>
          {ngettext(
            "1 dish contains one of the client's allergens",
            "%{count} dishes contain one of the client's allergens",
            length(@hits)
          )}
        </span>
        <.icon
          name="hero-chevron-down"
          class="w-4 h-4 mt-0.5 shrink-0 text-parchment-dim transition-transform group-open:rotate-180"
        />
      </summary>
      <ul class="mt-1 ml-6 space-y-0.5 text-xs text-parchment-dim">
        <li :for={hit <- @hits}>
          <span class="text-parchment">
            {Locale.day_name(hit.date, @locale)} {MehungryWeb.DateFmt.strftime(hit.date, "%d/%m")} · {MealTypeLabels.label(
              hit.meal_type
            )}:
          </span>
          {hit.item} —
          <b class="text-status-crit">
            {Enum.map_join(hit.codes, ", ", &Mehungry.Food.Allergens.label(&1, @locale))}
          </b>
        </li>
      </ul>
      <p class="mt-1 ml-6 text-xs text-parchment-dim">
        {gettext("Remove these meals, or swap the dish on the calendar after approving.")}
      </p>
    </details>

    <div id="plan-draft-allergy-note" class="mt-1 ml-6 space-y-1 text-xs text-parchment-dim">
      <p :if={@checked_labels != []}>
        {gettext("Checked against every ingredient for: %{allergens}.",
          allergens: Enum.join(@checked_labels, ", ")
        )}
      </p>
      <p :if={@by_name_labels != []} class="text-status-warn">
        {gettext(
          "Checked by name only: %{entries}. Dishes and ingredients named with these words are kept out and flagged, but not the same food under another name, so check the dishes yourself.",
          entries: Enum.join(@by_name_labels, " · ")
        )}
      </p>
      <p :if={@unchecked_labels != []} class="text-status-warn">
        {gettext("Not checked automatically: %{entries}. Check the dishes yourself.",
          entries: Enum.join(@unchecked_labels, " · ")
        )}
      </p>
      <p>
        {gettext(
          "A recipe can still hide an allergen (a ready-made product, a missing ingredient). Check before you approve."
        )}
      </p>
    </div>
    """
  end

  defp item_mark(marks, date, meal_type, label),
    do: Map.get(marks, {date, meal_type, label}, %{codes: [], low_lactose: false})

  @doc "Labels of the allergies a draft is checked against, in `locale`."
  def allergy_labels(nil, _locale), do: []

  def allergy_labels(%{allergens: allergens, intolerances: intolerances}, locale) do
    Enum.map(allergens, &Mehungry.Food.Allergens.label(&1, locale)) ++
      (intolerances
       |> Enum.filter(&Mehungry.Food.Allergens.enforced_intolerance?/1)
       |> Enum.map(&intolerance_label(&1, locale)))
  end

  # What the planner can't check at all: intolerances without a food list
  # (fructose, histamine).
  defp unchecked_labels(nil, _locale), do: []

  defp unchecked_labels(%{intolerances: intolerances}, locale) do
    intolerances
    |> Enum.reject(&Mehungry.Food.Allergens.enforced_intolerance?/1)
    |> Enum.map(&intolerance_label(&1, locale))
  end

  # Free-text entries naming no known allergen: screened by their words.
  defp by_name_labels(nil), do: []
  defp by_name_labels(allergies), do: Map.get(allergies, :unchecked, [])

  defp intolerance_label(code, locale),
    do: gettext("%{name} intolerance", name: Mehungry.Food.Allergens.label(code, locale))

  attr(:totals, :any, default: nil)
  attr(:checked, :any, default: nil, doc: "this day's PlanDrafts.check/3 row, or nil")

  # "1,850 kcal · P 95 g · C 210 g · F 60 g", flagged when the day — with the
  # meals a fill-gaps draft keeps — falls outside the client's calorie range.
  defp day_totals(assigns) do
    assigns = assign(assigns, :fit, assigns.checked && assigns.checked.fit)

    ~H"""
    <p :if={@totals} class="text-xs tabular-nums text-parchment-dim">
      <span class={[
        "font-semibold",
        @fit == :within && "text-status-ok",
        @fit in [:below, :above] && "text-status-warn",
        @fit == nil && "text-parchment"
      ]}>
        {gettext("%{kcal} kcal", kcal: @totals.energy_kcal)}
      </span>
      <.icon
        :if={@fit in [:below, :above]}
        name="hero-exclamation-triangle"
        class="w-3.5 h-3.5 text-status-warn align-text-bottom"
      />
      <span :if={@checked && @checked.existing_kcal > 0}>
        {gettext("+ %{kcal} kcal already on the calendar", kcal: @checked.existing_kcal)}
      </span>
      <span :if={@fit == :below}>({gettext("below range")})</span>
      <span :if={@fit == :above}>({gettext("above range")})</span>
      · {gettext("P %{g} g", g: round(@totals.protein_g))} · {gettext("C %{g} g",
        g: round(@totals.carbs_g)
      )} · {gettext("F %{g} g", g: round(@totals.fat_g))}
    </p>
    """
  end

  # The lowest and highest computed day totals of the (upcoming) draft days.
  defp kcal_range(nutrition) when is_map(nutrition) and map_size(nutrition) > 0 do
    kcals =
      for {_date, %{energy_kcal: k}} <- nutrition, is_number(k), do: round(k)

    if kcals == [], do: nil, else: {Enum.min(kcals), Enum.max(kcals)}
  end

  defp kcal_range(_), do: nil

  defp issue_text(day, band) do
    calories =
      case {day.total_kcal > 0 && day.fit, band} do
        {:below, %{min: min}} ->
          gettext("%{kcal} kcal, below the %{min} kcal minimum", kcal: day.total_kcal, min: min)

        {:above, %{max: max}} ->
          gettext("%{kcal} kcal, above the %{max} kcal maximum", kcal: day.total_kcal, max: max)

        _ ->
          nil
      end

    missing =
      cond do
        length(day.missing) == 3 and day.total_kcal == 0 ->
          gettext("nothing planned")

        day.missing != [] ->
          gettext("no %{meals}",
            meals: Enum.map_join(day.missing, ", ", &MealTypeLabels.label/1)
          )

        true ->
          nil
      end

    [calories, missing] |> Enum.reject(&is_nil/1) |> Enum.join(" · ")
  end
end
