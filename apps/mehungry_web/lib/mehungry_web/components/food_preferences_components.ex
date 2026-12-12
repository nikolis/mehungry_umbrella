defmodule MehungryWeb.FoodPreferencesComponents do
  @moduledoc """
  The food-preferences screens, shared by the onboarding wizard (steps 2–4) and
  the profile's Food preferences panel:

    * `kitchen_fields/1` — time to cook, budget, who cooks;
    * `safety_fields/1` — EU-14 allergens, intolerances, Orthodox fasting;
    * `food_grid/1` — "Foods you enjoy": tap cycles fine → ♥ love → ? try → ✕ never.

  Each renders from a `MehungryWeb.FoodPreferencesForm` map and sends `fp_*`
  events to `target`. The nutritionist's read-only card is `summary_card/1`.
  """

  use MehungryWeb, :html

  alias Mehungry.Food.{Allergens, PreferenceFood, PreferenceFoods}
  alias Mehungry.Professionals.ClientAllergies

  # ── Kitchen ────────────────────────────────────────────────────────────────

  attr :form, :map, required: true
  attr :target, :any, default: nil

  def kitchen_fields(assigns) do
    ~H"""
    <div class="space-y-5 text-left" id="fp-kitchen">
      <div>
        <h3 class="font-display text-xl text-parchment">{gettext("Your kitchen")}</h3>
        <p class="text-sm text-parchment-dim">
          {gettext("So the plan fits your week, not just your macros.")}
        </p>
      </div>
      <.choice_row
        label={gettext("How long can you spend cooking a meal?")}
        field="cooking_time"
        value={@form.cooking_time}
        target={@target}
        options={[
          {"quick", gettext("≤ 20 min")},
          {"normal", gettext("≤ 45 min")},
          {"any", gettext("No limit")}
        ]}
      />
      <.choice_row
        label={gettext("Food budget")}
        field="budget"
        value={@form.budget}
        target={@target}
        options={[
          {"tight", gettext("Tight")},
          {"normal", gettext("Normal")},
          {"flexible", gettext("Flexible")}
        ]}
      />
      <.choice_row
        label={gettext("Who cooks at home?")}
        field="who_cooks"
        value={@form.who_cooks}
        target={@target}
        options={[
          {"me", gettext("Me")},
          {"partner", gettext("My partner")},
          {"family", gettext("Family member")},
          {"rarely", gettext("I rarely cook")}
        ]}
      />
    </div>
    """
  end

  attr :label, :string, required: true
  attr :field, :string, required: true
  attr :value, :string, default: nil
  attr :options, :list, required: true
  attr :target, :any, default: nil

  defp choice_row(assigns) do
    ~H"""
    <fieldset>
      <legend class="mb-2 text-sm text-parchment-dim">{@label}</legend>
      <div class="flex flex-wrap gap-2">
        <button
          :for={{value, label} <- @options}
          type="button"
          phx-click="fp_set"
          phx-value-field={@field}
          phx-value-choice={value}
          phx-target={@target}
          aria-pressed={to_string(@value == value)}
          class={[
            "min-h-[44px] rounded-xl border px-4 text-sm transition-colors",
            if(@value == value,
              do: "border-paprika bg-paprika/15 font-semibold text-parchment",
              else: "border-line bg-ink-panel2 text-parchment hover:border-parchment-dim"
            )
          ]}
        >
          {label}
        </button>
      </div>
    </fieldset>
    """
  end

  # ── Safety ─────────────────────────────────────────────────────────────────

  attr :form, :map, required: true
  attr :target, :any, default: nil
  attr :locale, :string, default: "en"

  def safety_fields(assigns) do
    ~H"""
    <div class="space-y-5 text-left" id="fp-safety">
      <div>
        <h3 class="font-display text-xl text-parchment">{gettext("Anything you must avoid?")}</h3>
        <p class="text-sm text-parchment-dim">
          {gettext(
            "These are strict: your plans will never include them. This is health information — only you, and a nutritionist you connect with and give consent to, can see it."
          )}
        </p>
      </div>

      <div>
        <p class="mb-2 text-xs uppercase tracking-wider text-parchment-dim">{gettext("Allergies")}</p>
        <div class="flex flex-wrap gap-1.5">
          <button
            :for={opt <- Allergens.options(@locale)}
            type="button"
            phx-click="fp_allergen"
            phx-value-code={opt.code}
            phx-target={@target}
            aria-pressed={to_string(opt.code in @form.allergens)}
            class={safety_chip(opt.code in @form.allergens, :danger)}
          >
            {if opt.code in @form.allergens, do: "✓ "}{opt.label}
          </button>
        </div>
      </div>

      <div>
        <p class="mb-2 text-xs uppercase tracking-wider text-parchment-dim">
          {gettext("Intolerances")}
        </p>
        <div class="flex flex-wrap gap-1.5">
          <button
            :for={opt <- Allergens.intolerance_options(@locale)}
            type="button"
            phx-click="fp_intolerance"
            phx-value-code={opt.code}
            phx-target={@target}
            aria-pressed={to_string(opt.code in @form.intolerances)}
            class={safety_chip(opt.code in @form.intolerances, :info)}
          >
            {if opt.code in @form.intolerances, do: "✓ "}{opt.label}
          </button>
        </div>
        <form
          :if={"other" in @form.intolerances}
          phx-change="fp_note"
          phx-target={@target}
          class="mt-2"
        >
          <label for="fp-intolerance-note" class="sr-only">{gettext("Other intolerance")}</label>
          <input
            id="fp-intolerance-note"
            type="text"
            name="intolerance_note"
            value={@form.intolerance_note}
            maxlength="200"
            phx-debounce="300"
            placeholder={gettext("Which one?")}
            class="w-full rounded-xl border border-line bg-ink-panel2 px-3 py-2 text-sm text-parchment"
          />
        </form>
      </div>

      <div>
        <p class="mb-2 text-xs uppercase tracking-wider text-parchment-dim">
          {gettext("Orthodox fasting")}
        </p>
        <div class="grid grid-cols-2 gap-1.5">
          <button
            :for={
              {value, label} <- [
                {"none", gettext("No")},
                {"wed_fri", gettext("Wednesdays & Fridays")},
                {"periods", gettext("Fasting periods")},
                {"all", gettext("Both")}
              ]
            }
            type="button"
            phx-click="fp_set"
            phx-value-field="fasting"
            phx-value-choice={value}
            phx-target={@target}
            aria-pressed={to_string(@form.fasting == value)}
            class={[
              "min-h-[44px] rounded-xl border px-3 text-sm",
              if(@form.fasting == value,
                do: "border-paprika bg-paprika/15 font-semibold text-parchment",
                else: "border-line bg-ink-panel2 text-parchment"
              )
            ]}
          >
            {label}
          </button>
        </div>
        <p class="mt-2 text-xs text-parchment-dim">
          {gettext(
            "On fasting days we plan without meat, dairy, eggs or fish (Lent, Advent, the August fast and the rest)."
          )}
        </p>
      </div>

      <button
        type="button"
        phx-click="fp_none"
        phx-target={@target}
        class="min-h-[44px] w-full rounded-xl border border-dashed border-line text-sm text-parchment hover:border-parchment-dim"
      >
        {gettext("None of these apply to me")}
      </button>
    </div>
    """
  end

  defp safety_chip(true, :danger),
    do:
      "min-h-[36px] rounded-full border border-paprika-soft bg-paprika/20 px-3 text-sm font-semibold text-parchment"

  defp safety_chip(true, :info),
    do:
      "min-h-[36px] rounded-full border border-basil bg-basil/15 px-3 text-sm font-semibold text-parchment"

  defp safety_chip(false, _),
    do:
      "min-h-[36px] rounded-full border border-line bg-ink-panel2 px-3 text-sm text-parchment hover:border-parchment-dim"

  # ── Foods you enjoy ────────────────────────────────────────────────────────

  attr :form, :map, required: true
  attr :groups, :list, required: true, doc: "`PreferenceFoods.grouped_active/0`"
  attr :target, :any, default: nil
  attr :locale, :string, default: "en"

  def food_grid(assigns) do
    ~H"""
    <div class="space-y-3 text-left" id="fp-foods">
      <div>
        <h3 class="font-display text-xl text-parchment">{gettext("Foods you enjoy")}</h3>
        <p class="text-sm text-parchment-dim">
          {gettext("Tap a food to mark it. Leave the rest — they count as fine.")}
        </p>
        <p class="mt-1 flex flex-wrap gap-3 text-xs text-parchment-dim">
          <span><span class="font-bold text-basil">♥</span> {gettext("love")}</span>
          <span><span class="font-bold text-parchment">?</span> {gettext("willing to try")}</span>
          <span><span class="font-bold text-paprika-soft">✕</span> {gettext("never")}</span>
        </p>
      </div>

      <div
        :for={{group, foods} <- @groups}
        class="rounded-xl border border-line bg-ink-panel"
        id={"fp-group-#{group}"}
      >
        <button
          type="button"
          phx-click="fp_group"
          phx-value-group={group}
          phx-target={@target}
          aria-expanded={to_string(MapSet.member?(@form.open_groups, group))}
          class="flex min-h-[44px] w-full items-center justify-between px-4 text-left text-xs uppercase tracking-wider text-parchment"
        >
          <span>{PreferenceFoods.group_label(group, @locale)}</span>
          <span class="normal-case tracking-normal text-parchment-dim">
            {group_summary(foods, @form.levels)} {if MapSet.member?(@form.open_groups, group),
              do: "▴",
              else: "▾"}
          </span>
        </button>
        <div :if={MapSet.member?(@form.open_groups, group)} class="flex flex-wrap gap-1.5 px-3 pb-3">
          <button
            :for={food <- foods}
            type="button"
            id={"fp-food-#{food.id}"}
            phx-click="fp_cycle"
            phx-value-id={food.id}
            phx-target={@target}
            aria-label={food_aria(food, Map.get(@form.levels, food.id), @locale)}
            class={food_chip(Map.get(@form.levels, food.id))}
          >
            <span aria-hidden="true">{food.emoji}</span>
            {PreferenceFood.label(food, @locale)}{level_mark(Map.get(@form.levels, food.id))}
          </button>
        </div>
      </div>
    </div>
    """
  end

  defp group_summary(foods, levels) do
    counts = Enum.frequencies_by(foods, &Map.get(levels, &1.id))

    [{"love", "♥"}, {"try", "?"}, {"never", "✕"}]
    |> Enum.flat_map(fn {level, mark} ->
      case Map.get(counts, level, 0) do
        0 -> []
        n -> ["#{n} #{mark}"]
      end
    end)
    |> Enum.join(" · ")
  end

  defp level_mark("love"), do: " ♥"
  defp level_mark("try"), do: " ?"
  defp level_mark("never"), do: " ✕"
  defp level_mark(_), do: ""

  defp food_aria(food, level, locale) do
    state =
      case level do
        "love" -> gettext("love")
        "try" -> gettext("willing to try")
        "never" -> gettext("never")
        _ -> gettext("fine")
      end

    "#{PreferenceFood.label(food, locale)}: #{state}"
  end

  defp food_chip(level) do
    base = "min-h-[40px] rounded-full px-3 text-sm text-parchment transition-colors "

    base <>
      case level do
        "love" ->
          "border border-basil bg-basil/15 font-semibold"

        "try" ->
          "border border-dashed border-parchment bg-ink-panel2 font-semibold"

        "never" ->
          "border border-paprika-soft bg-paprika/20 line-through decoration-paprika-soft/70"

        _ ->
          "border border-line bg-ink-panel2 hover:border-parchment-dim"
      end
  end

  # ── Nudge ──────────────────────────────────────────────────────────────────

  @doc """
  The "add your food preferences" card shown before AI planning and on the
  nutritionist hub while the person has not marked any food
  (`Accounts.food_preferences_complete?/1`). Never blocks anything: "Not now"
  sends `dismiss_event` (to `target`).
  """
  attr :id, :string, default: "food-prefs-nudge"
  attr :dismiss_event, :string, default: "dismiss_food_prefs_nudge"
  attr :target, :any, default: nil
  attr :text, :string, default: nil

  def nudge(assigns) do
    ~H"""
    <div
      id={@id}
      class="mb-3 flex items-start gap-3 rounded-xl border border-basil/50 bg-basil/10 p-4 text-left"
    >
      <.icon name="hero-heart" class="mt-0.5 h-5 w-5 flex-none text-basil" />
      <div class="flex-1 space-y-2">
        <p class="text-sm font-semibold text-parchment">
          {gettext("Make your plans fit you better")}
        </p>
        <p class="text-sm text-parchment-dim">
          {@text ||
            gettext(
              "Tell us the foods you love, what you must avoid, and how much time you have to cook. Takes about a minute."
            )}
        </p>
        <div class="flex flex-wrap gap-2">
          <.link
            navigate={~p"/profile?#{[tab: "food_preferences"]}"}
            class="inline-flex min-h-[40px] items-center rounded-lg bg-basil px-4 text-sm font-bold text-ink"
          >
            {gettext("Add my preferences")}
          </.link>
          <button
            type="button"
            phx-click={@dismiss_event}
            phx-target={@target}
            class="min-h-[40px] rounded-lg border border-line px-4 text-sm text-parchment"
          >
            {gettext("Not now")}
          </button>
        </div>
      </div>
    </div>
    """
  end

  # ── Nutritionist: the client's Food & safety card ───────────────────────────

  @doc """
  The client-file Overview card: the client's own answers (read-only — allergens
  first, one line per food group, fasting, kitchen), conflicts with the client's
  conditions, and the nutritionist's own limits / notes with a form to add one.
  The client's answers are shown only once they have granted health-data
  consent (`consent?`); until then the card offers "Request consent". The
  allergies the nutritionist records (`allergies`, `ClientAllergies.for_file/2`)
  and their notes are theirs, so they are always shown and always reach AI
  drafts (5-B).
  """
  attr :summary, :map, default: nil
  attr :consent?, :boolean, default: false
  attr :notes, :list, default: []
  attr :conflicts, :map, default: %{}, doc: "`%{food_id => [condition name]}`"
  attr :reminded?, :boolean, default: false
  attr :client_name, :string, default: nil
  attr :locale, :string, default: "en"
  attr :allergies, :map, default: nil, doc: "`Professionals.client_allergies/2`"
  attr :allergies_editing?, :boolean, default: false
  attr :consent_requested?, :boolean, default: false

  attr :can_consent?, :boolean,
    default: true,
    doc: "false for a client with no login yet — there is no one to ask"

  def summary_card(assigns) do
    assigns =
      assign(
        assigns,
        :limited,
        MapSet.new(for(%{kind: "limit", preference_food_id: id} <- assigns.notes, do: id))
      )

    ~H"""
    <section
      id="food-safety-card"
      aria-labelledby="food-safety-title"
      class="mb-6 rounded-xl border border-ink-panel2 bg-ink-panel p-4 sm:p-5"
    >
      <div class="mb-3 flex flex-wrap items-baseline justify-between gap-2">
        <h2 id="food-safety-title" class="font-display text-lg font-semibold text-parchment">
          {gettext("Food & safety")}
        </h2>
        <span :if={@consent? && @summary && @summary.updated_at} class="text-xs text-parchment-dim">
          {gettext("Filled in by the client · updated %{date}",
            date: Calendar.strftime(@summary.updated_at, "%d/%m/%Y")
          )}
        </span>
      </div>

      <.recorded_allergies
        :if={@allergies}
        allergies={@allergies}
        editing?={@allergies_editing?}
        locale={@locale}
      />

      <%= cond do %>
        <% not @consent? -> %>
          <div id="food-consent-request" class="space-y-2">
            <p :if={@can_consent?} class="text-sm text-parchment-dim">
              {gettext(
                "The client's own food preferences, allergies and fasting are shown here, and used in AI drafts, once they give consent to share health information."
              )}
            </p>
            <button
              :if={@can_consent? and not @consent_requested?}
              type="button"
              id="request-consent"
              phx-click="request_consent"
              class="min-h-[40px] rounded-lg border border-paprika px-4 text-sm font-semibold text-paprika"
            >
              {gettext("Request consent")}
            </button>
            <p :if={@consent_requested?} class="text-sm text-basil" role="status">
              {gettext("Request sent. The client gets a notification and an email.")}
            </p>
          </div>
        <% is_nil(@summary) or is_nil(@summary.updated_at) -> %>
          <div class="space-y-3">
            <p class="text-sm text-parchment-dim">
              <%!-- What's missing is the profile's food preferences (9-F):
                   allergies may already have come from the questionnaire. --%>
              {gettext(
                "%{name} hasn't filled in the food preferences in their profile yet (foods they love or avoid, fasting, cooking time).",
                name: @client_name || gettext("The client")
              )}
            </p>
            <button
              :if={not @reminded?}
              type="button"
              id="remind-food-prefs"
              phx-click="remind_food_prefs"
              class="min-h-[40px] rounded-lg border border-paprika px-4 text-sm font-semibold text-paprika"
            >
              {gettext("Remind client")}
            </button>
            <p :if={@reminded?} class="text-sm text-basil" role="status">
              {gettext("Reminder sent.")}
            </p>
          </div>
        <% true -> %>
          <div class="space-y-4">
            <div
              :if={
                @summary.allergens != [] or @summary.intolerances != [] or
                  @summary.fasting not in [nil, "none"]
              }
              class="flex flex-wrap items-center gap-2 rounded-lg border border-status-crit/40 bg-status-crit/5 p-3"
            >
              <span
                :if={@summary.allergens != [] or @summary.intolerances != []}
                class="text-sm font-bold text-status-crit"
              >
                ⚠ {gettext("Must avoid")}
              </span>
              <span
                :for={code <- @summary.allergens}
                class="allergy-chip rounded-full border border-status-crit/50 bg-status-crit/10 px-2.5 py-0.5 text-sm font-semibold text-status-crit"
              >
                {Allergens.label(code, @locale)}
              </span>
              <span
                :for={code <- @summary.intolerances}
                class="allergy-chip rounded-full border border-status-crit/40 px-2.5 py-0.5 text-sm text-status-crit"
              >
                {gettext("%{name} intolerance", name: Allergens.label(code, @locale))}
              </span>
              <span :if={@summary.intolerance_note} class="text-sm text-parchment-dim">
                ({@summary.intolerance_note})
              </span>
              <span
                :if={fasting_text(@summary.fasting)}
                class="ml-auto text-sm text-parchment-dim"
              >
                {gettext("Fasting:")}
                <b class="text-parchment">{fasting_text(@summary.fasting)}</b>
              </span>
            </div>

            <dl class="grid grid-cols-[minmax(0,7rem)_minmax(0,1fr)] gap-x-3 gap-y-2 text-sm">
              <%= for {group, foods} <- grouped_marks(@summary) do %>
                <dt class="text-parchment-dim">{PreferenceFoods.group_label(group, @locale)}</dt>
                <dd class="text-parchment">
                  <span :for={{level, food} <- foods} class="mr-2 inline-block">
                    <span class={mark_class(level)}>{mark(level)}</span>
                    {PreferenceFood.label(food, @locale)}
                    <span
                      :if={MapSet.member?(@limited, food.id)}
                      class="rounded bg-ink-panel2 px-1.5 text-xs text-paprika"
                    >
                      ⚑ {gettext("limit")}
                    </span>
                    <span
                      :if={level == "love" and Map.has_key?(@conflicts, food.id)}
                      class="rounded bg-paprika/10 px-1.5 text-xs text-paprika"
                    >
                      {gettext("conflicts with %{conditions}",
                        conditions: Enum.join(@conflicts[food.id], ", ")
                      )}
                    </span>
                  </span>
                </dd>
              <% end %>
              <%= if kitchen_text(@summary) do %>
                <dt class="text-parchment-dim">{gettext("Kitchen")}</dt>
                <dd class="text-parchment">{kitchen_text(@summary)}</dd>
              <% end %>
            </dl>
          </div>
      <% end %>

      <div class="mt-4 space-y-2 border-t border-ink-panel2 pt-3">
        <p class="text-xs uppercase tracking-wide text-parchment-dim">
          {gettext("Your notes (only you see these; AI drafts follow them)")}
        </p>
        <div
          :for={note <- @notes}
          id={"food-note-#{note.id}"}
          class="flex items-baseline gap-2 text-sm"
        >
          <span
            :if={note.kind == "avoid"}
            class={[
              "rounded px-1.5 text-xs",
              if(note.strength == "hard",
                do: "bg-status-crit/15 text-status-crit",
                else: "bg-ink-panel2 text-status-warn"
              )
            ]}
          >
            ⛔ {if note.strength == "hard",
              do: gettext("Avoid always"),
              else: gettext("Avoid in AI drafts")}
          </span>
          <span :if={note.kind != "avoid"} class="rounded bg-ink-panel2 px-1.5 text-xs text-paprika">
            {if note.kind == "limit", do: "⚑ ", else: ""}{(note.preference_food &&
                                                             PreferenceFood.label(
                                                               note.preference_food,
                                                               @locale
                                                             )) || gettext("note")}
          </span>
          <span class="flex-1 text-parchment">{note.text}</span>
          <button
            type="button"
            phx-click="delete_food_note"
            phx-value-id={note.id}
            aria-label={gettext("Delete note")}
            class="text-parchment-dim hover:text-paprika"
          >
            <.icon name="hero-trash" class="h-4 w-4" />
          </button>
        </div>
        <form id="food-note-form" phx-submit="add_food_note" class="flex flex-wrap items-center gap-2">
          <label for="food-note-food" class="sr-only">{gettext("Food")}</label>
          <select
            id="food-note-food"
            name="food_note[target]"
            class="min-h-[40px] rounded-lg border border-ink-panel2 bg-ink px-2 text-sm text-parchment"
          >
            <option value="">{gettext("General note")}</option>
            <%!-- 8-G: foods to keep out — hard like an allergy, or soft. --%>
            <option value="avoid_hard">{gettext("Avoid always (like an allergy)")}</option>
            <option value="avoid_soft">{gettext("Avoid in AI drafts, warn on hand edits")}</option>
            <option :for={food <- note_targets(@summary)} value={food.id}>
              {gettext("Limit: %{food}", food: PreferenceFood.label(food, @locale))}
            </option>
          </select>
          <label for="food-note-text" class="sr-only">{gettext("Note")}</label>
          <input
            id="food-note-text"
            name="food_note[text]"
            maxlength="500"
            placeholder={gettext("Add a limit or note, or the foods to avoid: μπανάνα, πορτοκάλι…")}
            class="min-h-[40px] min-w-0 flex-1 rounded-lg border border-ink-panel2 bg-ink px-3 text-sm text-parchment"
          />
          <button
            type="submit"
            class="min-h-[40px] rounded-lg bg-paprika px-4 text-sm font-semibold text-ink"
          >
            {gettext("Add")}
          </button>
        </form>
      </div>

      <%!-- The card's system notices, one line (7-B). --%>
      <p id="food-safety-info" class="mt-3 flex gap-1.5 text-xs text-parchment-dim">
        <.icon name="hero-information-circle" class="h-4 w-4 shrink-0" />
        <span>
          {gettext(
            "AI drafts always keep these allergies out, checking every ingredient of a recipe, with or without the client's consent."
          )}
          <span :if={not @can_consent?}>
            {gettext("The client has no login yet, so what you record here is what drafts follow.")}
          </span>
          <span :if={lactose_intolerant?(@allergies)}>
            {gettext(
              "Strained yogurt, kefir and hard or brined cheeses have little lactose, so they stay allowed and are marked “low lactose”."
            )}
          </span>
        </span>
      </p>
    </section>
    """
  end

  defp lactose_intolerant?(%{intolerances: i, allergens: a}),
    do: "lactose" in i and "milk" not in a

  defp lactose_intolerant?(_), do: false

  attr :allergies, :map, required: true
  attr :editing?, :boolean, default: false
  attr :locale, :string, default: "en"

  # The allergies the nutritionist records on the file: chips, the suggestions
  # to confirm (6-A), or the edit form.
  defp recorded_allergies(assigns) do
    assigns = assign(assigns, :suggestions, Map.get(assigns.allergies, :suggestions, []))

    ~H"""
    <div id="recorded-allergies" class="mb-4 rounded-lg border border-ink-panel2 p-3">
      <div class="flex flex-wrap items-baseline justify-between gap-2">
        <p class="text-xs uppercase tracking-wide text-parchment-dim">
          {gettext("Allergies you recorded")}
        </p>
        <button
          :if={not @editing?}
          type="button"
          id="edit-allergies"
          phx-click="edit_allergies"
          class="text-sm font-medium text-paprika"
        >
          {gettext("Edit")}
        </button>
      </div>

      <%= if @editing? do %>
        <form id="allergies-form" phx-submit="save_allergies" class="mt-2 space-y-3">
          <fieldset>
            <legend class="mb-1 text-sm text-parchment">{gettext("Allergens")}</legend>
            <input type="hidden" name="allergies[allergens][]" value="" />
            <div class="flex flex-wrap gap-x-4 gap-y-1">
              <label
                :for={opt <- Allergens.options(@locale)}
                class="inline-flex min-h-[32px] items-center gap-1.5 text-sm text-parchment"
              >
                <input
                  type="checkbox"
                  name="allergies[allergens][]"
                  value={opt.code}
                  checked={opt.code in @allergies.recorded_allergens}
                />
                {opt.label}
              </label>
            </div>
          </fieldset>
          <fieldset>
            <legend class="mb-1 text-sm text-parchment">{gettext("Intolerances")}</legend>
            <input type="hidden" name="allergies[intolerances][]" value="" />
            <div class="flex flex-wrap gap-x-4 gap-y-1">
              <label
                :for={opt <- Allergens.intolerance_options(@locale)}
                class="inline-flex min-h-[32px] items-center gap-1.5 text-sm text-parchment"
              >
                <input
                  type="checkbox"
                  name="allergies[intolerances][]"
                  value={opt.code}
                  checked={opt.code in @allergies.recorded_intolerances}
                />
                {opt.label}
              </label>
            </div>
          </fieldset>
          <div>
            <label for="allergy-notes" class="mb-1 block text-sm text-parchment">
              {gettext("Other allergies or details")}
            </label>
            <textarea
              id="allergy-notes"
              name="allergies[allergy_notes]"
              maxlength="1000"
              rows="2"
              placeholder={gettext("e.g. anaphylaxis, carries an EpiPen; kiwi")}
              class="w-full rounded-lg border border-ink-panel2 bg-ink px-3 py-2 text-sm text-parchment"
            >{@allergies.notes}</textarea>
          </div>
          <div class="flex flex-wrap gap-2">
            <button
              type="submit"
              class="min-h-[40px] rounded-lg bg-paprika px-4 text-sm font-semibold text-ink"
            >
              {gettext("Save")}
            </button>
            <button
              type="button"
              phx-click="cancel_allergies"
              class="min-h-[40px] rounded-lg px-4 text-sm text-parchment-dim"
            >
              {gettext("Cancel")}
            </button>
          </div>
        </form>
      <% else %>
        <div class="mt-2 flex flex-wrap items-center gap-2">
          <span
            :for={code <- @allergies.recorded_allergens}
            class="allergy-chip rounded-full border border-status-crit/50 bg-status-crit/10 px-2.5 py-0.5 text-sm font-semibold text-status-crit"
          >
            <span aria-hidden="true">⚠</span> {Allergens.label(code, @locale)}
          </span>
          <span
            :for={code <- @allergies.recorded_intolerances}
            class="allergy-chip rounded-full border border-status-crit/40 px-2.5 py-0.5 text-sm text-status-crit"
          >
            {gettext("%{name} intolerance", name: Allergens.label(code, @locale))}
          </span>
          <span
            :if={@allergies.recorded_allergens == [] and @allergies.recorded_intolerances == []}
            class="text-sm text-parchment-dim"
          >
            {gettext("None ticked.")}
          </span>
        </div>
        <p :if={@allergies.notes} class="mt-1 text-sm text-parchment">{@allergies.notes}</p>
        <div :if={@suggestions != []} id="allergy-suggestions" class="mt-3">
          <p class="text-sm font-semibold text-status-warn">{gettext("Suggested — confirm")}</p>
          <p class="text-xs text-parchment-dim">
            {gettext(
              "Found in free text or the client's answers. AI drafts already keep them out; the printed plan shows them once you confirm."
            )}
          </p>
          <ul class="mt-1 divide-y divide-ink-panel2">
            <li
              :for={s <- @suggestions}
              id={"allergy-suggestion-#{suggestion_dom_id(s.key)}"}
              class="flex flex-wrap items-center gap-2 py-1.5 text-sm"
            >
              <span class="font-medium text-parchment">{suggestion_label(s, @locale)}</span>
              <span :if={s.text && s.kind != :entry} class="text-parchment-dim">“{s.text}”</span>
              <span class="text-xs text-parchment-dim">
                · {Enum.map_join(s.sources, ", ", &suggestion_source/1)}
              </span>
              <span class="ml-auto flex gap-1">
                <button
                  type="button"
                  phx-click="confirm_allergy"
                  phx-value-key={s.key}
                  phx-value-text={s.text}
                  class="min-h-[32px] rounded-lg border border-paprika px-3 text-xs font-semibold text-paprika"
                >
                  {gettext("Confirm")}
                </button>
                <%!-- The client's own answer can be dismissed too, after a
                     confirm; it comes back if they change the answer. --%>
                <button
                  type="button"
                  phx-click="dismiss_allergy"
                  phx-value-key={ClientAllergies.dismiss_key(s)}
                  data-confirm={
                    if :client in s.sources,
                      do:
                        gettext(
                          "The client named this in their answers. Dismiss it? AI drafts will no longer keep it out. If they change the answer, it is suggested again."
                        )
                  }
                  class="min-h-[32px] rounded-lg px-3 text-xs text-parchment-dim"
                >
                  {gettext("Dismiss")}
                </button>
              </span>
            </li>
          </ul>
        </div>
        <details
          :if={Map.get(@allergies, :dismissed, []) != []}
          id="allergy-dismissed"
          class="mt-2 text-xs text-parchment-dim"
        >
          <summary class="cursor-pointer">
            {gettext("Dismissed suggestions (%{count})", count: length(@allergies.dismissed))}
          </summary>
          <ul class="mt-1 space-y-1">
            <li :for={d <- @allergies.dismissed} class="flex flex-wrap items-center gap-2">
              <span class="text-parchment">{suggestion_label(d, @locale)}</span>
              <span :if={d.text && d.kind != :entry}>“{d.text}”</span>
              <button
                type="button"
                phx-click="restore_allergy"
                phx-value-key={d.stored}
                class="min-h-[28px] rounded-lg px-2 font-semibold text-paprika"
              >
                {gettext("Restore")}
              </button>
            </li>
          </ul>
        </details>
        <p :if={@allergies.unchecked != []} class="mt-1 text-sm text-status-warn">
          {gettext("Checked by dish and ingredient name only: %{entries}",
            entries: Enum.join(@allergies.unchecked, " · ")
          )}
        </p>
      <% end %>
    </div>
    """
  end

  defp suggestion_label(%{kind: :allergen, code: code}, locale), do: Allergens.label(code, locale)

  defp suggestion_label(%{kind: :intolerance, code: code}, locale),
    do: gettext("%{name} intolerance", name: Allergens.label(code, locale))

  defp suggestion_label(%{kind: :entry, text: text}, _locale), do: text

  defp suggestion_source(:notes), do: gettext("your note")
  defp suggestion_source(:intake), do: gettext("intake")
  defp suggestion_source(:client), do: gettext("the client's answers")

  defp suggestion_dom_id(key), do: key |> :erlang.phash2() |> Integer.to_string()

  # `[{group, [{level, food}]}]` in group order, loves first.
  defp grouped_marks(summary) do
    marks =
      Enum.map(summary.love, &{"love", &1}) ++
        Enum.map(summary.never, &{"never", &1}) ++ Enum.map(summary.try, &{"try", &1})

    by_group = Enum.group_by(marks, fn {_level, food} -> food.group end)

    for group <- PreferenceFoods.groups(),
        foods = Map.get(by_group, group),
        foods != nil,
        do: {group, foods}
  end

  defp note_targets(nil), do: []
  defp note_targets(summary), do: summary.love ++ summary.try

  defp mark("love"), do: "♥"
  defp mark("try"), do: "?"
  defp mark("never"), do: "✕"

  defp mark_class("love"), do: "font-semibold text-basil"
  defp mark_class("never"), do: "text-paprika"
  defp mark_class(_), do: "font-bold"

  @doc """
  Loved foods that a client's condition says to avoid: `%{food_id => [condition
  name]}`. `condition_avoids` is `[{condition name, [ingredient name]}]`; a food
  conflicts when one of its match terms starts a word of an avoided ingredient.
  """
  def conflicts(nil, _condition_avoids), do: %{}

  def conflicts(summary, condition_avoids) do
    for food <- summary.love,
        names = conflicting_conditions(food, condition_avoids),
        names != [],
        into: %{},
        do: {food.id, names}
  end

  defp conflicting_conditions(food, condition_avoids) do
    patterns =
      Enum.map(food.match_terms, &Regex.compile!("(?<![\\p{L}])" <> Regex.escape(&1), "iu"))

    for {condition, ingredient_names} <- condition_avoids,
        Enum.any?(ingredient_names, fn name -> Enum.any?(patterns, &Regex.match?(&1, name)) end),
        uniq: true,
        do: condition
  end

  # ── Labels shared with the nutritionist card ────────────────────────────────

  @doc "Readable kitchen line (\"≤ 20 min · tight budget · partner cooks\") or nil."
  def kitchen_text(summary) do
    parts =
      [
        case summary.cooking_time do
          "quick" -> gettext("≤ 20 min to cook")
          "normal" -> gettext("≤ 45 min to cook")
          "any" -> gettext("no time limit")
          _ -> nil
        end,
        case summary.budget do
          "tight" -> gettext("tight budget")
          "normal" -> gettext("normal budget")
          "flexible" -> gettext("flexible budget")
          _ -> nil
        end,
        case summary.who_cooks do
          "me" -> gettext("cooks themselves")
          "partner" -> gettext("partner cooks")
          "family" -> gettext("a family member cooks")
          "rarely" -> gettext("rarely cooks")
          _ -> nil
        end
      ]
      |> Enum.reject(&is_nil/1)

    if parts == [], do: nil, else: Enum.join(parts, " · ")
  end

  @doc "Readable fasting practice."
  def fasting_text("wed_fri"), do: gettext("Wednesdays & Fridays")
  def fasting_text("periods"), do: gettext("Fasting periods")
  def fasting_text("all"), do: gettext("Wednesdays & Fridays and fasting periods")
  def fasting_text(_), do: nil
end
