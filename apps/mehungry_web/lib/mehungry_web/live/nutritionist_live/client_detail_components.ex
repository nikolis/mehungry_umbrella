defmodule MehungryWeb.NutritionistLive.ClientDetailComponents do
  @moduledoc """
  Presentational function components for the nutritionist **client file**
  (`MehungryWeb.NutritionistLive.ClientDetail`).

  The LiveView owns all data, events and computation; this module owns the
  markup. It follows the warm `ink`/`parchment`/`basil`/`paprika` design system
  (`docs/implementation/infrastructure/design_system.md`): every surface is a
  `<.panel_card>`, every control an `<.action>`, every glyph an `<.icon>`, and
  the one `:primary` action on a tab is its next clinical step (Log visit on
  Overview, Approve on a pending AI draft); View Plan in the header is secondary. `basil` is reserved for data, never a button.

  Layout zones, top to bottom: header → summary strip → progress → a two-column
  workspace (clinical record / communication + planning) → collapsed history.
  """
  use MehungryWeb, :html

  alias Phoenix.LiveView.JS
  alias Mehungry.Professionals.DietaryHistory.Fields
  alias MehungryWeb.AnthropometricLabels
  alias MehungryWeb.DietaryHistory.Labels
  alias MehungryWeb.MeasurementChart

  # ── Zone 0: header ──────────────────────────────────────────────────────────────

  attr(:client, :any, required: true)
  attr(:client_name, :string, required: true, doc: "`MehungryWeb.ClientNames.name/2`")
  attr(:client_id, :any, required: true)
  attr(:unread_count, :integer, default: 0)
  attr(:conditions, :list, default: [])
  attr(:dietary_phase, :string, default: nil)
  attr(:claim_link, :string, default: nil, doc: "a just-made link for a client with no login")
  attr(:nameless, :boolean, default: false, doc: "no name on the file or the account (9-F)")

  attr(:next_step, :atom,
    default: :open_plan,
    doc: ":send_link | :log_visit | :review_draft | :send_plan | :open_plan (8-H)"
  )

  attr(:plan_href, :string, default: nil, doc: "the Plan, on the week in question")

  def client_header(assigns) do
    assigns =
      assigns
      |> assign(:connected?, not Mehungry.Accounts.managed_unclaimed?(assigns.client))
      |> assign(:email, MehungryWeb.ClientNames.email(assigns.client))

    ~H"""
    <MehungryWeb.NutritionistNav.breadcrumbs
      class="mb-3"
      items={[
        {gettext("Clients"), ~p"/nutritionist/clients"},
        {@client_name, nil}
      ]}
    />
    <div class="flex flex-wrap items-center gap-4 mb-6">
      <%= if @client.profile_pic do %>
        <img src={@client.profile_pic} alt="" class="w-12 h-12 rounded-full object-cover shrink-0" />
      <% else %>
        <.avatar name={@client_name} email={@email} />
      <% end %>

      <div class="min-w-0">
        <%!-- A client with no name (9-F) is not headed by their email: the
             email is shown small, with a way to add the name. --%>
        <%= if @nameless do %>
          <h1 class="text-lg font-display font-semibold text-parchment-dim truncate">
            {@email || @client_name}
          </h1>
          <button
            type="button"
            id="client-name-missing"
            phx-click="edit_client_details"
            class="mt-0.5 inline-flex items-center gap-1 rounded-full border border-status-warn/50 bg-status-warn/10 px-2 py-0.5 text-xs font-medium text-status-warn hover:bg-status-warn/20"
          >
            <.icon name="hero-exclamation-triangle" class="w-3.5 h-3.5" />
            {gettext("No name · Add")}
          </button>
        <% else %>
          <h1 class="text-2xl font-display font-bold text-parchment truncate">
            {@client_name}
          </h1>
        <% end %>
        <%!-- One connection status (5-D). A client created by the nutritionist
             has no login yet, only an internal placeholder address — never
             shown; the next step is to send them their link. --%>
        <p
          id="client-connection"
          class="flex flex-wrap items-center gap-x-2 gap-y-1 text-sm text-parchment-dim"
        >
          <%= if @connected? do %>
            <span class="inline-flex items-center gap-1 text-basil">
              <.icon name="hero-check-circle" class="w-4 h-4" /> {gettext("Connected")}
            </span>
            <span :if={@email && !@nameless} class="truncate">· {@email}</span>
          <% else %>
            <span class="inline-flex items-center gap-1 text-status-warn">
              <.icon name="hero-clock" class="w-4 h-4" />
              {gettext("Not connected yet — can't see plans or messages")}
            </span>
          <% end %>
        </p>
        <div
          :if={@claim_link}
          id="client-claim-link"
          class="mt-2 flex max-w-xl flex-wrap items-center gap-2"
        >
          <input
            type="text"
            readonly
            value={@claim_link}
            onclick="this.select()"
            aria-label={gettext("Link for the client")}
            class="min-w-0 flex-1 rounded-lg border border-ink-panel2 bg-ink-panel2 px-3 py-1.5 text-sm text-parchment"
          />
          <.copy_button id="copy-client-claim-link" text={@claim_link} />
          <p class="basis-full text-xs text-parchment-dim">
            {gettext(
              "Send this to your client. Opening it, they set their own email and password and see the plans and messages you have for them. Links you sent before keep working."
            )}
            <button
              id="reset-claim-links"
              type="button"
              phx-click="reset_claim_links"
              data-confirm={
                gettext(
                  "Links you sent before will stop working, and the client will need this new one. Continue?"
                )
              }
              class="underline underline-offset-2 hover:text-parchment"
            >
              {gettext("Sent one to the wrong person? Cancel earlier links")}
            </button>
          </p>
        </div>
        <%!-- The diagnoses and the dietary phase, on every tab (P2-06); edited
             on the Record tab. --%>
        <div
          :if={@conditions != [] or @dietary_phase}
          id="client-header-conditions"
          class="flex flex-wrap items-center gap-1.5 mt-1.5"
        >
          <.link
            :for={condition <- @conditions}
            patch={~p"/nutritionist/clients/#{@client_id}?tab=record"}
            class="text-xs px-2 py-0.5 rounded-full bg-ink-panel2 text-parchment hover:bg-ink-panel2/70"
          >
            {condition.name}
            <span :if={condition.icd10_code} class="text-parchment-dim tabular-nums">
              {condition.icd10_code}
            </span>
          </.link>
          <span
            :if={@dietary_phase}
            class="text-xs px-2 py-0.5 rounded-full border border-ink-panel2 text-parchment-dim"
          >
            {dietary_phase_label(@dietary_phase)}
          </span>
        </div>
      </div>

      <div class="ml-auto flex flex-wrap items-center gap-2">
        <.link
          :if={@unread_count > 0}
          patch={~p"/nutritionist/clients/#{@client_id}?#{[tab: "messages"]}"}
          class="inline-flex items-center gap-1.5 px-3 py-1 rounded-full bg-paprika/15 text-paprika-soft text-xs font-semibold hover:bg-paprika/25"
        >
          <.icon name="hero-chat-bubble-left-right" class="w-3.5 h-3.5" />
          {ngettext("%{count} unread message", "%{count} unread messages", @unread_count,
            count: @unread_count
          )}
        </.link>
        <%!-- The one next step, from the client's state (8-H); on a phone too. --%>
        <.next_step_button step={@next_step} plan_href={@plan_href} client_id={@client_id} />
        <%!-- Everything else is one menu (5-H; on every width since 9-F), so
             the next step is the header's only filled button. --%>
        <details id="client-actions-menu" class="relative">
          <summary class="list-none [&::-webkit-details-marker]:hidden inline-flex items-center gap-1 rounded-lg border border-ink-panel2 px-3 py-1.5 text-sm text-parchment cursor-pointer">
            {gettext("Actions")} <.icon name="hero-chevron-down" class="w-4 h-4" />
          </summary>
          <div class="absolute right-0 z-20 mt-1 w-56 rounded-lg border border-ink-panel2 bg-ink-panel shadow-lg py-1">
            <a
              href={"/nutritionist/clients/#{@client_id}/plan"}
              class="flex items-center gap-2 px-3 py-2 text-sm text-parchment hover:bg-ink-panel2"
            >
              <.icon name="hero-calendar-days" class="w-4 h-4" /> {gettext("Plan")}
            </a>
            <a
              href={"/nutritionist/appointments?client_id=#{@client_id}"}
              class="flex items-center gap-2 px-3 py-2 text-sm text-parchment hover:bg-ink-panel2"
            >
              <.icon name="hero-clock" class="w-4 h-4" /> {gettext("Schedule Appointment")}
            </a>
            <a
              id="view-as-client"
              href={~p"/nutritionist/clients/#{@client_id}/client-view"}
              class="flex items-center gap-2 px-3 py-2 text-sm text-parchment hover:bg-ink-panel2"
            >
              <.icon name="hero-eye" class="w-4 h-4" /> {gettext("View as client")}
            </a>
            <button
              type="button"
              id="edit-client-details"
              phx-click="edit_client_details"
              class="w-full flex items-center gap-2 px-3 py-2 text-sm text-parchment hover:bg-ink-panel2 text-left"
            >
              <.icon name="hero-pencil-square" class="w-4 h-4" /> {gettext("Edit details")}
            </button>
          </div>
        </details>
      </div>
    </div>
    """
  end

  attr(:step, :atom, required: true)
  attr(:plan_href, :string, default: nil)
  attr(:client_id, :any, required: true)

  defp next_step_button(%{step: :send_link} = assigns) do
    ~H"""
    <.action id="get-claim-link" size={:sm} phx-click="get_claim_link">
      <.icon name="hero-link" class="w-4 h-4" /> {gettext("Send their link")}
    </.action>
    """
  end

  defp next_step_button(%{step: :add_name} = assigns) do
    ~H"""
    <.action id="next-step" size={:sm} phx-click="edit_client_details">
      <.icon name="hero-user" class="w-4 h-4" /> {gettext("Add their name")}
    </.action>
    """
  end

  defp next_step_button(%{step: :confirm_allergies} = assigns) do
    ~H"""
    <.action
      id="next-step"
      size={:sm}
      href={"/nutritionist/clients/#{@client_id}?tab=overview#allergy-suggestions"}
    >
      <.icon name="hero-exclamation-triangle" class="w-4 h-4" /> {gettext("Confirm allergies")}
    </.action>
    """
  end

  defp next_step_button(%{step: :book_visit} = assigns) do
    ~H"""
    <.action id="next-step" size={:sm} href={"/nutritionist/appointments?client_id=#{@client_id}"}>
      <.icon name="hero-calendar" class="w-4 h-4" /> {gettext("Book a first visit")}
    </.action>
    """
  end

  defp next_step_button(%{step: :log_visit} = assigns) do
    ~H"""
    <.action id="next-step" size={:sm} phx-click="new_visit">
      <.icon name="hero-clipboard-document-list" class="w-4 h-4" /> {gettext("Log a visit")}
    </.action>
    """
  end

  defp next_step_button(assigns) do
    assigns =
      assign(assigns,
        href: assigns.plan_href || "/nutritionist/clients/#{assigns.client_id}/plan"
      )

    ~H"""
    <.action id="next-step" size={:sm} navigate={@href}>
      <.icon name={next_step_icon(@step)} class="w-4 h-4" /> {next_step_label(@step)}
    </.action>
    """
  end

  defp next_step_label(:review_draft), do: gettext("Review draft")
  defp next_step_label(:send_plan), do: gettext("Send the plan")
  defp next_step_label(_), do: gettext("Open the plan")

  defp next_step_icon(:review_draft), do: "hero-sparkles"
  defp next_step_icon(:send_plan), do: "hero-paper-airplane"
  defp next_step_icon(_), do: "hero-calendar-days"

  # ── Tab bar ───────────────────────────────────────────────────────────────────────

  attr(:tab, :string, required: true)
  attr(:client_id, :any, required: true)
  attr(:unread_count, :integer, default: 0)

  @tabs [
    {"overview", "hero-squares-2x2"},
    {"record", "hero-clipboard-document-list"},
    {"messages", "hero-chat-bubble-left-right"},
    {"planning", "hero-clipboard-document-check"},
    {"timeline", "hero-clock"}
  ]

  # Each tab is one of the nutritionist's jobs. `patch` keeps it a URL so back /
  # forward / deep-links work; the Messages tab carries the unread badge.
  def client_tabs(assigns) do
    assigns = assign(assigns, :tabs, @tabs)

    ~H"""
    <div class="border-b border-ink-panel2 mb-6">
      <%!-- overflow-y-hidden: overflow-x alone makes the y axis scroll too, which
           showed a stray scrollbar beside the tabs (worklist 3-C 2). --%>
      <%!-- On a phone, all five tabs in one row (icon over label), so every tab —
           Timeline included — is in view without scrolling sideways (5-H; five
           since D-10). Each takes the width its label needs plus a share of
           what is left ("Επισκόπηση" was cut in five equal columns at 360 px);
           a label is cut only if the row would otherwise be too wide. --%>
      <nav
        class="flex sm:gap-1 overflow-x-auto overflow-y-hidden [scrollbar-width:none] [&::-webkit-scrollbar]:hidden"
        aria-label={gettext("Client sections")}
      >
        <.link
          :for={{key, icon} <- @tabs}
          patch={~p"/nutritionist/clients/#{@client_id}?#{[tab: key]}"}
          aria-current={@tab == key && "page"}
          class={[
            "relative flex-auto min-w-0 sm:flex-none inline-flex flex-col sm:flex-row items-center justify-center gap-0.5 sm:gap-2 rounded-t-lg px-0.5 sm:px-4 py-2 sm:py-2.5 text-[11px] sm:text-sm font-medium border-b-2 -mb-px transition-colors motion-reduce:transition-none focus-visible:outline focus-visible:outline-2 focus-visible:outline-paprika",
            if(@tab == key,
              do: "border-basil text-parchment",
              else: "border-transparent text-parchment-dim hover:text-parchment"
            )
          ]}
        >
          <.icon name={icon} class="w-4 h-4 flex-shrink-0" />
          <span class="min-w-0 max-w-full truncate">{tab_label(key)}</span>
          <span
            :if={key == "messages" and @unread_count > 0}
            class="absolute top-0.5 right-1 sm:static inline-flex items-center justify-center min-w-[1.25rem] h-5 px-1.5 rounded-full bg-paprika text-ink text-xs font-bold tabular-nums"
          >
            {@unread_count}
          </span>
        </.link>
      </nav>
    </div>
    """
  end

  defp tab_label("overview"), do: gettext("Overview")
  defp tab_label("record"), do: gettext("Record")
  defp tab_label("messages"), do: gettext("Messages")
  defp tab_label("planning"), do: gettext("Plan")
  defp tab_label("timeline"), do: gettext("Timeline")

  # ── Session ribbon — the "you have X shortly" prep strip ────────────────────────────

  attr(:next_session, :any, default: nil)
  attr(:summary, :map, required: true)
  attr(:tz, :string, default: nil)
  attr(:client_tz, :string, default: nil, doc: "the client's zone when known (10-D)")
  attr(:client_id, :any, required: true)

  # Opens the Overview when there's an appointment within the window: the whole
  # prep job compressed to one glance — when, what kind, what was agreed last
  # time, and the button to log the visit. No appointment → nothing renders.
  def session_ribbon(assigns) do
    ~H"""
    <div
      :if={@next_session}
      class="mb-6 rounded-xl border border-paprika/40 bg-paprika/10 border-l-4 border-l-paprika p-4 flex flex-wrap items-center gap-x-6 gap-y-2"
    >
      <div class="min-w-0">
        <p class="text-xs uppercase tracking-wide font-semibold text-paprika-soft inline-flex items-center gap-1.5">
          <.icon name="hero-clock" class="w-3.5 h-3.5" /> {session_when(
            @next_session.scheduled_at,
            @tz
          )}
        </p>
        <p class="text-parchment font-medium truncate">
          {MehungryWeb.SessionTitle.for_professional(@next_session)}
          <span class="text-parchment-dim font-normal">· {appointment_modality(@next_session)}</span>
        </p>
        <p
          :if={MehungryWeb.ClientClock.note(@next_session.scheduled_at, @tz, @client_tz)}
          class="text-xs text-parchment-dim"
        >
          {MehungryWeb.ClientClock.note(@next_session.scheduled_at, @tz, @client_tz)}
        </p>
      </div>

      <div :if={@summary.last_visit} class="min-w-0 text-sm">
        <span class="text-parchment-dim">{gettext("Last time")}:</span>
        <span class="text-parchment">
          {if @summary.last_visit.visit_date,
            do: MehungryWeb.DateFmt.strftime(@summary.last_visit.visit_date, "%b %d"),
            else: "—"}
        </span>
        <span :if={present?(@summary.next_steps)} class="text-parchment-dim">
          — "<span class="text-parchment italic">{@summary.next_steps}</span>"
        </span>
      </div>

      <.action variant={:primary} size={:sm} phx-click="new_visit" class="ml-auto whitespace-nowrap">
        <.icon name="hero-plus" class="w-4 h-4" /> {gettext("Log visit")}
      </.action>
    </div>
    """
  end

  # "Today 14:00" / "Tomorrow 09:30" / "Thu, Mar 12 · 10:00" from a naive UTC
  # stamp, on the nutritionist's local wall clock (`tz`).
  defp session_when(%NaiveDateTime{} = at, tz) do
    local = MehungryWeb.LocalTime.local_dt(at, tz)
    date = DateTime.to_date(local)
    today = MehungryWeb.LocalTime.today(tz)
    time = MehungryWeb.DateFmt.strftime(local, "%H:%M")

    cond do
      date == today -> gettext("Today %{time}", time: time)
      date == Date.add(today, 1) -> gettext("Tomorrow %{time}", time: time)
      true -> "#{MehungryWeb.DateFmt.strftime(local, "%a, %b %d")} · #{time}"
    end
  end

  defp session_when(_, _tz), do: nil

  # Appointments carry no modality column — one with a meeting link is online.
  defp appointment_modality(%{meeting_url: url}) when is_binary(url) and url != "",
    do: gettext("Online")

  defp appointment_modality(_), do: gettext("In person")

  # ── Zone 1: at-a-glance summary strip ─────────────────────────────────────────────

  attr(:summary, :map, required: true)
  attr(:goal_editing?, :boolean, default: false)
  attr(:target_editing?, :boolean, default: false)
  # The file's daily nutrient limits — the Energy card warns when a macro
  # target sits outside them (C-8).
  attr(:nutrient_limits, :map, default: %{})

  def client_summary(assigns) do
    assigns =
      assigns
      |> assign(:reference_items, reference_items(assigns.summary.intake))
      |> assign_energy(assigns.summary.intake)
      |> assign_macro_targets(assigns.summary.intake)

    ~H"""
    <div class="mb-6">
      <div class="grid grid-cols-2 sm:grid-cols-3 xl:grid-cols-5 gap-2.5">
        <!-- Goal — edits inline; one sentence shouldn't open the whole intake form -->
        <div class="bg-ink-panel border border-ink-panel2 rounded-xl p-3 flex flex-col gap-0.5">
          <span class="text-xs uppercase tracking-wide font-semibold text-parchment-dim inline-flex items-center gap-1">
            <.icon name="hero-flag" class="w-3 h-3 text-paprika" /> {gettext("Goal")}
          </span>
          <%= cond do %>
            <% @goal_editing? -> %>
              <form phx-submit="save_goal" class="flex items-center gap-1 mt-0.5">
                <input
                  type="text"
                  name="goal"
                  value={@summary.goal}
                  autofocus
                  aria-label={gettext("Goal")}
                  class="w-full min-w-0 bg-ink border border-ink-panel2 rounded-lg px-2 py-1 text-parchment text-xs focus:outline-none focus:border-paprika"
                />
                <button
                  type="submit"
                  aria-label={gettext("Save goal")}
                  class="text-basil hover:text-parchment shrink-0"
                >
                  <.icon name="hero-check" class="w-4 h-4" />
                </button>
                <button
                  type="button"
                  phx-click="cancel_goal"
                  aria-label={gettext("Cancel")}
                  class="text-parchment-dim hover:text-parchment shrink-0"
                >
                  <.icon name="hero-x-mark" class="w-4 h-4" />
                </button>
              </form>
            <% present?(@summary.goal) -> %>
              <button
                type="button"
                phx-click="edit_goal"
                title={gettext("Edit goal")}
                class="text-left group/goal"
              >
                <span class="text-parchment text-sm font-medium leading-snug line-clamp-2">
                  {@summary.goal}
                  <.icon
                    name="hero-pencil"
                    class="w-3 h-3 inline text-parchment-dim opacity-0 group-hover/goal:opacity-100"
                  />
                </span>
              </button>
            <% true -> %>
              <.action
                variant={:ghost}
                size={:sm}
                phx-click="edit_goal"
                class="self-start px-0 mt-0.5"
              >
                {gettext("Set a goal")}
              </.action>
          <% end %>
        </div>

        <!-- BMI with healthy-band dot -->
        <div class="bg-ink-panel border border-ink-panel2 rounded-xl p-3 flex flex-col gap-0.5">
          <span class="text-xs uppercase tracking-wide font-semibold text-parchment-dim">
            {if @summary[:pregnancy], do: gettext("Pregnancy"), else: gettext("BMI")}
          </span>
          <%= cond do %>
            <% @summary[:pregnancy] -> %>
              <.pregnancy_card
                pregnancy={@summary.pregnancy}
                phase={@summary[:dietary_phase]}
              />
            <% match?(%{stage: :unsupported}, @summary[:growth]) -> %>
              <span id="growth-unsupported" class="text-parchment-dim text-xs leading-snug">
                {gettext("Under 2 years: not supported. No figures are computed.")}
              </span>
            <% match?(%{stage: :child}, @summary[:growth]) and @summary.bmi -> %>
              <.child_bmi bmi={@summary.bmi} growth={@summary.growth} />
            <% @summary.bmi -> %>
              <span class="text-xl font-semibold text-basil leading-tight tabular-nums">
                {MehungryWeb.NumFmt.num(@summary.bmi)}
              </span>
              <% class = Mehungry.Professionals.Anthropometrics.bmi_class(@summary.bmi) %>
              <.status_badge
                :if={class}
                tone={bmi_class_tone(class)}
                icon={bmi_class_icon(class)}
                class="self-start mt-0.5"
              >
                {bmi_class_label(class)}
              </.status_badge>
            <% true -> %>
              <span class="text-parchment-dim text-sm">—</span>
          <% end %>
        </div>

        <!-- Energy: the prescribed target leads when the nutritionist set one
             (their choice to differ from TDEE); otherwise TDEE leads. Edits inline. -->
        <div class="bg-ink-panel border border-ink-panel2 rounded-xl p-3 flex flex-col gap-0.5">
          <span class="text-xs uppercase tracking-wide font-semibold text-parchment-dim">
            {gettext("Energy")}
          </span>
          <%= cond do %>
            <% @target_editing? -> %>
              <%!-- One form: the kcal target and the macro split (C-8) save together. --%>
              <form
                id="energy-target-form"
                phx-submit="save_target"
                class="flex flex-col gap-1 mt-0.5"
              >
                <div class="flex items-center gap-1">
                  <input
                    type="number"
                    name="target_kcal"
                    value={@target_kcal}
                    placeholder={@tdee_kcal}
                    min="1"
                    max="19999"
                    step="1"
                    autofocus
                    aria-label={gettext("Daily calorie target (kcal)")}
                    class="w-full min-w-0 bg-ink border border-ink-panel2 rounded-lg px-2 py-1 text-parchment text-xs tabular-nums focus:outline-none focus:border-paprika"
                  />
                  <button
                    type="submit"
                    aria-label={gettext("Save calorie target")}
                    class="text-basil hover:text-parchment shrink-0"
                  >
                    <.icon name="hero-check" class="w-4 h-4" />
                  </button>
                  <button
                    type="button"
                    phx-click="cancel_target"
                    aria-label={gettext("Cancel")}
                    class="text-parchment-dim hover:text-parchment shrink-0"
                  >
                    <.icon name="hero-x-mark" class="w-4 h-4" />
                  </button>
                </div>
                <span class="text-parchment-dim text-xs">
                  {if @child?,
                    do: gettext("A child's plan needs a target you set"),
                    else: gettext("Leave empty to plan to TDEE")}
                </span>
                <div class="grid grid-cols-3 gap-1">
                  <label
                    :for={
                      {name, letter, label, value} <- [
                        {"target_protein_pct", gettext("P %"), gettext("Protein (% of energy)"),
                         @macro_split && @macro_split.protein_pct},
                        {"target_carbs_pct", gettext("C %"), gettext("Carbohydrate (% of energy)"),
                         @macro_split && @macro_split.carbs_pct},
                        {"target_fat_pct", gettext("F %"), gettext("Fat (% of energy)"),
                         @macro_split && @macro_split.fat_pct}
                      ]
                    }
                    class="flex flex-col gap-0.5 min-w-0 text-xs text-parchment-dim"
                  >
                    <span>{letter}</span>
                    <input
                      type="number"
                      name={name}
                      value={value}
                      min="1"
                      max="98"
                      step="1"
                      aria-label={label}
                      class="w-full min-w-0 bg-ink border border-ink-panel2 rounded-lg px-2 py-1 text-parchment text-xs tabular-nums focus:outline-none focus:border-paprika"
                    />
                  </label>
                </div>
                <span class="text-parchment-dim text-xs leading-snug">
                  {gettext(
                    "Protein, carbohydrate, fat as % of energy. Leave all three empty for no macro target."
                  )}
                </span>
              </form>
            <% @target_kcal -> %>
              <button
                type="button"
                phx-click="edit_target"
                title={gettext("Edit calorie target")}
                class="text-left group/target"
              >
                <span class="text-xl text-parchment leading-tight tabular-nums">
                  {@target_kcal}
                  <span class="text-xs text-parchment-dim ml-0.5 font-sans">
                    {gettext("kcal target")}
                  </span>
                  <.icon
                    name="hero-pencil"
                    class="w-3 h-3 inline text-parchment-dim opacity-0 group-hover/target:opacity-100"
                  />
                </span>
              </button>
              <span :if={@tdee_kcal} class="text-parchment-dim text-xs tabular-nums">
                {cond do
                  @child? -> gettext("EER %{kcal} kcal", kcal: @tdee_kcal)
                  @pregnant? -> gettext("Need in pregnancy %{kcal} kcal", kcal: @tdee_kcal)
                  true -> gettext("TDEE %{kcal} kcal", kcal: @tdee_kcal)
                end}
                <span :if={@target_delta}>({@target_delta})</span>
              </span>
              <.pregnancy_energy
                :if={@pregnant? or @pregnancy_extra > 0}
                base={@base_tdee_kcal}
                extra={@pregnancy_extra}
                trimester={@pregnancy_trimester}
              />
              <%!-- A target below the energy need in pregnancy (9-A) is said in
                   words, not only as a signed number: the plan range comes
                   from the target, so every planned day sits under the need. --%>
              <span
                :if={@pregnant? and is_integer(@tdee_kcal) and @target_kcal < @tdee_kcal}
                id="pregnancy-target-warning"
                class="text-status-warn text-xs leading-snug"
              >
                {gettext(
                  "The target is %{kcal} kcal below the energy need in pregnancy (%{need} kcal), and so is the plan range. No energy deficit is advised in pregnancy.",
                  kcal: @tdee_kcal - @target_kcal,
                  need: @tdee_kcal
                )}
              </span>
              <.plan_range band={@calorie_band} />
              <.macro_split daily={@macro_daily} warnings={@macro_warnings} />
            <% true -> %>
              <span
                :if={@tdee_kcal}
                class="text-xl text-parchment leading-tight tabular-nums"
              >
                {@tdee_kcal}
                <span class="text-xs text-parchment-dim ml-0.5 font-sans">
                  {cond do
                    @child? -> gettext("kcal EER")
                    @pregnant? -> gettext("kcal in pregnancy")
                    true -> gettext("kcal TDEE")
                  end}
                </span>
              </span>
              <span :if={@child? and @tdee_kcal} class="text-parchment-dim text-xs">
                {if @child_equation == :overweight,
                  do: gettext("IOM 2005, overweight equation (weight maintenance)"),
                  else: gettext("IOM 2005, with the energy for growth")}
              </span>
              <.pregnancy_energy
                :if={@pregnant? or @pregnancy_extra > 0}
                base={@base_tdee_kcal}
                extra={@pregnancy_extra}
                trimester={@pregnancy_trimester}
              />
              <span :if={@bmr_kcal} class="text-parchment-dim text-xs tabular-nums">
                {gettext("BMR %{kcal} kcal", kcal: @bmr_kcal)}
              </span>
              <%!-- A child: no computed range, no deficit (8-F). --%>
              <span
                :if={@child?}
                id="child-energy-note"
                class="text-parchment-dim text-xs leading-snug"
              >
                {gettext(
                  "Weight maintenance while growing. Set a kcal target to plan or draft with AI."
                )}
              </span>
              <.plan_range band={@calorie_band} />
              <.macro_split daily={@macro_daily} warnings={@macro_warnings} />
              <.action
                variant={:ghost}
                size={:sm}
                phx-click="edit_target"
                class="self-start px-0 mt-0.5"
              >
                {gettext("Set a target")}
              </.action>
          <% end %>
        </div>

        <!-- Last visit -->
        <div class="bg-ink-panel border border-ink-panel2 rounded-xl p-3 flex flex-col gap-0.5">
          <span class="text-xs uppercase tracking-wide font-semibold text-parchment-dim">
            {gettext("Last visit")}
          </span>
          <%= if @summary.last_visit do %>
            <span class="text-parchment text-sm font-medium">
              {if @summary.last_visit.visit_date,
                do: MehungryWeb.DateFmt.strftime(@summary.last_visit.visit_date, "%b %d, %Y"),
                else: "—"}
            </span>
            <span class="text-parchment-dim text-xs">{modality_label(@summary.last_visit.modality)}</span>
          <% else %>
            <span class="text-parchment-dim text-sm">{gettext("No visits yet")}</span>
          <% end %>
        </div>

        <!-- Next steps — the to-do agreed at the last visit, surfaced for prep -->
        <div class="bg-ink-panel border border-ink-panel2 rounded-xl p-3 flex flex-col gap-0.5">
          <span class="text-xs uppercase tracking-wide font-semibold text-parchment-dim inline-flex items-center gap-1">
            <.icon name="hero-arrow-right-circle" class="w-3 h-3 text-paprika" /> {gettext(
              "Next steps"
            )}
          </span>
          <%= if present?(@summary.next_steps) do %>
            <span
              class="text-parchment text-sm font-medium leading-snug line-clamp-2"
              title={@summary.next_steps}
            >
              {@summary.next_steps}
            </span>
          <% else %>
            <span class="text-parchment-dim text-sm">
              {if @summary.last_visit, do: gettext("Nothing recorded"), else: "—"}
            </span>
          <% end %>
        </div>
      </div>

      <!-- Reference values from the latest intake -->
      <div
        :if={@reference_items != []}
        class="flex flex-wrap gap-x-4 gap-y-1 mt-2.5 px-1 text-xs text-parchment-dim"
      >
        <span :for={{label, value} <- @reference_items} class="whitespace-nowrap">
          {label} <span class="text-parchment font-medium tabular-nums">{value}</span>
        </span>
      </div>
    </div>
    """
  end

  # The Energy card's figures from the latest intake (all nil without one), plus
  # the signed gap between the prescribed target and TDEE ("−400 kcal").
  defp assign_energy(assigns, intake) do
    target = intake && intake.target_kcal
    tdee = intake && intake.tdee_kcal

    # In pregnancy (9-A) the energy need is the TDEE plus the trimester's
    # extra (IOM 2005), and a prescribed target is compared with that — not
    # with the non-pregnant TDEE, which read as a deficit.
    pregnant? = Mehungry.Professionals.Pregnancy.pregnant?(intake)
    extra = if pregnant? or (intake && intake.breastfeeding), do: pregnancy_extra(intake), else: 0
    need = if is_integer(tdee), do: tdee + extra, else: tdee

    assigns
    |> assign(:child?, Mehungry.Professionals.Paediatrics.paediatric?(intake && intake.age))
    # Which IOM equation a child's EER comes from (10-C), said on the card.
    |> assign(
      :child_equation,
      intake &&
        Mehungry.Professionals.Paediatrics.eer_equation(
          intake.sex,
          intake.age,
          (is_number(intake.weight_kg) and is_number(intake.height_m) and intake.height_m > 0) &&
            intake.weight_kg / (intake.height_m * intake.height_m)
        )
    )
    |> assign(:pregnant?, pregnant?)
    |> assign(:pregnancy_extra, extra)
    |> assign(:pregnancy_trimester, pregnant? && pregnancy_trimester(intake))
    |> assign(:target_kcal, target)
    |> assign(:tdee_kcal, need)
    |> assign(:base_tdee_kcal, tdee)
    |> assign(:bmr_kcal, intake && intake.bmr_kcal)
    |> assign(:target_delta, target_delta(target, need))
    |> assign(:calorie_band, Mehungry.Professionals.CalorieBand.band(intake))
  end

  # The macro split on the intake (C-8) and its grams at the aim of the card's
  # own range, so the grams match the range printed on the same card.
  defp assign_macro_targets(assigns, intake) do
    split = Mehungry.Professionals.MacroTargets.split(intake)
    daily = Mehungry.Professionals.MacroTargets.daily(split, assigns.calorie_band)

    assigns
    |> assign(:macro_split, split)
    |> assign(:macro_daily, daily)
    |> assign(:macro_warnings, macro_limit_warnings(daily, assigns.nutrient_limits, intake))
  end

  # A target outside the file's own daily limits (CKD protein range, GDM
  # carbohydrate floor) is said; nothing is blocked.
  defp macro_limit_warnings(%{protein: %{g: pg}, carbs: %{g: cg}}, limits, intake)
       when is_integer(pg) and is_integer(cg) do
    if Mehungry.Professionals.NutrientLimits.active?(limits) do
      daily =
        Mehungry.Professionals.NutrientLimits.daily(
          limits,
          MehungryWeb.NutrientLimitLines.weight(intake)
        )

      protein =
        case daily.protein do
          {lo, hi} when pg > hi ->
            [
              gettext(
                "The protein target (%{g} g) is above this file's protein limit (%{lo}–%{hi} g).",
                g: pg,
                lo: lo,
                hi: hi
              )
            ]

          _ ->
            []
        end

      carbs =
        case daily.carbs do
          {:min, min} when cg < min ->
            [
              gettext("The carbohydrate target (%{g} g) is below this file's minimum (%{min} g).",
                g: cg,
                min: MehungryWeb.NumFmt.num(min)
              )
            ]

          _ ->
            []
        end

      protein ++ carbs
    else
      []
    end
  end

  defp macro_limit_warnings(_daily, _limits, _intake), do: []

  attr(:daily, :any, default: nil)
  attr(:warnings, :list, default: [])

  # The macro targets under the plan range: the split and, with a range to aim
  # at, the grams it comes to.
  defp macro_split(assigns) do
    ~H"""
    <span :if={@daily} id="macro-targets" class="text-parchment-dim text-xs tabular-nums">
      {gettext("P %{p}% · C %{c}% · F %{f}%",
        p: @daily.protein.pct,
        c: @daily.carbs.pct,
        f: @daily.fat.pct
      )}
      <span :if={@daily.kcal} class="block">
        {gettext("%{p} · %{c} · %{f} g at %{kcal} kcal",
          p: @daily.protein.g,
          c: @daily.carbs.g,
          f: @daily.fat.g,
          kcal: @daily.kcal
        )}
      </span>
    </span>
    <span
      :if={@warnings != []}
      id="macro-limit-warning"
      class="text-status-warn text-xs leading-snug"
    >
      <span :for={w <- @warnings} class="block">{w}</span>
    </span>
    """
  end

  defp pregnancy_extra(intake),
    do: Mehungry.Professionals.Pregnancy.extra_kcal(intake, Date.utc_today())

  defp pregnancy_trimester(intake) do
    case Mehungry.Professionals.Pregnancy.current_weeks(intake, Date.utc_today()) do
      nil -> intake.pregnancy_trimester
      weeks -> Mehungry.Professionals.Pregnancy.trimester(weeks)
    end
  end

  attr(:band, :any, default: nil)

  # The range an AI draft's days must land in, with what it is based on — so the
  # nutritionist sees the number the planner will be held to before drafting.
  defp plan_range(assigns) do
    ~H"""
    <span :if={@band} class="text-parchment-dim text-xs tabular-nums">
      {gettext("Plan range %{min}–%{max} kcal", min: @band.min, max: @band.max)}
      <span :if={band_basis_label(@band.basis)}>· {band_basis_label(@band.basis)}</span>
    </span>
    """
  end

  defp band_basis_label(:goal_lose), do: gettext("lose")
  defp band_basis_label(:goal_gain), do: gettext("gain")
  defp band_basis_label(:goal_maintain), do: gettext("maintain")
  defp band_basis_label(:goal_pregnancy), do: gettext("pregnancy")
  defp band_basis_label(_), do: nil

  defp target_delta(target, tdee) when is_integer(target) and is_integer(tdee) do
    case target - tdee do
      0 -> nil
      d when d > 0 -> "+#{d} kcal"
      d -> "−#{abs(d)} kcal"
    end
  end

  defp target_delta(_target, _tdee), do: nil

  # The compact reference line under the KPI strip — only the intake fields that
  # are actually filled in, as `{label, formatted value}` pairs.
  defp reference_items(nil), do: []

  defp reference_items(intake) do
    # A child's goal type has no effect (8-F: no computed deficit), so it isn't shown.
    child? = Mehungry.Professionals.Paediatrics.paediatric?(intake.age)
    pregnant? = Mehungry.Professionals.Pregnancy.pregnant?(intake)

    goal_type =
      intake.goal_type && AnthropometricLabels.goal_type_label(intake.goal_type)

    # In pregnancy a weight-loss goal type has no effect (10-C): it reads so.
    goal_type =
      if pregnant? and intake.goal_type == "lose",
        do: gettext("%{goal} → pregnancy", goal: goal_type),
        else: goal_type

    [
      {gettext("Goal type"), !child? && goal_type},
      {gettext("Sex"), intake.sex && AnthropometricLabels.sex_label(intake.sex)},
      {gettext("Age"), intake.age && "#{intake.age} #{gettext("yrs")}"},
      {gettext("Activity"),
       intake.activity_level && AnthropometricLabels.activity_label(intake.activity_level)},
      {gettext("Height"), intake.height_m && "#{height_cm_value(intake.height_m)} cm"},
      {gettext("Ideal wt"),
       intake.ideal_weight_kg && "#{MehungryWeb.NumFmt.num(intake.ideal_weight_kg)} kg"},
      {gettext("Usual wt"),
       intake.usual_weight_kg && "#{MehungryWeb.NumFmt.num(intake.usual_weight_kg)} kg"},
      {gettext("Adjusted wt"),
       intake.adjusted_weight_kg && "#{MehungryWeb.NumFmt.num(intake.adjusted_weight_kg)} kg"}
    ]
    |> Enum.filter(fn {_label, value} -> value end)
  end

  # ── Zone 2: progress ──────────────────────────────────────────────────────────────

  attr(:progress_cards, :list, required: true)
  attr(:selected_metric, :string, default: nil)
  attr(:progress_chart_svg, :any, default: nil)
  attr(:progress_table, :list, default: [])
  attr(:progress_legend, :list, default: [])
  attr(:record, :any, default: nil, doc: "the client file, for the progress report link (C-9)")

  def progress_panel(assigns) do
    ~H"""
    <.panel_card class="mb-6">
      <div class="flex flex-wrap items-center justify-between mb-4 gap-x-4 gap-y-1">
        <h2 class="text-base font-semibold text-parchment inline-flex items-center gap-2">
          <.icon name="hero-chart-bar" class="w-4 h-4 text-basil" /> {gettext("Progress trend")}
        </h2>
        <div :if={@progress_cards != []} class="flex flex-wrap items-center gap-x-4 gap-y-1">
          <span class="text-parchment-dim text-xs">
            {gettext("tap a metric to chart it")}
          </span>
          <.link
            :if={@record}
            id="progress-report-link"
            navigate={~p"/nutritionist/records/#{@record.id}/progress"}
            class="text-paprika text-sm hover:underline"
          >
            {gettext("Progress report →")}
          </.link>
        </div>
      </div>
      <%= if @progress_cards != [] do %>
        <MeasurementChart.progress_dashboard
          cards={@progress_cards}
          selected={@selected_metric}
          chart={@progress_chart_svg}
          table={@progress_table}
          legend={@progress_legend}
        />
      <% else %>
        <p class="text-parchment-dim text-sm">
          <%!-- Names what the visit form records, from the form itself (5-H). --%>
          {gettext(
            "Not enough data yet — the measurements taken at visits (%{measurements}) chart here once there are at least two readings.",
            measurements:
              MehungryWeb.VisitMeasurements.form_labels() |> Enum.map_join(", ", &String.downcase/1)
          )}
        </p>
      <% end %>
    </.panel_card>
    """
  end

  # ── Zone 2b: the client's own shared self-tracking journal (read-only) ──────────────

  attr(:shared_journal, :any, default: nil)
  attr(:shared_cards, :list, default: [])
  attr(:shared_selected, :string, default: nil)
  attr(:shared_chart_svg, :any, default: nil)
  attr(:shared_table, :list, default: [])
  attr(:shared_legend, :list, default: [])

  def shared_journal_panel(assigns) do
    ~H"""
    <.panel_card :if={@shared_journal} class="mb-6">
      <div class="flex items-center justify-between mb-1 gap-4 flex-wrap">
        <h2 class="text-base font-semibold text-parchment inline-flex items-center gap-2">
          <.icon name="hero-eye" class="w-4 h-4 text-basil" />
          {gettext("Client's own journal (shared with you)")}
        </h2>
        <span class="text-parchment-dim text-xs tabular-nums">
          {shared_period_range(@shared_journal.period)}
        </span>
      </div>
      <p class="text-parchment-dim text-xs mb-4">
        {gettext("Self-logged by the client — read-only. They can stop sharing at any time.")}
      </p>
      <%= if @shared_cards != [] do %>
        <MeasurementChart.progress_dashboard
          cards={@shared_cards}
          selected={@shared_selected}
          id="shared-progress"
          chart={@shared_chart_svg}
          table={@shared_table}
          legend={@shared_legend}
        />
      <% else %>
        <p class="text-parchment-dim text-sm">
          {gettext("The shared period doesn't have enough logged measurements to chart yet.")}
        </p>
      <% end %>
    </.panel_card>
    """
  end

  # ── Progress photos the client shared (D-4) ─────────────────────────────────
  #
  # Only on the Overview of the client file, never on a printout, the client's
  # view or the past-client record.

  attr(:photos, :list, default: [], doc: "`Progress.shared_photos_for_professional/2`")
  attr(:open, :any, default: nil, doc: "the photo shown large, with a fresh URL")

  def shared_photos_panel(assigns) do
    ~H"""
    <.panel_card :if={@photos != []} id="shared-photos" class="mb-6">
      <h2 class="text-base font-semibold text-parchment inline-flex items-center gap-2 mb-1">
        <.icon name="hero-photo" class="w-4 h-4 text-basil" />
        {gettext("Progress photos the client shared with you")}
      </h2>
      <p class="text-parchment-dim text-xs mb-4">
        {gettext("Shared by the client — they can stop sharing at any time.")}
      </p>
      <ul class="grid grid-cols-3 sm:grid-cols-4 gap-3">
        <li :for={photo <- @photos} id={"shared-photo-#{photo.id}"}>
          <button
            type="button"
            phx-click="open_shared_photo"
            phx-value-id={photo.id}
            class="block w-full text-left"
          >
            <img
              :if={photo.url}
              src={photo.url}
              loading="lazy"
              alt={gettext("progress photo")}
              class="w-full aspect-square object-cover rounded-lg border border-ink-panel2 hover:border-paprika transition"
            />
            <div
              :if={!photo.url}
              class="w-full aspect-square rounded-lg border border-ink-panel2 bg-ink-panel2 flex items-center justify-center"
            >
              <.icon name="hero-photo" class="w-6 h-6 text-parchment-dim" />
            </div>
            <span class="block text-parchment-dim text-xs mt-1 tabular-nums">
              {MehungryWeb.DateFmt.strftime(photo.date, "%b %d, %Y")}
            </span>
            <span :if={photo.caption} class="block text-parchment text-xs truncate">
              {photo.caption}
            </span>
          </button>
        </li>
      </ul>

      <.modal
        :if={@open}
        id="shared-photo-modal"
        show
        on_cancel={JS.push("close_shared_photo")}
      >
        <figure>
          <img src={@open.url} alt={gettext("progress photo")} class="w-full rounded-xl" />
          <figcaption class="text-center text-parchment-dim text-sm mt-2">
            <span class="tabular-nums">{MehungryWeb.DateFmt.strftime(@open.date, "%b %d, %Y")}</span>
            <span :if={@open.caption} class="block text-parchment">{@open.caption}</span>
          </figcaption>
        </figure>
      </.modal>
    </.panel_card>
    """
  end

  defp shared_period_range(%{started_on: s, ended_on: nil}),
    do: gettext("%{start} – ongoing", start: MehungryWeb.DateFmt.strftime(s, "%b %d, %Y"))

  defp shared_period_range(%{started_on: s, ended_on: e}),
    do:
      "#{MehungryWeb.DateFmt.strftime(s, "%b %d, %Y")} – #{MehungryWeb.DateFmt.strftime(e, "%b %d, %Y")}"

  # ── Zone 3 (left): dietary history / intake ─────────────────────────────────────────

  attr(:record, :any, default: nil)
  attr(:intake, :any, default: nil)
  attr(:intakes, :list, default: [])
  attr(:selected_intake_id, :any, default: nil)
  attr(:intake_editing?, :boolean, default: false)
  attr(:intake_form, :any, default: nil)
  attr(:conditions, :list, default: [])
  attr(:all_conditions, :list, default: [])
  attr(:condition_query, :string, default: "")
  attr(:onboarding_answers, :list, default: [])
  attr(:onboarding_locale, :string, default: "en")
  attr(:draft_key, :string, default: nil)
  attr(:allergies, :any, default: nil, doc: "`Professionals.client_allergies/2` — the card (7-B)")

  def intake_panel(assigns) do
    latest_id =
      case assigns.intakes do
        [latest | _] -> latest.id
        _ -> nil
      end

    assigns =
      assign(
        assigns,
        :viewing_latest?,
        assigns.selected_intake_id == latest_id and latest_id != nil
      )

    ~H"""
    <.panel_card class="mb-6">
      <div class="flex items-center justify-between mb-4 gap-3">
        <div>
          <h2 class="text-base font-semibold text-parchment inline-flex items-center gap-2">
            <.icon name="hero-clipboard-document-list" class="w-4 h-4 text-basil" />
            {gettext("Dietary History")}
          </h2>
          <.link
            :if={@record}
            navigate={~p"/nutritionist/records/#{@record.id}"}
            class="text-parchment-dim hover:text-parchment text-xs"
          >
            {gettext("Printable record →")}
          </.link>
        </div>
        <div :if={not @intake_editing?} class="flex items-center gap-2 shrink-0">
          <.action
            :if={@intake && @viewing_latest?}
            variant={:secondary}
            size={:sm}
            phx-click="edit_intake"
          >
            {gettext("Edit")}
          </.action>
          <.action
            :if={@intakes != []}
            variant={:ghost}
            size={:sm}
            phx-click="new_assessment"
          >
            {gettext("New assessment")}
          </.action>
          <.action
            :if={@intakes == []}
            variant={:secondary}
            size={:sm}
            phx-click="edit_intake"
          >
            {gettext("Add dietary history")}
          </.action>
        </div>
      </div>

      <!-- Assessment history: switch between dated assessments (latest editable,
           older ones read-only). -->
      <div :if={not @intake_editing? and length(@intakes) > 1} class="flex flex-wrap gap-1.5 mb-4">
        <button
          :for={a <- @intakes}
          type="button"
          phx-click="select_assessment"
          phx-value-id={a.id}
          class={[
            "px-2.5 py-1 rounded-full text-xs border transition-colors",
            if(a.id == @selected_intake_id,
              do: "bg-basil/15 text-basil border-basil/40",
              else: "border-ink-panel2 text-parchment-dim hover:text-parchment"
            )
          ]}
        >
          {assessment_date_label(a)}
        </button>
      </div>

      <p
        :if={(not @intake_editing? and @intake) && not @viewing_latest?}
        class="text-xs text-parchment-dim italic mb-3"
      >
        {gettext("Viewing a past assessment (read-only). Open the latest to edit.")}
      </p>

      <%= cond do %>
        <% @intake_editing? and @onboarding_answers != [] -> %>
          <!-- During intake, the client's own onboarding answers sit beside the
               form (copy into a field instead of re-typing their words). -->
          <div class="grid grid-cols-1 lg:grid-cols-[1fr_18rem] gap-6">
            <div class="min-w-0">
              <.intake_form intake={@intake} intake_form={@intake_form} draft_key={@draft_key} />
            </div>
            <.onboarding_copy_aside
              onboarding_answers={@onboarding_answers}
              onboarding_locale={@onboarding_locale}
            />
          </div>
        <% @intake_editing? -> %>
          <.intake_form intake={@intake} intake_form={@intake_form} draft_key={@draft_key} />
        <% @intake -> %>
          <.intake_display
            intake={@intake}
            allergies={@allergies}
            conditions={@conditions}
            dietary_phase={@record && @record.dietary_phase}
            nutrient_limits={(@record && @record.nutrient_limits) || %{}}
            all_conditions={@all_conditions}
            condition_query={@condition_query}
          />
        <% true -> %>
          <p class="text-parchment-dim text-sm mb-2">{gettext("No dietary history recorded yet.")}</p>
          <.conditions_panel
            conditions={@conditions}
            all_conditions={@all_conditions}
            condition_query={@condition_query}
            dietary_phase={@record && @record.dietary_phase}
            nutrient_limits={(@record && @record.nutrient_limits) || %{}}
          />
      <% end %>
    </.panel_card>
    """
  end

  attr(:onboarding_answers, :list, default: [])
  attr(:onboarding_locale, :string, default: "en")

  # The client's own onboarding answers, each with a one-click copy (the Copy
  # hook reads the hidden input's value) so the nutritionist lifts the client's
  # exact words into the matching intake field instead of re-typing them.
  defp onboarding_copy_aside(assigns) do
    ~H"""
    <aside class="bg-ink border border-ink-panel2 rounded-lg p-3 self-start lg:sticky lg:top-4">
      <h3 class="text-xs uppercase tracking-wide font-semibold text-parchment-dim mb-3">
        {gettext("Client's onboarding answers")}
      </h3>
      <dl class="space-y-3">
        <div :for={{{q, a}, idx} <- Enum.with_index(@onboarding_answers)}>
          <dt class="text-xs text-parchment-dim">{onboarding_prompt(q, a, @onboarding_locale)}</dt>
          <dd class="flex items-start gap-2 mt-0.5">
            <span class="text-parchment text-sm flex-1 min-w-0 whitespace-pre-line break-words">
              {onboarding_answer_text(q, a, @onboarding_locale)}
            </span>
            <input
              type="hidden"
              id={"onb-ans-#{idx}"}
              value={onboarding_answer_text(q, a, @onboarding_locale)}
            />
            <button
              type="button"
              id={"onb-copy-#{idx}"}
              phx-hook="Copy"
              data-to={"#onb-ans-#{idx}"}
              class="shrink-0 text-xs text-basil hover:underline focus-visible:outline focus-visible:outline-2 focus-visible:outline-paprika"
              title={gettext("Copy answer")}
            >
              <span>{gettext("Copy")}</span>
            </button>
          </dd>
        </div>
      </dl>
    </aside>
    """
  end

  attr(:intake, :any, required: true)
  attr(:conditions, :list, default: [])
  attr(:all_conditions, :list, default: [])
  attr(:condition_query, :string, default: "")
  attr(:dietary_phase, :string, default: nil)
  attr(:nutrient_limits, :map, default: %{})

  # Chip label for an assessment — its assessed date, falling back to when it was
  # recorded.
  defp assessment_date_label(%{assessed_on: %Date{} = d}),
    do: MehungryWeb.DateFmt.strftime(d, "%b %d, %Y")

  defp assessment_date_label(%{inserted_at: %_{} = at}),
    do: MehungryWeb.DateFmt.strftime(at, "%b %d, %Y")

  defp assessment_date_label(_), do: gettext("Assessment")

  # Measurements and reference values live in the summary strip at the top of
  # the page (`client_summary`) — this panel is only the qualitative history,
  # grouped by lifecycle: conditions + clinical-flag chips stay always visible
  # (the every-visit safety layer), everything else folds into sections with
  # filled-field counts (lifestyle / medical / story & goals / 24h recall).
  defp intake_display(assigns) do
    # Allergies read from the allergy card, the intake's free text a note
    # beneath (7-B) — not a chip of its own that can disagree with the card.
    {flags, sections} = grouped_details(assigns.intake, ["allergies"])
    locale = Gettext.get_locale(MehungryWeb.Gettext)

    assigns =
      assigns
      |> assign_new(:allergies, fn -> nil end)
      |> then(
        &assign(&1, :allergy_lines, MehungryWeb.AllergenMarks.card_lines(&1.allergies, locale))
      )
      |> assign(:allergy_note, intake_allergy_note(assigns.intake))
      |> assign(:flag_items, flags)
      |> assign(:sections, sections)
      |> assign(:recall_items, recall_items(assigns.intake))

    ~H"""
    <div>
      <p :if={@intake.assessed_on} class="text-parchment-dim text-xs mb-3">
        {gettext("Assessed %{date}",
          date: MehungryWeb.DateFmt.strftime(@intake.assessed_on, "%b %d, %Y")
        )}
      </p>

      <.conditions_panel
        conditions={@conditions}
        all_conditions={@all_conditions}
        condition_query={@condition_query}
        dietary_phase={@dietary_phase}
        nutrient_limits={@nutrient_limits}
      />

      <div
        :if={@allergy_lines != [] or @allergy_note}
        id="intake-allergies"
        class="mb-3 rounded-lg border border-status-crit/30 bg-status-crit/5 px-3 py-2 text-sm"
      >
        <p class="flex flex-wrap items-center gap-1.5">
          <span class="text-xs text-parchment-dim">{gettext("Allergies")}</span>
          <span
            :for={line <- @allergy_lines}
            class="allergy-chip rounded-full border border-status-crit/50 bg-status-crit/10 px-2 py-0.5 text-xs font-semibold text-status-crit"
          >
            <span aria-hidden="true">⚠</span> {line}
          </span>
          <span :if={@allergy_lines == []} class="text-xs text-parchment-dim">
            {gettext("none on the allergy card yet")}
          </span>
        </p>
        <p :if={@allergy_note} class="mt-1 text-xs text-parchment-dim">
          {gettext("Intake note:")} <span class="text-parchment">{@allergy_note}</span>
        </p>
      </div>

      <div :if={@flag_items != []} class="flex flex-wrap gap-2 mb-4">
        <span
          :for={{label, val} <- @flag_items}
          class="inline-flex items-baseline gap-1.5 max-w-full px-2.5 py-1 rounded-lg bg-ink border border-ink-panel2 text-xs"
          title={"#{label}: #{val}"}
        >
          <span class="text-parchment-dim shrink-0">{label}</span>
          <span class="text-parchment truncate">{val}</span>
        </span>
      </div>

      <div class="space-y-2">
        <.intake_section
          :for={{group, items} <- @sections}
          title={section_title(group)}
          items={items}
        />
        <.intake_section title={gettext("24-hour recall")} items={@recall_items} />
      </div>
    </div>
    """
  end

  attr(:title, :string, required: true)
  attr(:items, :list, required: true)

  # One collapsible lifecycle section — native <details>, same visual language
  # as the visit rows; the count tells what's inside before opening.
  defp intake_section(assigns) do
    ~H"""
    <details :if={@items != []} class="group border border-ink-panel2 rounded-lg overflow-hidden">
      <summary class="flex items-center gap-2 px-3 py-2.5 cursor-pointer select-none hover:bg-shade/20 list-none">
        <h3 class="text-sm font-semibold text-parchment">{@title}</h3>
        <span class="text-parchment-dim text-xs tabular-nums">({length(@items)})</span>
        <.icon
          name="hero-chevron-down"
          class="w-4 h-4 text-parchment-dim ml-auto shrink-0 transition-transform group-open:rotate-180"
        />
      </summary>
      <dl class="grid grid-cols-1 sm:grid-cols-2 gap-x-6 gap-y-2 text-sm px-3 pb-3 pt-2 border-t border-ink-panel2">
        <div :for={{label, val} <- @items}>
          <dt class="text-parchment-dim text-xs">{label}</dt>
          <dd class="text-parchment whitespace-pre-line">{val}</dd>
        </div>
      </dl>
    </details>
    """
  end

  attr(:title, :string, required: true)
  attr(:filled, :integer, required: true)
  attr(:total, :integer, required: true)
  slot(:inner_block, required: true)

  # Collapsible group inside the intake edit form — same visual language as the
  # display sections. Inputs inside a closed <details> still submit with the
  # form, so folding is purely visual; the filled/total badge shows where data
  # already lives before opening.
  defp form_section(assigns) do
    ~H"""
    <details class="group border border-ink-panel2 rounded-lg overflow-hidden">
      <summary class="flex items-center gap-2 px-3 py-2.5 cursor-pointer select-none hover:bg-shade/20 list-none">
        <h3 class="text-sm font-semibold text-parchment">{@title}</h3>
        <span class="text-parchment-dim text-xs tabular-nums">{@filled}/{@total}</span>
        <.icon
          name="hero-chevron-down"
          class="w-4 h-4 text-parchment-dim ml-auto shrink-0 transition-transform group-open:rotate-180"
        />
      </summary>
      <div class="grid grid-cols-1 sm:grid-cols-2 gap-x-6 gap-y-3 px-3 pb-3 pt-2 border-t border-ink-panel2">
        {render_slot(@inner_block)}
      </div>
    </details>
    """
  end

  defp filled_count(intake, fields),
    do: Enum.count(fields, fn {key, _label} -> present?(detail_value(intake, key)) end)

  defp recall_filled_count(intake),
    do: Enum.count(Fields.recall_labels(), fn {key, _} -> present?(recall_value(intake, key)) end)

  # Group the filled questionnaire fields by lifecycle (`Fields.detail_groups/0`):
  # returns `{flag_items, [{group, items}]}` with labels already translated.
  # Keys not assigned to a group fall back to :story so nothing ever vanishes;
  # the structured goal opens the :story section.
  defp grouped_details(intake, except) do
    details = if is_map(intake.details), do: Map.drop(intake.details, except), else: %{}

    key_group =
      for {group, keys} <- Fields.detail_groups(), key <- keys, into: %{}, do: {key, group}

    by_group =
      Fields.detail_labels()
      |> Enum.filter(fn {key, _label} -> present?(details[key]) end)
      |> Enum.group_by(
        fn {key, _label} -> Map.get(key_group, key, :story) end,
        fn {key, label} -> {Labels.translate(label), details[key]} end
      )

    goal = if present?(intake.goal), do: [{gettext("Goal"), intake.goal}], else: []

    sections =
      for group <- [:lifestyle, :medical, :story],
          items = section_items(group, by_group, goal),
          items != [],
          do: {group, items}

    {Map.get(by_group, :flags, []), sections}
  end

  defp intake_allergy_note(%{details: %{"allergies" => text}}) when is_binary(text) do
    if present?(text), do: String.trim(text)
  end

  defp intake_allergy_note(_intake), do: nil

  defp section_items(:story, by_group, goal), do: goal ++ Map.get(by_group, :story, [])
  defp section_items(group, by_group, _goal), do: Map.get(by_group, group, [])

  defp recall_items(%{details: details}) when is_map(details) do
    case details["recall_24h"] do
      recall when is_map(recall) ->
        for {key, label} <- Fields.recall_labels(),
            val = recall[key],
            present?(val),
            do: {Labels.translate(label), val}

      _ ->
        []
    end
  end

  defp recall_items(_), do: []

  @doc false
  # Shared with the read-only record view (`ClientRecord`).
  def section_title(:flags), do: gettext("Clinical flags")
  def section_title(:lifestyle), do: gettext("Lifestyle & eating habits")
  def section_title(:medical), do: gettext("Medical background")
  def section_title(:story), do: gettext("Story & goals")

  @doc false
  # The edit form and the read-only record view mirror the display grouping —
  # `{group, [{key, label}]}` in group order; keys missing from the grouping
  # land in :story (same fallback as the display, so every questionnaire field
  # is always editable and rendered).
  def detail_field_groups do
    labels = Map.new(Fields.detail_labels())

    grouped_keys =
      Fields.detail_groups() |> Keyword.values() |> List.flatten() |> MapSet.new()

    leftover = for {key, _label} <- Fields.detail_labels(), key not in grouped_keys, do: key

    for {group, keys} <- Fields.detail_groups() do
      keys = if group == :story, do: keys ++ leftover, else: keys
      {group, for(key <- keys, Map.has_key?(labels, key), do: {key, labels[key]})}
    end
  end

  attr(:intake, :any, default: nil)
  attr(:intake_form, :any, required: true)
  attr(:draft_key, :string, default: nil)

  defp intake_form(assigns) do
    ~H"""
    <.form
      :let={f}
      for={@intake_form}
      as={:intake}
      id="intake-form"
      phx-change="validate_intake"
      phx-submit="save_intake"
      phx-hook={@draft_key && "DraftKeeper"}
      data-draft-key={@draft_key}
      data-draft-notice="intake-draft-notice"
    >
      <p
        id="intake-draft-notice"
        phx-update="ignore"
        class="hidden mb-4 text-xs rounded-lg border border-paprika/40 bg-paprika/10 text-parchment px-3 py-2"
        role="status"
      >
        {gettext("We restored what you typed before. Check it and save.")}
      </p>
      <div class="grid grid-cols-2 sm:grid-cols-4 gap-3 mb-4">
        <.field label={gettext("Assessed on")}>
          <.input field={f[:assessed_on]} type="date" />
        </.field>
        <.field label={gettext("Sex")}>
          <.input
            field={f[:sex]}
            type="select"
            prompt="—"
            options={AnthropometricLabels.sex_options()}
          />
        </.field>
        <.field label={gettext("Age")}>
          <.input field={f[:age]} type="number" />
        </.field>
        <.field label={gettext("Activity level")}>
          <.input
            field={f[:activity_level]}
            type="select"
            prompt="—"
            options={AnthropometricLabels.activity_options()}
          />
        </.field>
        <.field label={gettext("Height (cm)")}>
          <.input
            field={f[:height_m]}
            value={height_cm_value(f[:height_m].value)}
            type="text"
            inputmode="decimal"
            autocomplete="off"
            placeholder="165"
          />
        </.field>
        <.field label={gettext("Weight (kg)")}>
          <.input field={f[:weight_kg]} type="text" inputmode="decimal" autocomplete="off" />
        </.field>
        <%!-- In pregnancy (9-A) this BMI is from today's weight: kept, but
             not used to classify (the pre-pregnancy BMI is). --%>
        <.field label={
          if pregnancy_in_form?(f),
            do: gettext("BMI (current, not for classifying in pregnancy)"),
            else: gettext("BMI (auto)")
        }>
          <.input field={f[:bmi]} type="text" inputmode="decimal" autocomplete="off" />
        </.field>
        <.field label={gettext("Usual wt (kg)")}>
          <.input field={f[:usual_weight_kg]} type="text" inputmode="decimal" autocomplete="off" />
        </.field>
        <.field label={gettext("Ideal wt (kg)")}>
          <.input field={f[:ideal_weight_kg]} type="text" inputmode="decimal" autocomplete="off" />
        </.field>
        <.field label={gettext("Adjusted wt (kg)")}>
          <.input field={f[:adjusted_weight_kg]} type="text" inputmode="decimal" autocomplete="off" />
        </.field>
        <%!-- Under 18 (8-F): no adult BMR; energy is the IOM EER. --%>
        <% child? = Mehungry.Professionals.Paediatrics.paediatric?(numeric_age(f[:age].value)) %>
        <.field :if={!child?} label={gettext("BMR (auto, kcal)")}>
          <.input field={f[:bmr_kcal]} type="number" />
        </.field>
        <.field label={if child?, do: gettext("EER (auto, kcal)"), else: gettext("TDEE (auto, kcal)")}>
          <.input field={f[:tdee_kcal]} type="number" />
        </.field>
        <.field label={gettext("Target (kcal)")}>
          <.input field={f[:target_kcal]} type="number" />
        </.field>
        <%!-- The macro split (C-8): all three or none, adding up to 100. --%>
        <.field label={gettext("Protein (% of energy)")}>
          <.input field={f[:target_protein_pct]} type="number" min="1" max="98" />
        </.field>
        <.field label={gettext("Carbohydrate (% of energy)")}>
          <.input field={f[:target_carbs_pct]} type="number" min="1" max="98" />
        </.field>
        <.field label={gettext("Fat (% of energy)")}>
          <.input field={f[:target_fat_pct]} type="number" min="1" max="98" />
        </.field>
      </div>
      <p
        :if={Mehungry.Professionals.Paediatrics.paediatric?(numeric_age(f[:age].value))}
        id="intake-child-note"
        class="text-parchment-dim text-xs -mt-2 mb-2"
      >
        {gettext(
          "Under 18: BMI is read for age (WHO) and energy is the IOM 2005 EER, with the energy for growth. No weight-loss range is computed: a lower target is yours to set."
        )}
      </p>
      <p class="text-parchment-dim text-xs -mt-2 mb-4">
        {gettext(
          "BMI, BMR and TDEE recompute from height, weight, sex, age and activity — type to override."
        )}
        {gettext(
          "Target is the daily intake you prescribe when it should differ from TDEE; leave it empty to plan to TDEE."
        )}
      </p>

      <%!-- Pregnancy (8-G): weeks or trimester, the weight before, GDM and
           breastfeeding. Not shown for a man. --%>
      <fieldset
        :if={f[:sex].value != "male"}
        id="intake-pregnancy"
        class="mb-4 rounded-lg border border-ink-panel2 p-3"
      >
        <legend class="px-1 text-xs font-semibold uppercase tracking-wide text-parchment-dim">
          {gettext("Pregnancy and breastfeeding")}
        </legend>
        <div class="grid grid-cols-2 sm:grid-cols-6 gap-3 items-end">
          <.field label={gettext("Weeks pregnant")}>
            <.input field={f[:pregnancy_weeks]} type="number" min="1" max="42" />
          </.field>
          <.field label={gettext("or due date")}>
            <.input field={f[:due_date]} type="date" />
          </.field>
          <.field label={gettext("or trimester")}>
            <.input
              field={f[:pregnancy_trimester]}
              type="select"
              options={[{"—", ""}, {"1", 1}, {"2", 2}, {"3", 3}]}
            />
          </.field>
          <.field label={gettext("Weight before pregnancy (kg)")}>
            <.input
              field={f[:pre_pregnancy_weight_kg]}
              type="text"
              inputmode="decimal"
              autocomplete="off"
            />
          </.field>
          <.input
            field={f[:gestational_diabetes]}
            type="checkbox"
            label={gettext("Gestational diabetes")}
          />
          <.input field={f[:breastfeeding]} type="checkbox" label={gettext("Breastfeeding")} />
        </div>
        <p class="mt-2 text-xs text-parchment-dim">
          {gettext(
            "Weight gain is followed against IOM 2009 for the pre-pregnancy BMI. No weight-loss range is given in pregnancy; the plan range adds IOM's extra energy (2nd trimester +340, 3rd +452, breastfeeding +330 kcal)."
          )}
        </p>
      </fieldset>

      <div class="grid grid-cols-1 sm:grid-cols-4 gap-3">
        <div class="sm:col-span-3">
          <.field label={gettext("Goal")}>
            <.input field={f[:goal]} type="text" />
          </.field>
        </div>
        <.field label={gettext("Goal type")}>
          <.input
            field={f[:goal_type]}
            type="select"
            prompt="—"
            options={AnthropometricLabels.goal_type_options()}
          />
        </.field>
      </div>
      <p class="text-parchment-dim text-xs mt-1">
        {gettext(
          "Goal type sets the calorie range AI drafts must land in: lose 10–20% under TDEE, maintain within 10% of it, gain 10–20% over. A typed Target overrides it (±10% of the target)."
        )}
      </p>

      <div class="space-y-2 mt-5">
        <.form_section
          :for={{group, fields} <- detail_field_groups()}
          title={section_title(group)}
          filled={filled_count(@intake, fields)}
          total={length(fields)}
        >
          <%= for {key, label} <- fields do %>
            <.field label={Labels.translate(label)}>
              <textarea
                name={"intake[details][#{key}]"}
                rows="2"
                class="w-full bg-ink border border-ink-panel2 rounded-lg px-3 py-2 text-parchment text-sm"
              >{detail_value(@intake, key)}</textarea>
            </.field>
          <% end %>
        </.form_section>

        <.form_section
          title={gettext("24-hour recall")}
          filled={recall_filled_count(@intake)}
          total={length(Fields.recall_labels())}
        >
          <%= for {key, label} <- Fields.recall_labels() do %>
            <.field label={Labels.translate(label)}>
              <textarea
                name={"intake[details][recall_24h][#{key}]"}
                rows="2"
                class="w-full bg-ink border border-ink-panel2 rounded-lg px-3 py-2 text-parchment text-sm"
              >{recall_value(@intake, key)}</textarea>
            </.field>
          <% end %>
        </.form_section>
      </div>

      <div
        id="intake-form-actions"
        class="mt-5 sticky bottom-0 z-10 flex gap-2 py-3 bg-ink-panel border-t border-ink-panel2"
      >
        <.action variant={:primary} size={:sm} type="submit" phx-disable-with={gettext("Saving…")}>
          {gettext("Save dietary history")}
        </.action>
        <.action variant={:ghost} size={:sm} type="button" phx-click="cancel_intake">
          {gettext("Cancel")}
        </.action>
      </div>
    </.form>
    """
  end

  # Health conditions render as one more field in the Dietary History card: a
  # small label, the linked conditions as pills, and a minimal picker.
  attr(:conditions, :list, default: [])
  attr(:all_conditions, :list, default: [])
  attr(:condition_query, :string, default: "")
  attr(:dietary_phase, :string, default: nil)
  attr(:nutrient_limits, :map, default: %{})

  defp conditions_panel(assigns) do
    linked_ids = Enum.map(assigns.conditions, & &1.id)
    available = Enum.reject(assigns.all_conditions, &(&1.id in linked_ids))

    assigns =
      assigns
      |> assign(:available_conditions, available)
      |> assign(
        :condition_matches,
        Mehungry.Health.ClinicalConditions.search(available, assigns.condition_query)
      )

    ~H"""
    <div class="mb-4">
      <h3 class="text-xs font-semibold uppercase tracking-wide text-parchment-dim mb-3">
        {gettext("Health conditions")}
      </h3>

      <div class="flex flex-wrap items-center gap-2">
        <%= if Enum.empty?(@conditions) do %>
          <span class="text-parchment-dim text-sm italic">{gettext("None recorded yet")}</span>
        <% else %>
          <%= for condition <- @conditions do %>
            <span class="inline-flex items-center gap-2 pl-3 pr-2 py-1 rounded-full bg-ink-panel2 text-parchment text-xs">
              {condition.name}
              <span :if={condition.icd10_code} class="text-parchment-dim tabular-nums">
                {condition.icd10_code}
              </span>
              <.link
                navigate={~p"/nutritionist/research/notes?condition_id=#{condition.id}"}
                class="inline-flex items-center gap-0.5 text-basil hover:underline"
                title={gettext("Open my notes for %{name}", name: condition.name)}
              >
                <.icon name="hero-document-text" class="w-3 h-3" /> {gettext("Notes")}
              </.link>
              <%!-- Undo a mistaken pick: a visible, labelled control (the old
                   12px × was easy to miss), confirmed before it runs. --%>
              <button
                type="button"
                phx-click="remove_condition"
                phx-value-id={condition.id}
                data-confirm={
                  gettext("Remove %{name} from this client's conditions?", name: condition.name)
                }
                aria-label={gettext("Remove %{name}", name: condition.name)}
                title={gettext("Remove %{name}", name: condition.name)}
                class="inline-flex items-center gap-0.5 ml-1 pl-2 border-l border-parchment-dim/30 text-parchment-dim hover:text-paprika focus:text-paprika"
              >
                <.icon name="hero-x-mark" class="w-3.5 h-3.5" /> {gettext("Remove")}
              </button>
            </span>
          <% end %>
        <% end %>

        <%!-- A search box rather than a 150-item select (5-F): the common
             conditions until something is typed, then what matches — in either
             language, accents ignored, or by ICD-10 code. --%>
        <div :if={@available_conditions != []} id="condition-picker" class="basis-full mt-1">
          <form phx-change="condition_search" phx-submit="condition_search" class="max-w-sm">
            <label for="condition-search" class="sr-only">{gettext("Add a condition")}</label>
            <input
              id="condition-search"
              type="search"
              name="q"
              value={@condition_query}
              phx-debounce="150"
              autocomplete="off"
              placeholder={gettext("Add a condition — e.g. diabetes, PCOS, E11")}
              class="w-full bg-ink border border-ink-panel2 rounded-lg px-3 py-1.5 text-parchment text-sm"
            />
          </form>
          <p
            :if={@condition_query == ""}
            class="mt-2 text-xs uppercase tracking-wide text-parchment-dim"
          >
            {gettext("Common")}
          </p>
          <ul id="condition-matches" class="mt-1 flex flex-wrap gap-1.5">
            <li :for={condition <- @condition_matches}>
              <button
                type="button"
                phx-click="add_condition"
                phx-value-condition_id={condition.id}
                class="inline-flex items-center gap-1 px-2.5 py-1 rounded-full border border-ink-panel2 text-parchment text-xs hover:border-parchment-dim"
              >
                <.icon name="hero-plus" class="w-3 h-3" /> {condition_option_label(condition)}
              </button>
            </li>
          </ul>
          <p
            :if={@condition_query != "" and @condition_matches == []}
            class="mt-1 text-xs text-parchment-dim"
          >
            {gettext("No condition matches “%{query}”.", query: @condition_query)}
          </p>
        </div>
      </div>

      <%!-- A clinical phase AI drafts must respect (P2-05). --%>
      <form
        id="dietary-phase-form"
        phx-change="set_dietary_phase"
        class="mt-3 flex flex-wrap items-center gap-2"
      >
        <label
          for="dietary-phase-select"
          class="text-xs font-semibold uppercase tracking-wide text-parchment-dim"
        >
          {gettext("Dietary phase")}
        </label>
        <select
          id="dietary-phase-select"
          name="phase"
          class="bg-ink border border-ink-panel2 rounded-lg px-2.5 py-1.5 text-parchment text-xs"
        >
          <option value="" selected={is_nil(@dietary_phase)}>
            {pgettext("dietary phase", "None")}
          </option>
          <option
            :for={phase <- Mehungry.Professionals.DietaryPhase.all()}
            value={phase}
            selected={@dietary_phase == phase}
          >
            {dietary_phase_label(phase)}
          </option>
        </select>
        <span
          :if={@dietary_phase && dietary_phase_excludes(@dietary_phase) != ""}
          class="text-xs text-parchment-dim"
        >
          {gettext("AI drafts leave out: %{foods}",
            foods: dietary_phase_excludes(@dietary_phase)
          )}
        </span>
      </form>

      <%!-- Daily limits a renal plan is held to (8-G): entered by the
           nutritionist, KDOQI 2020 pre-filled when the phase is chosen. --%>
      <.nutrient_limits_form
        :if={
          @dietary_phase in ["renal_ckd", "gestational_diabetes", "low_salt"] or
            Mehungry.Professionals.NutrientLimits.active?(@nutrient_limits)
        }
        limits={@nutrient_limits}
      />
    </div>
    """
  end

  # Picker groups in registry order (category, then name); conditions with no
  # category go last under "Other".
  @doc "A condition as a picker option: \"Irritable Bowel Syndrome (K58)\"."
  def condition_option_label(%{icd10_code: code, name: name}) when is_binary(code),
    do: "#{name} (#{code})"

  def condition_option_label(%{name: name}), do: name

  attr(:limits, :map, default: %{})

  defp nutrient_limits_form(assigns) do
    ~H"""
    <form
      id="nutrient-limits-form"
      phx-submit="save_nutrient_limits"
      class="mt-3 rounded-lg border border-ink-panel2 p-3"
    >
      <p class="text-xs font-semibold uppercase tracking-wide text-parchment-dim mb-2">
        {gettext("Daily limits")}
      </p>
      <div class="grid grid-cols-2 sm:grid-cols-6 gap-2">
        <label class="block text-xs text-parchment-dim">
          {gettext("Protein from (g/kg)")}
          <input
            name="limits[protein_g_per_kg_min]"
            value={limit_value(@limits["protein_g_per_kg_min"])}
            inputmode="decimal"
            class="mt-0.5 w-full bg-ink border border-ink-panel2 rounded-lg px-2 py-1 text-parchment text-sm tabular-nums"
          />
        </label>
        <label class="block text-xs text-parchment-dim">
          {gettext("Protein to (g/kg)")}
          <input
            name="limits[protein_g_per_kg_max]"
            value={limit_value(@limits["protein_g_per_kg_max"])}
            inputmode="decimal"
            class="mt-0.5 w-full bg-ink border border-ink-panel2 rounded-lg px-2 py-1 text-parchment text-sm tabular-nums"
          />
        </label>
        <label class="block text-xs text-parchment-dim">
          {gettext("Sodium max (mg)")}
          <input
            name="limits[sodium_mg]"
            value={limit_value(@limits["sodium_mg"])}
            inputmode="numeric"
            class="mt-0.5 w-full bg-ink border border-ink-panel2 rounded-lg px-2 py-1 text-parchment text-sm tabular-nums"
          />
        </label>
        <label class="block text-xs text-parchment-dim">
          {gettext("Potassium max (mg)")}
          <input
            name="limits[potassium_mg]"
            value={limit_value(@limits["potassium_mg"])}
            inputmode="numeric"
            class="mt-0.5 w-full bg-ink border border-ink-panel2 rounded-lg px-2 py-1 text-parchment text-sm tabular-nums"
          />
        </label>
        <label class="block text-xs text-parchment-dim">
          {gettext("Carbohydrate at least (g)")}
          <input
            name="limits[carbs_g_min]"
            value={limit_value(@limits["carbs_g_min"])}
            inputmode="numeric"
            class="mt-0.5 w-full bg-ink border border-ink-panel2 rounded-lg px-2 py-1 text-parchment text-sm tabular-nums"
          />
        </label>
        <label class="block text-xs text-parchment-dim">
          {gettext("Phosphorus max (mg)")}
          <input
            name="limits[phosphorus_mg]"
            value={limit_value(@limits["phosphorus_mg"])}
            inputmode="numeric"
            class="mt-0.5 w-full bg-ink border border-ink-panel2 rounded-lg px-2 py-1 text-parchment text-sm tabular-nums"
          />
        </label>
      </div>
      <div class="mt-2 flex flex-wrap items-center justify-between gap-2">
        <p class="text-xs text-parchment-dim">
          {gettext(
            "Suggested: kidney disease, KDOQI 2020 — protein 0.55–0.6 g/kg (0.6–0.8 with diabetes), sodium under 2,300 mg; potassium and phosphorus set for this client. Gestational diabetes, ADA — at least 175 g carbohydrate a day. Low salt, WHO — under 2,000 mg sodium. AI drafts aim within these; the Plan flags days outside."
          )}
        </p>
        <.action type="submit" size={:sm} variant={:secondary}>{gettext("Save limits")}</.action>
      </div>
    </form>
    """
  end

  @doc "The name of a dietary phase, in the reader's language."
  def dietary_phase_label("renal_ckd"), do: gettext("Kidney disease (CKD 3–4)")
  def dietary_phase_label("gestational_diabetes"), do: gettext("Gestational diabetes")
  def dietary_phase_label("low_salt"), do: gettext("Low salt")
  def dietary_phase_label("low_residue"), do: gettext("Low-residue")
  def dietary_phase_label("low_fodmap"), do: gettext("Low-FODMAP")
  def dietary_phase_label(_), do: nil

  defp dietary_phase_excludes("low_residue"),
    do:
      gettext(
        "raw vegetables and salads, nuts, seeds, legumes, whole grains and bran, dried fruit, berries with seeds"
      )

  defp dietary_phase_excludes("low_fodmap"),
    do:
      gettext(
        "onion, garlic, leek, legumes, high-FODMAP fruit, honey, cauliflower, mushrooms, asparagus, milk and soft dairy, cashews, pistachios"
      )

  defp dietary_phase_excludes("low_salt"),
    do:
      gettext(
        "stock cubes, soy and fish sauce, anchovies, capers, pickles, and cured or salted meats"
      )

  defp dietary_phase_excludes(_), do: ""

  # ── Zone 3 (left): visits ───────────────────────────────────────────────────────────

  attr(:visits, :list, required: true)
  attr(:client_id, :any, required: true)

  @doc """
  The Overview's latest visit (6-H): the newest one, opened, with a link to all
  visits on the Record tab and "+ New visit".
  """
  def latest_visit(assigns) do
    assigns = assign(assigns, :latest, List.first(assigns.visits))

    ~H"""
    <.panel_card id="latest-visit" class="mb-6">
      <div class="flex flex-wrap items-center justify-between gap-2 mb-3">
        <h2 class="text-base font-semibold text-parchment inline-flex items-center gap-2">
          <.icon name="hero-document-text" class="w-4 h-4 text-basil" />
          {gettext("Latest visit")}
        </h2>
        <div class="flex items-center gap-3">
          <.link
            :if={length(@visits) > 1}
            patch={~p"/nutritionist/clients/#{@client_id}?tab=record" <> "#visits"}
            class="text-sm text-paprika hover:underline"
          >
            {ngettext("All visits (%{count})", "All visits (%{count})", length(@visits))}
          </.link>
          <.action variant={:secondary} size={:sm} phx-click="new_visit">
            {gettext("+ New visit")}
          </.action>
        </div>
      </div>
      <p :if={is_nil(@latest)} class="text-parchment-dim text-sm">
        {gettext("No visits recorded yet.")}
      </p>
      <.visit_row :if={@latest} visit={@latest} open={true} />
    </.panel_card>
    """
  end

  attr(:visits, :list, required: true)
  attr(:record, :any, default: nil)

  def visits_panel(assigns) do
    assigns = assign(assigns, :newest_id, newest_visit_id(assigns.visits))

    ~H"""
    <.panel_card id="visits" class="mb-6">
      <div class="flex items-center justify-between mb-4">
        <div>
          <h2 class="text-base font-semibold text-parchment inline-flex items-center gap-2">
            <.icon name="hero-document-text" class="w-4 h-4 text-basil" />
            {gettext("Visits")}
          </h2>
          <.link
            :if={@record}
            navigate={~p"/nutritionist/records/#{@record.id}"}
            class="text-parchment-dim hover:text-parchment text-xs"
          >
            {gettext("Printable record →")}
          </.link>
          <p :if={is_nil(@record)} class="text-parchment-dim text-xs">
            {gettext("No dietary-history record yet.")}
          </p>
        </div>
        <.action variant={:secondary} size={:sm} phx-click="new_visit">
          {gettext("+ New visit")}
        </.action>
      </div>

      <%= if Enum.empty?(@visits) do %>
        <p class="text-parchment-dim text-sm">{gettext("No visits recorded yet.")}</p>
      <% else %>
        <.show_more
          :let={visit}
          id="visit-list"
          items={@visits}
          label={&ngettext("Show %{count} older visit", "Show %{count} older visits", &1)}
        >
          <.visit_row visit={visit} open={visit.id == @newest_id} />
        </.show_more>
      <% end %>
    </.panel_card>
    """
  end

  attr(:visit, :any, required: true)
  attr(:open, :boolean, default: false)

  # Native <details>/<summary> disclosure — keyboard- and screen-reader-accessible
  # for free (replaces the old JS.toggle-on-a-div).
  defp visit_row(assigns) do
    ~H"""
    <details class="group border border-ink-panel2 rounded-lg overflow-hidden" open={@open}>
      <summary class="flex flex-wrap items-center gap-3 px-3 py-2.5 cursor-pointer select-none hover:bg-shade/20 list-none">
        <span
          :if={@visit.visit_number}
          class="px-2 py-0.5 rounded-full bg-ink-panel2 text-parchment text-xs tabular-nums shrink-0"
        >
          {gettext("Visit %{number}", number: @visit.visit_number)}
        </span>
        <span class="text-parchment text-sm">
          {if @visit.visit_date,
            do: MehungryWeb.DateFmt.strftime(@visit.visit_date, "%b %d, %Y"),
            else: "—"}
        </span>
        <span class="px-2 py-0.5 rounded-full bg-ink-panel2 text-parchment-dim text-xs">
          {modality_label(@visit.modality)}
        </span>
        <span :if={@visit.weight_kg} class="text-parchment-dim text-xs">{MehungryWeb.NumFmt.num(
          @visit.weight_kg
        )} kg</span>
        <span
          :if={@visit.bp_systolic && @visit.bp_diastolic}
          class="text-parchment-dim text-xs"
          title={gettext("Blood pressure")}
        >
          {@visit.bp_systolic}/{@visit.bp_diastolic} mmHg
        </span>
        <span
          :if={@visit.appointment_id}
          class="inline-flex items-center gap-1 text-basil text-xs"
          title={gettext("Linked to an appointment")}
        >
          <.icon name="hero-link" class="w-3.5 h-3.5" /> {gettext("Appointment")}
        </span>
        <%!-- A preview while closed; open, the notes show in full below (5-H:
             shown once). --%>
        <span
          :if={present?(@visit.body)}
          class="text-parchment-dim text-xs truncate hidden sm:block group-open:!hidden max-w-[12rem]"
        >
          {@visit.body}
        </span>
        <.icon
          name="hero-chevron-down"
          class="w-4 h-4 text-parchment-dim ml-auto shrink-0 transition-transform group-open:rotate-180"
        />
      </summary>

      <div class="px-3 pb-3 pt-1 border-t border-ink-panel2">
        <%= if present?(@visit.body) do %>
          <p class="text-parchment text-sm whitespace-pre-line mt-2">{@visit.body}</p>
        <% else %>
          <p class="text-parchment-dim text-sm mt-2 italic">{gettext("No notes recorded.")}</p>
        <% end %>
        <%!-- Everything the visit measured (6-H: the card showed only weight). --%>
        <div
          :if={MehungryWeb.VisitMeasurements.readings(@visit) != []}
          class="mt-3 pt-3 border-t border-ink-panel2"
        >
          <p class="text-xs text-parchment-dim mb-1">{gettext("Measurements")}</p>
          <ul class="flex flex-wrap gap-x-4 gap-y-1 text-sm text-parchment">
            <li :for={{label, value, unit} <- MehungryWeb.VisitMeasurements.readings(@visit)}>
              <span class="text-parchment-dim">{label}</span> {MehungryWeb.NumFmt.num(value)} {unit}
            </li>
          </ul>
        </div>
        <div :if={present?(@visit.todo)} class="mt-3 pt-3 border-t border-ink-panel2">
          <p class="text-xs text-parchment-dim mb-1">{gettext("To do")}</p>
          <p class="text-parchment text-sm whitespace-pre-line">{@visit.todo}</p>
        </div>
        <div :if={@visit.appointment} class="mt-3 pt-3 border-t border-ink-panel2">
          <p class="text-xs text-parchment-dim mb-1">{gettext("Linked appointment")}</p>
          <p class="text-parchment text-sm">
            {MehungryWeb.SessionTitle.for_professional(@visit.appointment)} — {MehungryWeb.DateFmt.strftime(
              @visit.appointment.scheduled_at,
              "%b %d, %Y"
            )}
          </p>
        </div>
        <div class="flex gap-2 mt-3 pt-3 border-t border-ink-panel2">
          <.action
            variant={:ghost}
            size={:sm}
            phx-click="edit_visit"
            phx-value-id={@visit.id}
            class="tap-target"
          >
            <.icon name="hero-pencil-square" class="w-3.5 h-3.5" /> {gettext("Edit")}
          </.action>
          <.action
            variant={:ghost}
            size={:sm}
            phx-click="delete_visit"
            phx-value-id={@visit.id}
            data-confirm={gettext("Delete this visit?")}
            class="tap-target text-error-500 hover:text-error-500"
          >
            <.icon name="hero-trash" class="w-3.5 h-3.5" /> {gettext("Delete")}
          </.action>
        </div>
      </div>
    </details>
    """
  end

  # ── Zone 3 (left): new-visit modal ──────────────────────────────────────────────────

  attr(:visit_form, :any, required: true)
  attr(:appointments, :list, default: [])

  attr(:draft_key, :string,
    default: nil,
    doc: "MehungryWeb.DraftKeeper key; nil = no draft keeping"
  )

  attr(:tz, :string, default: nil)
  attr(:editing, :boolean, default: false)
  attr(:reference_visit, :any, default: nil)

  # The form never covers its own context: the previous visit rides along in a
  # reference pane, and each measurement input carries a "last: X" hint — the
  # delta is the whole point of measuring.
  def visit_form_modal(assigns) do
    ~H"""
    <.modal id="new-visit-modal" show on_cancel={JS.push("cancel_visit")}>
      <h2 id="new-visit-modal-title" class="text-lg font-bold text-parchment mb-4">
        {if @editing, do: gettext("Edit visit"), else: gettext("New visit")}
      </h2>
      <div class={["grid grid-cols-1 gap-5", @reference_visit && "md:grid-cols-[1fr_14rem]"]}>
        <.form
          for={@visit_form}
          id="new-visit-form"
          phx-change="validate_visit"
          phx-submit="save_visit"
          phx-hook={@draft_key && "DraftKeeper"}
          data-draft-key={@draft_key}
          data-draft-notice="visit-draft-notice"
          class="space-y-4 min-w-0"
        >
          <p
            id="visit-draft-notice"
            phx-update="ignore"
            class="hidden text-xs rounded-lg border border-paprika/40 bg-paprika/10 text-parchment px-3 py-2"
            role="status"
          >
            {gettext("We restored what you typed before. Check it and save.")}
          </p>
          <%!-- Grouped as the session runs (P2-06): the session, the
               measurements against the last visit, then notes and plan. --%>
          <fieldset class="space-y-3">
            <legend class="text-xs uppercase tracking-wide font-semibold text-parchment-dim mb-2">
              {gettext("Session")}
            </legend>
            <%!-- The date gets the widest column so it is never cut off. --%>
            <%!-- The modality gets room for "Με φυσική παρουσία" (7-I). --%>
            <%!-- "Visit #" stays on one line ("Επίσκεψη #" wrapped and pushed its
                 box below the others). --%>
            <div class="grid grid-cols-[6.5rem_1fr] sm:grid-cols-[minmax(9.5rem,1fr)_6.5rem_minmax(12rem,1.2fr)] gap-4">
              <.field label={gettext("Visit date")} class="col-span-2 sm:col-span-1">
                <.input
                  field={@visit_form[:visit_date]}
                  type="date"
                  max={Date.to_iso8601(Mehungry.Time.local_today(@tz))}
                />
              </.field>
              <.field label={gettext("Visit #")} class="[&>label]:whitespace-nowrap">
                <.input field={@visit_form[:visit_number]} type="number" />
              </.field>
              <.field label={gettext("Modality")}>
                <.input
                  field={@visit_form[:modality]}
                  type="select"
                  options={[
                    {gettext("In person"), "in_person"},
                    {gettext("Phone"), "phone"},
                    {gettext("Online"), "online"}
                  ]}
                />
              </.field>
            </div>
            <.field :if={@appointments != []} label={gettext("Linked appointment")}>
              <.input
                field={@visit_form[:appointment_id]}
                type="select"
                prompt={gettext("— none —")}
                options={appointment_options(@appointments, @tz)}
              />
            </.field>
          </fieldset>

          <fieldset id="visit-measurements" class="pt-3 border-t border-ink-panel2">
            <legend class="text-xs uppercase tracking-wide font-semibold text-parchment-dim mb-2">
              {gettext("Measurements")}
            </legend>
            <div class="grid grid-cols-2 sm:grid-cols-3 gap-4">
              <.measurement_input
                :for={{field, unit} <- MehungryWeb.VisitMeasurements.inputs(@visit_form.data)}
                form={@visit_form}
                field={field}
                unit={unit}
                reference={@reference_visit && Map.get(@reference_visit, field)}
              />
              <.waist_hip_readout form={@visit_form} />
            </div>
          </fieldset>

          <fieldset class="pt-3 border-t border-ink-panel2 space-y-3">
            <legend class="text-xs uppercase tracking-wide font-semibold text-parchment-dim mb-2">
              {gettext("Notes and plan")}
            </legend>
            <.field label={gettext("Notes")}>
              <.input field={@visit_form[:body]} type="textarea" />
            </.field>
            <.field label={gettext("To do")}>
              <.input field={@visit_form[:todo]} type="textarea" />
            </.field>
          </fieldset>
          <%!-- Sticky (7-I): the form runs ~1,400 px; Save stays in reach. --%>
          <div
            id="visit-form-actions"
            class="sticky bottom-0 z-10 flex gap-2 py-3 bg-ink-panel border-t border-ink-panel2"
          >
            <.action variant={:primary} size={:sm} type="submit" phx-disable-with={gettext("Saving…")}>
              {if @editing, do: gettext("Save changes"), else: gettext("Save visit")}
            </.action>
            <.action variant={:ghost} size={:sm} type="button" phx-click="cancel_visit">
              {gettext("Cancel")}
            </.action>
          </div>
        </.form>

        <.visit_reference :if={@reference_visit} visit={@reference_visit} />
      </div>
    </.modal>
    """
  end

  attr(:form, :any, required: true)
  attr(:field, :atom, required: true)
  attr(:unit, :string, default: "")
  attr(:reference, :any, default: nil)

  # A measurement input with its unit inside the field and, under it, the change
  # since the last visit as the nutritionist types (or the last reading while
  # the field is empty).
  def measurement_input(assigns) do
    current = MehungryWeb.VisitMeasurements.parse(assigns.form[assigns.field].value)

    assigns =
      assign(assigns,
        delta: is_number(current) && is_number(assigns.reference) && current - assigns.reference,
        implausible:
          is_number(current) and
            not MehungryWeb.VisitMeasurements.plausible?(assigns.field, current)
      )

    ~H"""
    <div>
      <label for={@form[@field].id} class="block text-sm text-parchment-dim mb-1">
        {MehungryWeb.VisitMeasurements.label(@field)}
      </label>
      <div class="relative">
        <.input field={@form[@field]} type="text" inputmode="decimal" autocomplete="off" />
        <span
          aria-hidden="true"
          class="pointer-events-none absolute right-3 top-2.5 text-sm text-parchment-dim"
        >
          {@unit}
        </span>
      </div>
      <span
        :if={is_number(@delta)}
        data-implausible={@implausible}
        class={[
          "block text-xs mt-0.5 tabular-nums",
          if(@implausible, do: "text-status-crit font-semibold", else: "text-parchment-dim")
        ]}
      >
        <span :if={@implausible} aria-hidden="true">⚠</span>
        {gettext("%{arrow} %{value} %{unit} since last visit",
          arrow: change_arrow(@delta),
          value: MehungryWeb.NumFmt.num(Float.round(abs(@delta) * 1.0, 1)),
          unit: @unit
        )}
      </span>
      <.ref_hint :if={not is_number(@delta)} value={@reference} unit={@unit} />
    </div>
    """
  end

  defp change_arrow(delta) when delta > 0, do: "▲"
  defp change_arrow(delta) when delta < 0, do: "▼"
  defp change_arrow(_), do: "="

  attr(:form, :any, required: true)

  # The waist-to-hip ratio from what is typed in Waist and Hip.
  defp waist_hip_readout(assigns) do
    assigns =
      assign(assigns,
        ratio:
          Mehungry.Professionals.Anthropometrics.waist_hip_ratio(
            MehungryWeb.VisitMeasurements.parse(assigns.form[:waist_cm].value),
            MehungryWeb.VisitMeasurements.parse(assigns.form[:glutes_cm].value)
          )
      )

    ~H"""
    <div id="waist-hip-ratio">
      <span class="block text-sm text-parchment-dim mb-1">
        {MehungryWeb.VisitMeasurements.label(:waist_hip_ratio)}
      </span>
      <span class="block py-2 text-parchment tabular-nums">
        {if @ratio, do: MehungryWeb.MeasurementChart.fmt_metric("waist_hip_ratio", @ratio), else: "—"}
      </span>
      <span :if={is_nil(@ratio)} class="block text-xs text-parchment-dim">
        {gettext("From waist and hip")}
      </span>
    </div>
    """
  end

  attr(:value, :any, default: nil)
  attr(:unit, :string, default: "")

  # "last: 82.4 kg" under a measurement input — the previous reading, so a new
  # value is typed against a reference, not into a void.
  defp ref_hint(assigns) do
    ~H"""
    <span :if={@value} class="block text-xs text-parchment-dim mt-0.5 tabular-nums">
      {gettext("last: %{value} %{unit}", value: MehungryWeb.NumFmt.num(@value), unit: @unit)}
    </span>
    """
  end

  attr(:visit, :any, required: true)

  # Read-only pane beside the visit form: the previous visit's measurements,
  # note excerpt and agreed to-dos — what the session is checking in on.
  defp visit_reference(assigns) do
    assigns = assign(assigns, :measurements, reference_measurements(assigns.visit))

    ~H"""
    <aside class="bg-ink border border-ink-panel2 rounded-lg p-3 self-start text-sm">
      <p class="text-xs uppercase tracking-wide font-semibold text-parchment-dim mb-2">
        {gettext("Last visit")}
        <span :if={@visit.visit_date} class="normal-case font-normal">
          · {MehungryWeb.DateFmt.strftime(@visit.visit_date, "%b %d, %Y")}
        </span>
      </p>

      <dl :if={@measurements != []} class="space-y-1 mb-3">
        <div :for={{label, value, unit} <- @measurements} class="flex justify-between gap-2">
          <dt class="text-parchment-dim text-xs">{label}</dt>
          <dd class="text-parchment text-xs tabular-nums">{MehungryWeb.NumFmt.num(value)} {unit}</dd>
        </div>
      </dl>

      <p
        :if={present?(@visit.body)}
        class="text-parchment-dim text-xs whitespace-pre-line line-clamp-6"
      >
        {@visit.body}
      </p>

      <div :if={present?(@visit.todo)} class="mt-2 pt-2 border-t border-ink-panel2">
        <p class="text-xs uppercase tracking-wide font-semibold text-parchment-dim mb-1">
          {gettext("To do")}
        </p>
        <p class="text-parchment text-xs whitespace-pre-line line-clamp-4">{@visit.todo}</p>
      </div>
    </aside>
    """
  end

  defp reference_measurements(visit), do: MehungryWeb.VisitMeasurements.readings(visit)

  # ── Zone 0: client-details (record PII) modal ───────────────────────────────────────

  attr(:client_form, :any, required: true)

  def client_details_modal(assigns) do
    ~H"""
    <.modal
      id="client-details-modal"
      size={:sm}
      show
      on_cancel={JS.push("cancel_client_details")}
    >
      <h2 id="client-details-modal-title" class="text-lg font-bold text-parchment mb-4">
        {gettext("Client details")}
      </h2>
      <.form
        for={@client_form}
        id="client-details-form"
        phx-change="validate_client_details"
        phx-submit="save_client_details"
        class="space-y-4"
      >
        <.field label={gettext("Full name")}>
          <.input field={@client_form[:full_name]} type="text" />
        </.field>
        <div class="grid grid-cols-1 sm:grid-cols-2 gap-4">
          <.field label={gettext("Date of birth")}>
            <.input field={@client_form[:date_of_birth]} type="date" />
          </.field>
          <.field label={gettext("Email")}>
            <.input field={@client_form[:email]} type="email" autocomplete="off" />
          </.field>
          <.field label={gettext("Phone")}>
            <.input field={@client_form[:phone]} type="tel" autocomplete="off" />
          </.field>
          <.field label={gettext("Postal code")}>
            <.input field={@client_form[:postal_code]} type="text" />
          </.field>
        </div>
        <.field label={gettext("Address")}>
          <.input field={@client_form[:address]} type="text" />
        </.field>
        <.field label={gettext("Work / schedule")}>
          <.input field={@client_form[:work_schedule]} type="text" />
        </.field>
        <div class="flex gap-2 pt-1">
          <.action variant={:primary} size={:sm} type="submit" phx-disable-with={gettext("Saving…")}>
            {gettext("Save details")}
          </.action>
          <.action variant={:ghost} size={:sm} type="button" phx-click="cancel_client_details">
            {gettext("Cancel")}
          </.action>
        </div>
      </.form>
    </.modal>
    """
  end

  # ── Zone 3 (left): onboarding answers (read-only reference, collapsed) ────────────────

  defp questionnaire_sent_at(%{sent_at: %DateTime{} = at}), do: at
  defp questionnaire_sent_at(_), do: nil

  @doc "Whether the questionnaire went out in the last 24 hours (one a day at most)."
  def questionnaire_sent_recently?(progress) do
    case questionnaire_sent_at(progress) do
      nil -> false
      at -> DateTime.diff(DateTime.utc_now(), at) < 86_400
    end
  end

  attr(:progress, :map, default: nil)
  attr(:tz, :string, default: nil)
  attr(:can_email?, :boolean, default: true)

  # Shown while the client hasn't started the questionnaire: one click emails
  # them the link (a client without a login can't get email — fill it in
  # together instead).
  def questionnaire_request_card(assigns) do
    ~H"""
    <.panel_card class="mb-6">
      <div id="questionnaire-request" class="flex flex-wrap items-center gap-3">
        <.icon name="hero-clipboard-document-list" class="w-5 h-5 text-parchment-dim flex-none" />
        <p class="text-sm text-parchment flex-1 min-w-[12rem]">
          <%= if @can_email? and questionnaire_sent_at(@progress) do %>
            {gettext("Questionnaire sent on %{date} — no answers yet.",
              date:
                MehungryWeb.DateFmt.strftime(
                  MehungryWeb.LocalTime.local_date(questionnaire_sent_at(@progress), @tz),
                  "%b %d, %Y"
                )
            )}
          <% else %>
            {gettext("Your questionnaire hasn't been answered yet.")}
          <% end %>
          <span :if={not @can_email?} class="text-parchment-dim">
            {gettext("This client has no login, so fill it in with them at the session.")}
          </span>
        </p>
        <%= cond do %>
          <% not @can_email? -> %>
          <% questionnaire_sent_recently?(@progress) -> %>
            <span class="text-sm text-parchment-dim inline-flex items-center gap-1">
              <.icon name="hero-check" class="w-4 h-4" /> {gettext("Sent")}
            </span>
          <% questionnaire_sent_at(@progress) -> %>
            <.action variant={:secondary} size={:sm} phx-click="send_questionnaire">
              <.icon name="hero-paper-airplane" class="w-4 h-4" /> {gettext("Send again")}
            </.action>
          <% true -> %>
            <.action variant={:secondary} size={:sm} phx-click="send_questionnaire">
              <.icon name="hero-paper-airplane" class="w-4 h-4" /> {gettext("Send questionnaire")}
            </.action>
        <% end %>
      </div>
    </.panel_card>
    """
  end

  attr(:onboarding_answers, :list, default: [])
  attr(:onboarding_locale, :string, default: "en")
  attr(:progress, :map, default: nil)

  def onboarding_answers_panel(assigns) do
    ~H"""
    <.panel_card :if={@onboarding_answers != []} class="mb-6">
      <details class="group">
        <summary class="flex flex-wrap items-center gap-2 cursor-pointer select-none list-none">
          <.icon
            name="hero-chevron-right"
            class="w-4 h-4 text-parchment-dim transition-transform group-open:rotate-90"
          />
          <h2 class="text-base font-semibold text-parchment">
            {gettext("Onboarding answers")}
          </h2>
          <%= case @progress do %>
            <% %{state: :all_answered} -> %>
              <.status_badge tone={:ok} icon="hero-check-circle">
                {gettext("All answered")}
              </.status_badge>
            <% %{state: :started, answered: answered, total: total} -> %>
              <.status_badge tone={:warn} icon="hero-clock">
                {gettext("%{answered} of %{total} answered", answered: answered, total: total)}
              </.status_badge>
            <% _ -> %>
          <% end %>
        </summary>
        <dl class="space-y-3 mt-4">
          <div :for={{q, a} <- @onboarding_answers}>
            <dt class="text-xs font-semibold uppercase tracking-wide text-parchment-dim">
              {onboarding_prompt(q, a, @onboarding_locale)}
            </dt>
            <dd class="text-parchment text-sm mt-0.5">
              {onboarding_answer_text(q, a, @onboarding_locale)}
            </dd>
          </div>
        </dl>
      </details>
    </.panel_card>
    """
  end

  attr(:questions, :list, required: true)
  attr(:answers, :map, default: %{})
  attr(:locale, :string, default: "en")

  @doc """
  The nutritionist's own questionnaire items (5-F: "Only for me" questions such
  as Observations): never shown to the client, filled in here.
  """
  def clinician_questions_panel(assigns) do
    ~H"""
    <.panel_card id="clinician-questions" class="mb-6">
      <h2 class="text-base font-semibold text-parchment">{gettext("Your assessment")}</h2>
      <p class="text-xs text-parchment-dim mb-4 inline-flex items-center gap-1">
        <.icon name="hero-eye-slash" class="w-3.5 h-3.5" />
        {gettext("Only you see these. They are not part of the client's questionnaire.")}
      </p>
      <form id="clinician-questions-form" phx-submit="save_clinician_answers" class="space-y-4">
        <div :for={q <- @questions}>
          <label
            for={"clinician-answer-#{q.id}"}
            class="block text-xs font-semibold uppercase tracking-wide text-parchment-dim mb-1"
          >
            {Mehungry.Onboarding.Question.prompt(q, @locale)}
          </label>
          <.clinician_answer_input question={q} answer={Map.get(@answers, q.id)} locale={@locale} />
        </div>
        <div
          id="clinician-questions-actions"
          class="sticky bottom-0 z-10 flex gap-2 py-3 bg-ink-panel border-t border-ink-panel2"
        >
          <.action variant={:secondary} size={:sm} type="submit">{gettext("Save")}</.action>
        </div>
      </form>
    </.panel_card>
    """
  end

  attr(:question, :any, required: true)
  attr(:answer, :any, default: nil)
  attr(:locale, :string, default: "en")

  defp clinician_answer_input(%{question: %{question_type: "single_choice"}} = assigns) do
    ~H"""
    <select
      id={"clinician-answer-#{@question.id}"}
      name={"answers[#{@question.id}][selected_options][]"}
      class="w-full max-w-sm bg-ink border border-ink-panel2 rounded-lg px-3 py-1.5 text-parchment text-sm"
    >
      <option value="">—</option>
      <option
        :for={opt <- @question.options}
        value={opt.key}
        selected={@answer && opt.key in (@answer.selected_options || [])}
      >
        {Mehungry.Onboarding.QuestionOption.label(opt, @locale)}
      </option>
    </select>
    """
  end

  defp clinician_answer_input(%{question: %{question_type: "multi_choice"}} = assigns) do
    ~H"""
    <div id={"clinician-answer-#{@question.id}"} class="flex flex-wrap gap-3">
      <input type="hidden" name={"answers[#{@question.id}][selected_options][]"} value="" />
      <label :for={opt <- @question.options} class="inline-flex items-center gap-1.5 text-sm">
        <input
          type="checkbox"
          name={"answers[#{@question.id}][selected_options][]"}
          value={opt.key}
          checked={@answer && opt.key in (@answer.selected_options || [])}
          class="rounded border-ink-panel2 bg-ink text-paprika"
        />
        {Mehungry.Onboarding.QuestionOption.label(opt, @locale)}
      </label>
    </div>
    """
  end

  defp clinician_answer_input(%{question: %{value_kind: "number"}} = assigns) do
    ~H"""
    <input
      id={"clinician-answer-#{@question.id}"}
      type="number"
      step="any"
      name={"answers[#{@question.id}][value_text]"}
      value={@answer && @answer.value_text}
      class="w-full max-w-[10rem] bg-ink border border-ink-panel2 rounded-lg px-3 py-1.5 text-parchment text-sm"
    />
    """
  end

  defp clinician_answer_input(assigns) do
    ~H"""
    <textarea
      id={"clinician-answer-#{@question.id}"}
      name={"answers[#{@question.id}][value_text]"}
      rows="2"
      class="w-full bg-ink border border-ink-panel2 rounded-lg px-3 py-1.5 text-parchment text-sm"
    >{@answer && @answer.value_text}</textarea>
    """
  end

  # ── Zone 3 (right): messages ─────────────────────────────────────────────────────────

  attr(:messages, :list, required: true)
  attr(:current_user_id, :integer, required: true)
  attr(:message_body, :string, default: "")
  attr(:client_name, :string, default: nil)
  attr(:unread_count, :integer, default: 0)
  attr(:tz, :string, default: nil)
  attr(:no_login?, :boolean, default: false)

  # Opening this tab is the read receipt (handled server-side in
  # `handle_params`), so the thread is never marked read just by loading the
  # client file on another tab.
  def messages_panel(assigns) do
    ~H"""
    <.panel_card class="mb-6">
      <div class="flex items-center gap-2 mb-3">
        <h2 class="text-base font-semibold text-parchment inline-flex items-center gap-2">
          <.icon name="hero-chat-bubble-left-right" class="w-4 h-4 text-basil" />
          {gettext("Messages with %{name}", name: @client_name)}
        </h2>
        <span
          :if={@unread_count > 0}
          class="px-2 py-0.5 rounded-full bg-paprika/15 text-paprika-soft text-xs font-semibold tabular-nums"
        >
          {gettext("%{count} new", count: @unread_count)}
        </span>
      </div>
      <p
        :if={@no_login?}
        id="messages-no-login"
        class="mb-3 text-xs rounded-lg border border-ink-panel2 bg-ink-panel2/40 text-parchment-dim px-3 py-2"
      >
        {gettext(
          "This client isn't connected yet, so they can't read messages here. Send them their link with “Get their link” at the top of this page."
        )}
      </p>
      <.message_thread
        messages={@messages}
        current_user_id={@current_user_id}
        body={@message_body}
        height_class=""
        tz={@tz}
        placeholder={gettext("Message your client…")}
      />
    </.panel_card>
    """
  end

  # ── Daily exchanges (worklist Phase 4) ───────────────────────────────────────

  attr(:plan, :map, required: true)
  attr(:meals, :map, default: %{})
  # The client's calorie range (CalorieBand) — the same one the Energy card, the
  # calendar and the AI draft use (5-A).
  attr(:band, :any, default: nil)
  attr(:saved?, :boolean, default: false)
  attr(:need, :any, default: nil, doc: "the energy need in pregnancy, kcal (10-B)")

  @doc """
  The client's daily exchanges per group, with what they add up to — set
  here, printed with the meal plan.
  """
  def exchange_plan_panel(assigns) do
    totals = Mehungry.Food.Exchanges.totals(assigns.plan)

    off_band? =
      case assigns.band do
        %{min: min, max: max} -> totals.kcal > 0 and (totals.kcal < min or totals.kcal > max)
        _ -> false
      end

    # More than 10% off the energy need in pregnancy (10-B).
    need_gap? =
      is_number(assigns.need) and totals.kcal > 0 and
        abs(totals.kcal - assigns.need) > assigns.need * 0.1

    assigns =
      assign(assigns,
        totals: totals,
        off_band?: off_band?,
        need_gap?: need_gap?,
        gaps: Mehungry.Food.Exchanges.allocation_gaps(assigns.plan, assigns.meals)
      )

    ~H"""
    <.panel_card id="exchange-plan" class="mb-6">
      <div class="flex flex-wrap items-baseline justify-between gap-2 mb-1">
        <h2 class="text-base font-semibold text-parchment inline-flex items-center gap-2">
          <.icon name="hero-scale" class="w-4 h-4 text-basil" /> {gettext("Daily exchanges")}
        </h2>
        <.link
          navigate={~p"/nutritionist/exchange-lists"}
          class="text-xs text-paprika hover:underline"
        >
          {gettext("See the exchange lists")}
        </.link>
      </div>
      <p class="text-xs text-parchment-dim mb-4">
        {gettext(
          "How many exchanges of each group a day, and how they spread over the meals. A group split over the meals adds up to its day; one that isn't keeps the day's number. They print with the meal plan, with the list of foods for each group."
        )}
      </p>
      <form id="exchange-plan-form" phx-change="preview_exchange_plan" phx-submit="save_exchange_plan">
        <%!-- Groups down, meals across, the day last (5-G). --%>
        <div class="overflow-x-auto -mx-1 px-1">
          <table id="exchange-grid" class="w-full text-sm">
            <thead>
              <tr class="text-left text-xs uppercase tracking-wide text-parchment-dim">
                <th scope="col" class="py-1 pr-2 font-semibold">{gettext("Group")}</th>
                <th
                  :for={meal <- Mehungry.Food.Exchanges.meal_keys()}
                  scope="col"
                  class="py-1 px-1 font-semibold text-center"
                >
                  {MehungryWeb.MealTypeLabels.label(meal)}
                </th>
                <th scope="col" class="py-1 pl-2 font-semibold text-center border-l border-ink-panel2">
                  {gettext("Day")}
                </th>
              </tr>
            </thead>
            <tbody class="divide-y divide-ink-panel2">
              <tr :for={g <- Mehungry.Food.Exchanges.groups()} id={"exchange-row-#{g.key}"}>
                <th
                  scope="row"
                  class="py-1.5 pr-2 text-left font-medium text-parchment whitespace-nowrap"
                >
                  {MehungryWeb.ExchangeLabels.group_label(g.key)}
                </th>
                <td :for={meal <- Mehungry.Food.Exchanges.meal_keys()} class="py-1.5 px-1">
                  <input
                    type="number"
                    name={"exchange[meals][#{meal}][#{g.key}]"}
                    value={format_count(get_in(@meals, [meal, g.key]))}
                    min="0"
                    max="30"
                    step="0.5"
                    inputmode="decimal"
                    aria-label={
                      gettext("%{group} at %{meal}",
                        group: MehungryWeb.ExchangeLabels.group_label(g.key),
                        meal: MehungryWeb.MealTypeLabels.label(meal)
                      )
                    }
                    class="w-14 rounded-lg border px-2 py-1.5 text-sm tabular-nums text-center"
                  />
                </td>
                <td class="py-1.5 pl-2 text-center border-l border-ink-panel2">
                  <%= if Mehungry.Food.Exchanges.split_sum(@meals, g.key) do %>
                    <span class="font-semibold tabular-nums text-parchment">
                      {format_count(Map.get(@plan, g.key, 0))}
                    </span>
                  <% else %>
                    <input
                      type="number"
                      name={"exchange[day][#{g.key}]"}
                      value={format_count(Map.get(@plan, g.key))}
                      min="0"
                      max="30"
                      step="0.5"
                      inputmode="decimal"
                      aria-label={
                        gettext("%{group} a day",
                          group: MehungryWeb.ExchangeLabels.group_label(g.key)
                        )
                      }
                      class="w-16 rounded-lg border px-2 py-1.5 text-sm tabular-nums text-center"
                    />
                  <% end %>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
        <div class="mt-4 flex flex-wrap items-center justify-between gap-3">
          <p id="exchange-totals" class="text-sm tabular-nums">
            <span class={["font-semibold", if(@off_band?, do: "text-status-warn", else: "text-basil")]}>
              {round(@totals.kcal)} kcal
            </span>
            <span class="text-parchment-dim">
              · {gettext("C %{c} g · P %{p} g · F %{f} g",
                c: round(@totals.carbs),
                p: round(@totals.protein),
                f: round(@totals.fat)
              )}
            </span>
            <span :if={@band} class="text-parchment-dim">
              · {gettext("plan range %{min}–%{max} kcal", min: @band.min, max: @band.max)}
            </span>
            <span :if={@off_band?} id="exchange-off-band" class="text-status-warn">
              · {gettext("outside the range")}
            </span>
            <span :if={@need_gap?} id="exchange-need-gap" class="block text-status-warn">
              {gettext("The exchanges give about %{kcal} kcal — the need in pregnancy is %{need}.",
                kcal: round(@totals.kcal),
                need: @need
              )}
            </span>
            <span :if={@gaps != []} id="exchange-allocation-gaps" class="block text-status-warn">
              {gettext("Not split into meals yet: %{groups}.",
                groups: Enum.map_join(@gaps, ", ", &MehungryWeb.ExchangeLabels.group_label/1)
              )}
            </span>
          </p>
          <div class="flex items-center gap-3">
            <span :if={@saved?} class="inline-flex items-center gap-1 text-xs text-status-ok">
              <.icon name="hero-check-circle" class="w-4 h-4" /> {gettext("Saved")}
            </span>
            <.action variant={:secondary} size={:sm} type="submit">
              {gettext("Save exchanges")}
            </.action>
          </div>
        </div>
      </form>
    </.panel_card>
    """
  end

  @doc """
  A stored height (metres) shown in centimetres, the unit Greek forms use; a
  value as typed (a string from the form params) is left alone. The intake
  changeset accepts either unit (5-A).
  """
  def height_cm_value(h) when is_number(h) and h > 0 and h <= 3, do: round(h * 100)
  def height_cm_value(h), do: h

  defp format_count(nil), do: nil
  defp format_count(n) when is_number(n) and n == trunc(n), do: trunc(n)
  defp format_count(n), do: n

  # ── Research for this client (worklist P2-10) ─────────────────────────────────

  attr(:conditions, :list, required: true)
  attr(:notes, :map, required: true)
  attr(:papers, :map, default: %{})
  attr(:client_id, :any, required: true)

  @per_condition 3

  @doc """
  The nutritionist's own saved findings for each of the client's conditions,
  with a link into the research for that condition. A note reaches the client
  only when the nutritionist puts it into a message or the plan brief, as a
  draft they rewrite first.
  """
  def research_panel(assigns) do
    assigns = assign(assigns, :per_condition, @per_condition)

    ~H"""
    <.panel_card id="client-research" class="mb-6">
      <h2 class="text-base font-semibold text-parchment inline-flex items-center gap-2 mb-1">
        <.icon name="hero-book-open" class="w-4 h-4 text-basil" />
        {gettext("Research for this client")}
      </h2>

      <p :if={@conditions == []} class="text-sm text-parchment-dim">
        {gettext("Add the client's health conditions to see your saved findings for them here.")}
        <.link
          patch={~p"/nutritionist/clients/#{@client_id}?tab=record"}
          class="text-basil hover:underline"
        >
          {gettext("Add a condition")}
        </.link>
      </p>

      <div :if={@conditions != []} class="space-y-5 mt-3">
        <section
          :for={condition <- @conditions}
          id={"client-research-#{condition.id}"}
          class="border-t border-ink-panel2 pt-3 first:border-t-0 first:pt-0"
        >
          <% notes = Map.get(@notes, condition.id, []) %>
          <% papers = Map.get(@papers, condition.id, []) %>
          <div class="flex flex-wrap items-baseline justify-between gap-2 mb-2">
            <h3 class="text-sm font-semibold text-parchment">
              {gettext("Your saved findings for %{name}", name: condition.name)}
            </h3>
            <.link
              navigate={~p"/nutritionist/research/#{condition.id}"}
              class="text-xs text-basil hover:underline inline-flex items-center gap-1"
            >
              {gettext("Open research for %{name}", name: condition.name)}
              <.icon name="hero-arrow-right" class="w-3 h-3" />
            </.link>
          </div>

          <p :if={notes == [] and papers == []} class="text-sm text-parchment-dim italic">
            {gettext("Nothing saved yet. Save findings from the research to see them here.")}
          </p>

          <%!-- Saved papers the nutritionist tagged with this condition. --%>
          <ul :if={papers != []} class="mb-2 space-y-1">
            <li
              :for={saved <- Enum.take(papers, @per_condition)}
              id={"research-paper-#{condition.id}-#{saved.study_id}"}
              class="text-sm flex items-start gap-1.5"
            >
              <.icon name="hero-document-text" class="w-4 h-4 text-parchment-dim shrink-0 mt-0.5" />
              <.link
                navigate={~p"/nutritionist/research/papers/#{saved.study_id}"}
                class="text-parchment hover:text-basil hover:underline line-clamp-2"
              >
                {saved.study.title || gettext("PMID %{pmid}", pmid: saved.study.pmid)}
              </.link>
            </li>
          </ul>
          <.link
            :if={length(papers) > @per_condition}
            navigate={~p"/nutritionist/research/papers"}
            class="mb-2 inline-block text-xs text-basil hover:underline"
          >
            {gettext("All %{count} saved papers", count: length(papers))}
          </.link>

          <ul :if={notes != []} class="space-y-2">
            <li
              :for={note <- Enum.take(notes, @per_condition)}
              id={"research-note-#{note.id}"}
              class="rounded-lg border border-ink-panel2 bg-ink-panel2/30 px-3 py-2"
            >
              <p class="text-sm text-parchment whitespace-pre-line line-clamp-4">{note.body}</p>
              <div class="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1 text-xs">
                <a
                  :if={note_source_url(note)}
                  href={note_source_url(note)}
                  target="_blank"
                  rel="noopener"
                  class="text-parchment-dim hover:text-parchment hover:underline"
                >
                  {gettext("Source")}
                </a>
                <span :if={note.kind == "custom"} class="text-parchment-dim">
                  {gettext("Your note")}
                </span>
                <button
                  type="button"
                  phx-click="use_note"
                  phx-value-id={note.id}
                  phx-value-to="message"
                  class="text-basil hover:underline"
                >
                  {gettext("Use in a message")}
                </button>
                <button
                  type="button"
                  phx-click="use_note"
                  phx-value-id={note.id}
                  phx-value-to="plan"
                  class="text-basil hover:underline"
                >
                  {gettext("Use in the plan brief")}
                </button>
              </div>
            </li>
          </ul>

          <.link
            :if={length(notes) > @per_condition}
            navigate={~p"/nutritionist/research/notes?condition_id=#{condition.id}"}
            class="mt-2 inline-block text-xs text-basil hover:underline"
          >
            {gettext("All %{count} saved findings", count: length(notes))}
          </.link>
        </section>
      </div>
    </.panel_card>
    """
  end

  defp note_source_url(%{study: %{pmid: pmid}}) when is_integer(pmid),
    do: "https://pubmed.ncbi.nlm.nih.gov/#{pmid}/"

  defp note_source_url(_), do: nil

  attr(:id, :string, required: true)

  @doc "Reminder shown after a research note was put into a draft (P2-10)."
  def note_draft_hint(assigns) do
    ~H"""
    <div
      id={@id}
      class="mb-3 flex items-start justify-between gap-3 rounded-lg border border-basil/40 bg-basil/10 px-3 py-2 text-sm text-parchment"
    >
      <p>
        {gettext(
          "Added from your research notes. Put it in your own words before you send it — nothing has been sent."
        )}
      </p>
      <button
        type="button"
        phx-click="dismiss_note_hint"
        aria-label={gettext("Dismiss")}
        class="text-parchment-dim hover:text-parchment"
      >
        <.icon name="hero-x-mark" class="w-4 h-4" />
      </button>
    </div>
    """
  end

  # ── Plan: one status line (8-H) ────────────────────────────────────────────

  attr(:client_id, :any, required: true)
  attr(:week, Date, required: true)

  attr(:state, :atom,
    required: true,
    doc: ":drafting | :draft | :failed | :sent | :planned | :empty"
  )

  attr(:meal_count, :integer, default: 0)
  attr(:delivery, :any, default: nil, doc: "`PlanDrafts.delivery/3`")
  attr(:band, :any, default: nil, doc: "`CalorieBand`: the client's range")
  attr(:tz, :string, default: nil)

  @doc """
  Where the client's week stands, in one line, and the way to the Plan — where
  the week is built, reviewed, sent and printed (8-H): "Week 7–13 Dec · draft
  to review · 1660–1868 kcal · Open the plan →".
  """
  def plan_status(assigns) do
    ~H"""
    <.panel_card id="plan-status" class="mb-6">
      <div class="flex flex-wrap items-center justify-between gap-3">
        <p class="text-sm text-parchment tabular-nums">
          <.icon name="hero-calendar-days" class="w-4 h-4 text-basil inline" />
          <span class="font-medium">
            {gettext("Week %{from} – %{to}",
              from: MehungryWeb.DateFmt.strftime(@week, "%-d %b"),
              to: MehungryWeb.DateFmt.strftime(Date.add(@week, 6), "%-d %b")
            )}
          </span>
          · <span id="plan-status-state" class={state_class(@state)}>{plan_state_text(assigns)}</span>
          <span :if={@band} id="plan-status-range" class="text-parchment-dim">
            · {gettext("%{min}–%{max} kcal", min: @band.min, max: @band.max)}
          </span>
        </p>
        <.action
          id="open-plan"
          variant={:secondary}
          size={:sm}
          navigate={~p"/nutritionist/clients/#{@client_id}/plan/#{Date.to_iso8601(@week)}"}
        >
          {gettext("Open the plan")} <.icon name="hero-arrow-right" class="w-4 h-4" />
        </.action>
      </div>
    </.panel_card>
    """
  end

  defp plan_state_text(%{state: :drafting}), do: gettext("AI drafting")
  defp plan_state_text(%{state: :draft}), do: gettext("draft to review")
  defp plan_state_text(%{state: :failed}), do: gettext("the AI draft did not finish")
  defp plan_state_text(%{state: :empty}), do: gettext("nothing planned")

  defp plan_state_text(%{state: :planned, meal_count: n}),
    do: ngettext("1 meal planned · not sent", "%{count} meals planned · not sent", n)

  defp plan_state_text(%{state: :sent, delivery: d, tz: tz}) do
    sent =
      gettext("sent %{date}", date: MehungryWeb.LocalTime.strftime(d.sent_at, tz, "%-d %b"))

    cond do
      d.client_seen_at ->
        sent <>
          " · " <>
          gettext("seen %{date}",
            date: MehungryWeb.LocalTime.strftime(d.client_seen_at, tz, "%-d %b")
          )

      d.seen_known? ->
        sent <> " · " <> gettext("not opened yet")

      true ->
        sent
    end
  end

  defp state_class(state) when state in [:draft, :planned], do: "text-status-warn"
  defp state_class(:failed), do: "text-status-crit"
  defp state_class(:sent), do: "text-status-ok"
  defp state_class(_), do: "text-parchment-dim"

  # ── Zone 4: history (appointments / ratings / plans) ──────────────────────────────────

  # ── Packages the client bought (C-4) ─────────────────────────────────────────────────

  attr(:packages, :list, required: true)
  attr(:package_services, :list, required: true)

  # Each live package with its sessions used, booked and left; the nutritionist
  # can add one sold outside the app and remove one. Sessions are counted
  # against a package from the session dialog on the calendar.
  def packages_panel(assigns) do
    ~H"""
    <.panel_card id="client-packages" class="mb-6">
      <h2 class="text-base font-semibold text-parchment mb-4">{gettext("Packages")}</h2>
      <ul :if={@packages != []} class="space-y-3 mb-4">
        <li
          :for={package <- @packages}
          data-package-id={package.id}
          class="flex flex-wrap items-start justify-between gap-x-3 gap-y-1 border-b border-ink-panel2 pb-3 last:border-0"
        >
          <div class="min-w-0">
            <p class="text-parchment text-sm font-medium">
              {gettext("%{name} · %{count} sessions", name: package.name, count: package.total)}
            </p>
            <p class="text-parchment-dim text-xs mt-0.5">
              {gettext("%{used} used · %{booked} booked · %{left} left",
                used: package.used,
                booked: package.booked,
                left: package.left
              )}
            </p>
          </div>
          <button
            type="button"
            phx-click="remove_package"
            phx-value-id={package.id}
            data-confirm={
              gettext("Remove this package? Sessions counted against it will show as unpaid again.")
            }
            class="text-xs text-parchment-dim hover:text-parchment underline underline-offset-2"
          >
            {gettext("Remove")}
          </button>
        </li>
      </ul>
      <%= if @package_services == [] do %>
        <p class="text-parchment-dim text-sm">
          <.link navigate="/nutritionist/payments" class="underline underline-offset-2">
            {gettext("No package on your price list yet. Add one on the Payments page.")}
          </.link>
        </p>
      <% else %>
        <form id="add-package-form" phx-submit="add_package" class="flex flex-wrap items-end gap-2">
          <select
            name="professional_service_id"
            aria-label={gettext("Packages")}
            class="min-w-0 max-w-full rounded-lg border border-ink-panel2 bg-ink pl-3 pr-8 py-1.5 text-sm text-parchment"
          >
            <option :for={service <- @package_services} value={service.id}>
              {gettext("%{name} · %{count} sessions",
                name: service.name,
                count: service.session_count
              )}
            </option>
          </select>
          <input
            type="number"
            name="sessions_total"
            min="1"
            max="200"
            inputmode="numeric"
            placeholder={gettext("Sessions")}
            aria-label={gettext("Sessions")}
            class="w-32 rounded-lg border border-ink-panel2 bg-ink px-3 py-1.5 text-sm text-parchment"
          />
          <.action type="submit" variant={:secondary} size={:sm}>
            {gettext("Add package")}
          </.action>
        </form>
      <% end %>
    </.panel_card>
    """
  end

  attr(:appointments, :list, required: true)
  attr(:noted_appointment_ids, :any, required: true)
  attr(:tz, :string, default: nil)
  attr(:package_ids, :list, default: [])

  # Upcoming and past appointments listed apart: an appointment that hasn't
  # happened yet is not "history". Upcoming runs soonest-first; past runs
  # newest-first (the order the list arrives in).
  def appointment_history(assigns) do
    now = NaiveDateTime.utc_now()

    {upcoming, past} =
      Enum.split_with(assigns.appointments, fn a ->
        match?(%NaiveDateTime{}, a.scheduled_at) and
          NaiveDateTime.compare(a.scheduled_at, now) == :gt and
          a.status not in ["cancelled", "declined"]
      end)

    assigns =
      assigns
      |> assign(:upcoming, Enum.sort_by(upcoming, & &1.scheduled_at, NaiveDateTime))
      |> assign(:past, past)

    ~H"""
    <.panel_card>
      <h2 class="text-base font-semibold text-parchment mb-4">
        {gettext("Appointments")}
      </h2>
      <%= if Enum.empty?(@appointments) do %>
        <p class="text-parchment-dim text-sm">{gettext("No appointments yet.")}</p>
      <% else %>
        <div :if={@upcoming != []} class="mb-4">
          <h3 class="text-xs uppercase tracking-wide font-semibold text-parchment-dim mb-2">
            {gettext("Upcoming")}
          </h3>
          <div class="space-y-3">
            <.appointment_line
              :for={appt <- @upcoming}
              appt={appt}
              tz={@tz}
              noted?={false}
              from_package?={appt.client_package_id in @package_ids}
            />
          </div>
        </div>
        <div :if={@past != []}>
          <h3 class="text-xs uppercase tracking-wide font-semibold text-parchment-dim mb-2">
            {gettext("Past")}
          </h3>
          <.show_more
            :let={appt}
            items={@past}
            class="space-y-3"
            label={
              &ngettext("Show %{count} earlier appointment", "Show %{count} earlier appointments", &1)
            }
          >
            <.appointment_line
              appt={appt}
              tz={@tz}
              noted?={MapSet.member?(@noted_appointment_ids, appt.id)}
              from_package?={appt.client_package_id in @package_ids}
            />
          </.show_more>
        </div>
      <% end %>
    </.panel_card>
    """
  end

  attr(:appt, :any, required: true)
  attr(:tz, :string, default: nil)
  attr(:noted?, :boolean, default: false)
  attr(:from_package?, :boolean, default: false)

  defp appointment_line(assigns) do
    ~H"""
    <div class="border-b border-ink-panel2 pb-3 last:border-0">
      <div class="flex items-start justify-between">
        <p class="text-parchment text-sm font-medium">
          {MehungryWeb.SessionTitle.for_professional(@appt)}
        </p>
        <span class="flex items-center gap-2 shrink-0 ml-2">
          <%!-- A confirmed session is the normal case and carries no chip (C-1). --%>
          <span
            :if={@appt.status != "accepted"}
            data-appointment-status={@appt.status}
            class={[
              "shrink-0 rounded-full border px-2 py-0.5 text-[11px] leading-4",
              if(@appt.status == "requested",
                do: "border-status-warn/50 text-status-warn",
                else: "border-ink-panel2 text-parchment-dim"
              )
            ]}
          >
            {MehungryWeb.AppointmentStatusLabels.label(@appt.status)}
          </span>
          <span class="text-parchment-dim text-xs tabular-nums">
            {MehungryWeb.LocalTime.strftime(@appt.scheduled_at, @tz, "%b %d, %Y · %H:%M")}
          </span>
        </span>
      </div>
      <p :if={@appt.notes} class="text-parchment-dim text-xs mt-1">{@appt.notes}</p>
      <span
        :if={@from_package?}
        data-from-package
        class="inline-flex items-center mt-1.5 px-2 py-0.5 rounded-full border border-ink-panel2 text-parchment-dim text-xs"
      >
        {gettext("From package")}
      </span>
      <span
        :if={@noted?}
        class="inline-flex items-center gap-1 mt-1.5 px-2 py-0.5 rounded-full bg-basil/15 text-basil text-xs"
      >
        <.icon name="hero-check" class="w-3 h-3" /> {gettext("Visit note recorded")}
      </span>
    </div>
    """
  end

  attr(:ratings, :list, required: true)

  def ratings_panel(assigns) do
    ~H"""
    <.panel_card>
      <h2 class="text-base font-semibold text-parchment mb-4">
        {gettext("Meal Plan Ratings")}
      </h2>
      <%= if Enum.empty?(@ratings) do %>
        <p class="text-parchment-dim text-sm">{gettext("No ratings submitted yet.")}</p>
      <% else %>
        <.show_more
          :let={rating}
          items={@ratings}
          class="space-y-3"
          label={&ngettext("Show %{count} more rating", "Show %{count} more ratings", &1)}
        >
          <div class="border-b border-ink-panel2 pb-3 last:border-0">
            <div class="flex items-center justify-between">
              <div class="flex items-center gap-1">
                <.rating_stars score={rating.score} />
                <span class={[
                  "text-xs px-2 py-0.5 rounded-full ml-1",
                  "bg-ink-panel2 text-parchment-dim"
                ]}>
                  {String.capitalize(rating.rating_type)}
                </span>
              </div>
              <span class="text-parchment-dim text-xs">
                {MehungryWeb.DateFmt.strftime(rating.inserted_at, "%b %d")}
              </span>
            </div>
            <p :if={rating.comment} class="text-parchment-dim text-xs mt-1 italic">
              "{rating.comment}"
            </p>
          </div>
        </.show_more>
      <% end %>
    </.panel_card>
    """
  end

  attr(:score, :integer, required: true)

  defp rating_stars(assigns) do
    ~H"""
    <span class="inline-flex items-center gap-1" aria-label={gettext("%{score} of 5", score: @score)}>
      <.icon
        :for={i <- 1..5}
        name="hero-star-solid"
        aria-hidden="true"
        class={"w-4 h-4 " <> if(i <= @score, do: "text-warning-500", else: "text-ink-panel2")}
      />
    </span>
    """
  end

  attr(:meal_plans, :list, required: true)

  def meal_plan_history(assigns) do
    ~H"""
    <.panel_card class="mt-6">
      <h2 class="text-base font-semibold text-parchment mb-4">
        {gettext("Meal Plan History")}
      </h2>
      <%= if Enum.empty?(@meal_plans) do %>
        <p class="text-parchment-dim text-sm">{gettext("No meal plans yet.")}</p>
      <% else %>
        <div class="space-y-2">
          <div
            :for={plan <- @meal_plans}
            class="flex items-center justify-between py-2 border-b border-ink-panel2 last:border-0"
          >
            <div>
              <p class="text-parchment text-sm">{plan.title}</p>
              <p class="text-parchment-dim text-xs">{plan.description}</p>
            </div>
            <span class="text-parchment-dim text-xs">
              {MehungryWeb.DateFmt.strftime(plan.inserted_at, "%b %d, %Y")}
            </span>
          </div>
        </div>
      <% end %>
    </.panel_card>
    """
  end

  # ── presentation-only helpers (moved out of the LiveView) ─────────────────────────────

  def present?(val), do: is_binary(val) and String.trim(val) != ""

  def modality_label("phone"), do: gettext("Phone")
  def modality_label("online"), do: gettext("Online")
  def modality_label(_), do: gettext("In person")

  defp detail_value(%{details: details}, key) when is_map(details), do: Map.get(details, key)
  defp detail_value(_, _), do: nil

  defp recall_value(%{details: details}, key) when is_map(details) do
    case Map.get(details, "recall_24h") do
      recall when is_map(recall) -> Map.get(recall, key)
      _ -> nil
    end
  end

  defp recall_value(_, _), do: nil

  defp appointment_options(appointments, tz) do
    for a <- appointments do
      {"#{MehungryWeb.LocalTime.strftime(a.scheduled_at, tz, "%b %d, %Y · %H:%M")} — #{MehungryWeb.SessionTitle.for_professional(a)}",
       a.id}
    end
  end

  defp onboarding_prompt(nil, a, _locale), do: a.prompt_snapshot || "—"
  defp onboarding_prompt(q, _a, locale), do: Mehungry.Onboarding.Question.prompt(q, locale)

  defp onboarding_answer_text(q, a, locale) do
    cond do
      a.value_text not in [nil, ""] -> a.value_text
      a.selected_options not in [nil, []] -> option_labels(q, a.selected_options, locale)
      true -> "—"
    end
  end

  defp option_labels(nil, keys, _locale), do: Enum.join(keys, ", ")

  defp option_labels(q, keys, locale) do
    q.options
    |> Enum.filter(&(&1.key in keys))
    |> Enum.map(&Mehungry.Onboarding.QuestionOption.label(&1, locale))
    |> case do
      [] -> Enum.join(keys, ", ")
      labels -> Enum.join(labels, ", ")
    end
  end

  # ── tiny presentation utilities ───────────────────────────────────────────────────────

  defp numeric_age(n) when is_integer(n), do: n

  defp numeric_age(s) when is_binary(s) do
    case Integer.parse(String.trim(s)) do
      {n, _} -> n
      :error -> nil
    end
  end

  defp numeric_age(_), do: nil

  attr(:pregnancy, :map, required: true)
  attr(:phase, :string, default: nil)

  # In pregnancy (8-G) the BMI card follows the pregnancy: the week, the weight
  # gained against IOM 2009 for this week, the pre-pregnancy BMI, and GDM.
  defp pregnancy_card(assigns) do
    ~H"""
    <span id="pregnancy-card" class="text-xl font-semibold text-basil leading-tight tabular-nums">
      {if @pregnancy.weeks,
        do: gettext("Week %{weeks}", weeks: @pregnancy.weeks),
        else: gettext("Pregnant")}
    </span>
    <span :if={@pregnancy.trimester} class="text-parchment-dim text-xs">
      {gettext("Trimester %{t}", t: @pregnancy.trimester)}<span :if={@pregnancy.breastfeeding?}> · {gettext(
        "breastfeeding"
      )}</span>
    </span>
    <span
      :if={@pregnancy.gain_kg && @pregnancy.expected}
      id="pregnancy-gain"
      class="text-parchment-dim text-xs tabular-nums"
    >
      {gettext("Gained %{gain} kg · IOM 2009 for now: %{lo}–%{hi} kg",
        gain: signed(@pregnancy.gain_kg),
        lo: MehungryWeb.NumFmt.num(elem(@pregnancy.expected, 0)),
        hi: MehungryWeb.NumFmt.num(elem(@pregnancy.expected, 1))
      )}
    </span>
    <.status_badge
      :if={@pregnancy.gain_status}
      tone={if @pregnancy.gain_status == :within, do: :ok, else: :warn}
      icon={
        if @pregnancy.gain_status == :within,
          do: "hero-check-circle",
          else: "hero-exclamation-triangle"
      }
      class="self-start mt-0.5"
    >
      {gain_status_label(@pregnancy.gain_status)}
    </.status_badge>
    <span :if={@pregnancy.pre_bmi} class="text-parchment-dim text-xs tabular-nums">
      {gettext("Pre-pregnancy BMI %{bmi}", bmi: MehungryWeb.NumFmt.num(@pregnancy.pre_bmi))}
    </span>
    <%!-- What's missing is asked for (9-A): pregnancy mode starts on any
         sign of it, and the weeks and the weight before are filled in after. --%>
    <span
      :if={:weeks in (@pregnancy[:missing] || [])}
      id="pregnancy-weeks-missing"
      class="text-status-warn text-xs leading-snug"
    >
      {gettext("Weeks unknown.")}
      <button type="button" phx-click="edit_intake" class="ml-1 text-paprika underline">
        {gettext("Add the weeks or the due date")}
      </button>
    </span>
    <span :if={is_nil(@pregnancy.pre_bmi)} class="text-parchment-dim text-xs leading-snug">
      {gettext("Add the weight before pregnancy to follow the gain.")}
      <button
        :if={:pre_pregnancy_weight in (@pregnancy[:missing] || [])}
        type="button"
        phx-click="edit_intake"
        class="ml-1 text-paprika underline"
      >
        {gettext("Add it")}
      </button>
    </span>
    <span
      :if={@pregnancy[:goal_lose?]}
      id="pregnancy-goal-warning"
      class="text-status-warn text-xs leading-snug"
    >
      {gettext(
        "The goal says weight loss. In pregnancy no weight-loss range is given; the plan follows the pregnancy's needs."
      )}
    </span>
    <span :if={@pregnancy.gdm?} class="text-xs text-status-warn leading-snug">
      {gettext("Gestational diabetes")}
      <button
        :if={@phase != "gestational_diabetes"}
        type="button"
        id="apply-gdm-phase"
        phx-click="apply_gdm_phase"
        class="ml-1 text-paprika underline"
      >
        {gettext("Apply the GDM phase")}
      </button>
    </span>
    """
  end

  defp gain_status_label(:below), do: gettext("Below the range")
  defp gain_status_label(:within), do: gettext("Within the range")
  defp gain_status_label(:above), do: gettext("Above the range")

  # Whether the intake form being edited records a pregnancy (9-A).
  defp pregnancy_in_form?(f) do
    filled = fn key -> f[key].value not in [nil, "", false, "false"] end

    Enum.any?([:pregnancy_weeks, :pregnancy_trimester, :due_date], filled) or
      f[:gestational_diabetes].value in [true, "true"]
  end

  attr(:reported, :map, required: true)

  # The client said they're pregnant or breastfeeding (9-A), and the file
  # doesn't record it yet: a suggestion to fill it in, like the allergies the
  # client reports (8-C).
  def reported_pregnancy(assigns) do
    ~H"""
    <div
      id="reported-pregnancy"
      class="mb-4 rounded-xl border border-status-warn/50 bg-status-warn/10 px-4 py-3 text-sm text-parchment flex flex-wrap items-center gap-x-4 gap-y-2"
    >
      <span>
        <span class="text-parchment-dim">{gettext("The client says:")}</span>
        <b>
          <%= cond do %>
            <% @reported.status == "breastfeeding" -> %>
              {gettext("breastfeeding")}
            <% @reported.weeks -> %>
              {gettext("pregnant, %{weeks} weeks", weeks: @reported.weeks)}
            <% true -> %>
              {gettext("pregnant")}
          <% end %>
        </b>
      </span>
      <span class="flex flex-wrap gap-3">
        <button
          type="button"
          id="fill-reported-pregnancy"
          phx-click="fill_reported_pregnancy"
          class="text-paprika underline"
        >
          {gettext("Fill in the pregnancy details")}
        </button>
        <button
          type="button"
          id="dismiss-reported-pregnancy"
          phx-click="dismiss_reported_pregnancy"
          class="text-parchment-dim hover:text-parchment"
        >
          {gettext("Dismiss")}
        </button>
      </span>
    </div>
    """
  end

  attr(:base, :any, required: true)
  attr(:extra, :integer, required: true)
  attr(:trimester, :any, default: nil)

  # "TDEE 2,050 + 340 (2nd trimester)" — where the pregnancy figure comes from
  # (9-A), or that the trimester isn't known yet.
  defp pregnancy_energy(assigns) do
    ~H"""
    <span id="pregnancy-energy" class="text-parchment-dim text-xs tabular-nums leading-snug">
      <%= cond do %>
        <% @extra > 0 and @trimester in [2, 3] -> %>
          {gettext("TDEE %{base} + %{extra} (trimester %{t}, IOM 2005)",
            base: @base,
            extra: @extra,
            t: @trimester
          )}
        <% @extra > 0 -> %>
          {gettext("TDEE %{base} + %{extra} (breastfeeding)", base: @base, extra: @extra)}
        <% is_nil(@trimester) -> %>
          {gettext("The trimester's extra energy is added once the weeks are known.")}
        <% true -> %>
          {gettext("1st trimester: no extra energy (IOM 2005).")}
      <% end %>
    </span>
    """
  end

  attr(:bmi, :any, required: true)
  attr(:growth, :map, required: true)

  # A child's BMI (8-F): BMI-for-age as a WHO z-score and category, never the
  # adult classes.
  defp child_bmi(assigns) do
    ~H"""
    <span class="text-xl font-semibold text-basil leading-tight tabular-nums">
      {MehungryWeb.NumFmt.num(@bmi)}
    </span>
    <%= if bfa = @growth.bmi_for_age do %>
      <span id="bmi-for-age" class="text-parchment-dim text-xs tabular-nums">
        {gettext("BMI-for-age z %{z}", z: signed(bfa.z))} · {growth_reference(bfa.reference)}
      </span>
      <.status_badge
        tone={growth_tone(bfa.category)}
        icon={if bfa.category == :normal, do: "hero-check-circle", else: "hero-exclamation-triangle"}
        class="self-start mt-0.5"
      >
        {growth_label(bfa.category)}
      </.status_badge>
    <% else %>
      <span class="text-parchment-dim text-xs leading-snug">
        {gettext("Under 18: add sex and age to read BMI-for-age.")}
      </span>
    <% end %>
    """
  end

  defp signed(z) when z > 0, do: "+" <> MehungryWeb.NumFmt.num(z)
  defp signed(z), do: MehungryWeb.NumFmt.num(z)

  defp growth_reference(:who_2006), do: gettext("WHO 2006")
  defp growth_reference(:who_2007), do: gettext("WHO 2007")

  defp growth_label(:severe_thinness), do: gettext("Severe thinness")
  defp growth_label(:thinness), do: gettext("Thinness")
  defp growth_label(:normal), do: gettext("Normal for age")
  defp growth_label(:risk_of_overweight), do: gettext("Possible risk of overweight")
  defp growth_label(:overweight), do: gettext("Overweight")
  defp growth_label(:obesity), do: gettext("Obesity")

  defp growth_tone(:normal), do: :ok
  defp growth_tone(c) when c in [:thinness, :risk_of_overweight, :overweight], do: :warn
  defp growth_tone(_), do: :crit

  # WHO adult BMI classes (worklist 3-C 2): named, with an icon, never colour alone.
  defp bmi_class_label(:underweight), do: gettext("Underweight")
  defp bmi_class_label(:normal), do: gettext("Healthy weight")
  defp bmi_class_label(:overweight), do: gettext("Overweight")
  defp bmi_class_label(:obese_1), do: gettext("Obesity I")
  defp bmi_class_label(:obese_2), do: gettext("Obesity II")
  defp bmi_class_label(:obese_3), do: gettext("Obesity III")

  defp bmi_class_tone(:normal), do: :ok
  defp bmi_class_tone(c) when c in [:underweight, :overweight], do: :warn
  defp bmi_class_tone(_), do: :crit

  defp bmi_class_icon(:normal), do: "hero-check-circle"
  defp bmi_class_icon(_), do: "hero-exclamation-triangle"

  defp newest_visit_id([]), do: nil

  defp newest_visit_id(visits) do
    visits
    |> Enum.max_by(&(&1.visit_date || ~D[0001-01-01]), Date, fn -> nil end)
    |> case do
      nil -> nil
      v -> v.id
    end
  end

  # Limits are stored as floats; a whole 1500.0 rendered raw reads "1.5e3".
  defp limit_value(v) when is_float(v) and v == trunc(v), do: Integer.to_string(trunc(v))
  defp limit_value(v) when is_float(v), do: :erlang.float_to_binary(v, [:compact, decimals: 2])
  defp limit_value(v), do: v
end
