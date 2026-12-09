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
        <h1 class="text-2xl font-display font-bold text-parchment truncate">
          {@client_name}
        </h1>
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
            <span :if={@email} class="truncate">· {@email}</span>
          <% else %>
            <span class="inline-flex items-center gap-1 text-status-warn">
              <.icon name="hero-clock" class="w-4 h-4" />
              {gettext("Not connected yet — can't see plans or messages")}
            </span>
            <button
              :if={is_nil(@claim_link)}
              type="button"
              id="get-claim-link"
              phx-click="get_claim_link"
              class="text-sm font-medium text-paprika hover:text-paprika-soft"
            >
              {gettext("Get their link")}
            </button>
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
        <div class="hidden sm:flex flex-wrap items-center gap-2">
          <.action
            variant={:secondary}
            size={:sm}
            href={"/nutritionist/clients/#{@client_id}/calendar"}
          >
            <.icon name="hero-calendar-days" class="w-4 h-4" /> {gettext("View Plan")}
          </.action>
          <.action
            variant={:secondary}
            size={:sm}
            href={"/nutritionist/appointments?client_id=#{@client_id}"}
          >
            {gettext("Schedule Appointment")}
          </.action>
          <.action
            id="edit-client-details"
            variant={:secondary}
            size={:sm}
            phx-click="edit_client_details"
          >
            {gettext("Edit details")}
          </.action>
        </div>
        <%!-- On a phone the actions are one menu (5-H). --%>
        <details id="client-actions-menu" class="relative sm:hidden">
          <summary class="list-none [&::-webkit-details-marker]:hidden inline-flex items-center gap-1 rounded-lg border border-ink-panel2 px-3 py-1.5 text-sm text-parchment cursor-pointer">
            {gettext("Actions")} <.icon name="hero-chevron-down" class="w-4 h-4" />
          </summary>
          <div class="absolute right-0 z-20 mt-1 w-56 rounded-lg border border-ink-panel2 bg-ink-panel shadow-lg py-1">
            <a
              href={"/nutritionist/clients/#{@client_id}/calendar"}
              class="flex items-center gap-2 px-3 py-2 text-sm text-parchment hover:bg-ink-panel2"
            >
              <.icon name="hero-calendar-days" class="w-4 h-4" /> {gettext("View Plan")}
            </a>
            <a
              href={"/nutritionist/appointments?client_id=#{@client_id}"}
              class="flex items-center gap-2 px-3 py-2 text-sm text-parchment hover:bg-ink-panel2"
            >
              <.icon name="hero-clock" class="w-4 h-4" /> {gettext("Schedule Appointment")}
            </a>
            <button
              type="button"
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

  # ── Tab bar ───────────────────────────────────────────────────────────────────────

  attr(:tab, :string, required: true)
  attr(:client_id, :any, required: true)
  attr(:unread_count, :integer, default: 0)

  @tabs [
    {"overview", "hero-squares-2x2"},
    {"record", "hero-clipboard-document-list"},
    {"messages", "hero-chat-bubble-left-right"},
    {"planning", "hero-clipboard-document-check"}
  ]

  # Each tab is one of the nutritionist's jobs. `patch` keeps it a URL so back /
  # forward / deep-links work; the Messages tab carries the unread badge.
  def client_tabs(assigns) do
    assigns = assign(assigns, :tabs, @tabs)

    ~H"""
    <div class="border-b border-ink-panel2 mb-6">
      <%!-- overflow-y-hidden: overflow-x alone makes the y axis scroll too, which
           showed a stray scrollbar beside the tabs (worklist 3-C 2). --%>
      <%!-- On a phone, four equal columns (icon over label), so every tab —
           Planning included — is in view without scrolling sideways (5-H). --%>
      <nav
        class="grid grid-cols-4 sm:flex sm:gap-1 overflow-x-auto overflow-y-hidden [scrollbar-width:none] [&::-webkit-scrollbar]:hidden"
        aria-label={gettext("Client sections")}
      >
        <.link
          :for={{key, icon} <- @tabs}
          patch={~p"/nutritionist/clients/#{@client_id}?#{[tab: key]}"}
          aria-current={@tab == key && "page"}
          class={[
            "relative flex-shrink-0 inline-flex flex-col sm:flex-row items-center justify-center gap-0.5 sm:gap-2 rounded-t-lg px-1 sm:px-4 py-2 sm:py-2.5 text-xs sm:text-sm font-medium border-b-2 -mb-px transition-colors motion-reduce:transition-none focus-visible:outline focus-visible:outline-2 focus-visible:outline-paprika",
            if(@tab == key,
              do: "border-basil text-parchment",
              else: "border-transparent text-parchment-dim hover:text-parchment"
            )
          ]}
        >
          <.icon name={icon} class="w-4 h-4 flex-shrink-0" />
          <span>{tab_label(key)}</span>
          <span
            :if={key == "messages" and @unread_count > 0}
            class="absolute top-0.5 right-1 sm:static inline-flex items-center justify-center min-w-[1.25rem] h-5 px-1.5 rounded-full bg-paprika text-ink text-[11px] font-bold tabular-nums"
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
  defp tab_label("planning"), do: gettext("Planning")

  # ── Session ribbon — the "you have X shortly" prep strip ────────────────────────────

  attr(:next_session, :any, default: nil)
  attr(:summary, :map, required: true)
  attr(:tz, :string, default: nil)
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
        <p class="text-[11px] uppercase tracking-wide font-semibold text-paprika-soft inline-flex items-center gap-1.5">
          <.icon name="hero-clock" class="w-3.5 h-3.5" /> {session_when(
            @next_session.scheduled_at,
            @tz
          )}
        </p>
        <p class="text-parchment font-medium truncate">
          {MehungryWeb.SessionTitle.for_professional(@next_session)}
          <span class="text-parchment-dim font-normal">· {appointment_modality(@next_session)}</span>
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

  def client_summary(assigns) do
    assigns =
      assigns
      |> assign(:reference_items, reference_items(assigns.summary.intake))
      |> assign_energy(assigns.summary.intake)

    ~H"""
    <div class="mb-6">
      <div class="grid grid-cols-2 sm:grid-cols-3 xl:grid-cols-5 gap-2.5">
        <!-- Goal — edits inline; one sentence shouldn't open the whole intake form -->
        <div class="bg-ink-panel border border-ink-panel2 rounded-xl p-3 flex flex-col gap-0.5">
          <span class="text-[11px] uppercase tracking-wide font-semibold text-parchment-dim inline-flex items-center gap-1">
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
          <span class="text-[11px] uppercase tracking-wide font-semibold text-parchment-dim">
            {gettext("BMI")}
          </span>
          <%= if @summary.bmi do %>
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
          <% else %>
            <span class="text-parchment-dim text-sm">—</span>
          <% end %>
        </div>

        <!-- Energy: the prescribed target leads when the nutritionist set one
             (their choice to differ from TDEE); otherwise TDEE leads. Edits inline. -->
        <div class="bg-ink-panel border border-ink-panel2 rounded-xl p-3 flex flex-col gap-0.5">
          <span class="text-[11px] uppercase tracking-wide font-semibold text-parchment-dim">
            {gettext("Energy")}
          </span>
          <%= cond do %>
            <% @target_editing? -> %>
              <form phx-submit="save_target" class="flex items-center gap-1 mt-0.5">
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
              </form>
              <span class="text-parchment-dim text-[11px]">
                {gettext("Leave empty to plan to TDEE")}
              </span>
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
                {gettext("TDEE %{kcal} kcal", kcal: @tdee_kcal)}
                <span :if={@target_delta}>({@target_delta})</span>
              </span>
              <.plan_range band={@calorie_band} />
            <% true -> %>
              <span
                :if={@tdee_kcal}
                class="text-xl text-parchment leading-tight tabular-nums"
              >
                {@tdee_kcal}
                <span class="text-xs text-parchment-dim ml-0.5 font-sans">
                  {gettext("kcal TDEE")}
                </span>
              </span>
              <span :if={@bmr_kcal} class="text-parchment-dim text-xs tabular-nums">
                {gettext("BMR %{kcal} kcal", kcal: @bmr_kcal)}
              </span>
              <.plan_range band={@calorie_band} />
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
          <span class="text-[11px] uppercase tracking-wide font-semibold text-parchment-dim">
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
          <span class="text-[11px] uppercase tracking-wide font-semibold text-parchment-dim inline-flex items-center gap-1">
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

    assigns
    |> assign(:target_kcal, target)
    |> assign(:tdee_kcal, tdee)
    |> assign(:bmr_kcal, intake && intake.bmr_kcal)
    |> assign(:target_delta, target_delta(target, tdee))
    |> assign(:calorie_band, Mehungry.Professionals.CalorieBand.band(intake))
  end

  attr(:band, :any, default: nil)

  # The range an AI draft's days must land in, with what it is based on — so the
  # nutritionist sees the number the planner will be held to before drafting.
  defp plan_range(assigns) do
    ~H"""
    <span :if={@band} class="text-parchment-dim text-[11px] tabular-nums">
      {gettext("Plan range %{min}–%{max} kcal", min: @band.min, max: @band.max)}
      <span :if={band_basis_label(@band.basis)}>· {band_basis_label(@band.basis)}</span>
    </span>
    """
  end

  defp band_basis_label(:goal_lose), do: gettext("lose")
  defp band_basis_label(:goal_gain), do: gettext("gain")
  defp band_basis_label(:goal_maintain), do: gettext("maintain")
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
    [
      {gettext("Goal type"),
       intake.goal_type && AnthropometricLabels.goal_type_label(intake.goal_type)},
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

  def progress_panel(assigns) do
    ~H"""
    <.panel_card class="mb-6">
      <div class="flex items-center justify-between mb-4 gap-4">
        <h2 class="text-base font-semibold text-parchment inline-flex items-center gap-2">
          <.icon name="hero-chart-bar" class="w-4 h-4 text-basil" /> {gettext("Progress trend")}
        </h2>
        <span :if={@progress_cards != []} class="text-parchment-dim text-xs">
          {gettext("tap a metric to chart it")}
        </span>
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
            conditions={@conditions}
            dietary_phase={@record && @record.dietary_phase}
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
      <h3 class="text-[11px] uppercase tracking-wide font-semibold text-parchment-dim mb-3">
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
    {flags, sections} = grouped_details(assigns.intake)

    assigns =
      assigns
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
      />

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
  defp grouped_details(intake) do
    details = if is_map(intake.details), do: intake.details, else: %{}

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
        <.field label={gettext("BMI (auto)")}>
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
        <.field label={gettext("BMR (auto, kcal)")}>
          <.input field={f[:bmr_kcal]} type="number" />
        </.field>
        <.field label={gettext("TDEE (auto, kcal)")}>
          <.input field={f[:tdee_kcal]} type="number" />
        </.field>
        <.field label={gettext("Target (kcal)")}>
          <.input field={f[:target_kcal]} type="number" />
        </.field>
      </div>
      <p class="text-parchment-dim text-xs -mt-2 mb-4">
        {gettext(
          "BMI, BMR and TDEE recompute from height, weight, sex, age and activity — type to override."
        )}
        {gettext(
          "Target is the daily intake you prescribe when it should differ from TDEE; leave it empty to plan to TDEE."
        )}
      </p>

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

      <div class="flex gap-2 mt-5">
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
              <button
                type="button"
                phx-click="remove_condition"
                phx-value-id={condition.id}
                aria-label={gettext("Remove %{name}", name: condition.name)}
                class="hover:text-parchment"
              >
                <.icon name="hero-x-mark" class="w-3 h-3" />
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
            class="mt-2 text-[11px] uppercase tracking-wide text-parchment-dim"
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
          <option value="" selected={is_nil(@dietary_phase)}>{gettext("None")}</option>
          <option
            :for={phase <- Mehungry.Professionals.DietaryPhase.all()}
            value={phase}
            selected={@dietary_phase == phase}
          >
            {dietary_phase_label(phase)}
          </option>
        </select>
        <span :if={@dietary_phase} class="text-xs text-parchment-dim">
          {gettext("AI drafts leave out: %{foods}",
            foods: dietary_phase_excludes(@dietary_phase)
          )}
        </span>
      </form>
    </div>
    """
  end

  # Picker groups in registry order (category, then name); conditions with no
  # category go last under "Other".
  @doc "A condition as a picker option: \"Irritable Bowel Syndrome (K58)\"."
  def condition_option_label(%{icd10_code: code, name: name}) when is_binary(code),
    do: "#{name} (#{code})"

  def condition_option_label(%{name: name}), do: name

  @doc "The name of a dietary phase, in the reader's language."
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

  defp dietary_phase_excludes(_), do: ""

  # ── Zone 3 (left): visits ───────────────────────────────────────────────────────────

  attr(:visits, :list, required: true)
  attr(:record, :any, default: nil)

  def visits_panel(assigns) do
    assigns = assign(assigns, :newest_id, newest_visit_id(assigns.visits))

    ~H"""
    <.panel_card class="mb-6">
      <div class="flex items-center justify-between mb-4">
        <div>
          <h2 class="text-base font-semibold text-parchment inline-flex items-center gap-2">
            <.icon name="hero-document-text" class="w-4 h-4 text-basil" />
            {gettext("Client Record — Visits")}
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
          <.action variant={:ghost} size={:sm} phx-click="edit_visit" phx-value-id={@visit.id}>
            <.icon name="hero-pencil-square" class="w-3.5 h-3.5" /> {gettext("Edit")}
          </.action>
          <.action
            variant={:ghost}
            size={:sm}
            phx-click="delete_visit"
            phx-value-id={@visit.id}
            data-confirm={gettext("Delete this visit?")}
            class="text-error-500 hover:text-error-500"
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
            <legend class="text-[11px] uppercase tracking-wide font-semibold text-parchment-dim mb-2">
              {gettext("Session")}
            </legend>
            <%!-- The date gets the widest column so it is never cut off. --%>
            <div class="grid grid-cols-2 sm:grid-cols-[1.5fr_1fr_1fr] gap-4">
              <.field label={gettext("Visit date")} class="col-span-2 sm:col-span-1">
                <.input
                  field={@visit_form[:visit_date]}
                  type="date"
                  max={Date.to_iso8601(Mehungry.Time.local_today(@tz))}
                />
              </.field>
              <.field label={gettext("Visit #")}>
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
            <legend class="text-[11px] uppercase tracking-wide font-semibold text-parchment-dim mb-2">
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
            <legend class="text-[11px] uppercase tracking-wide font-semibold text-parchment-dim mb-2">
              {gettext("Notes and plan")}
            </legend>
            <.field label={gettext("Notes")}>
              <.input field={@visit_form[:body]} type="textarea" />
            </.field>
            <.field label={gettext("To do")}>
              <.input field={@visit_form[:todo]} type="textarea" />
            </.field>
          </fieldset>
          <div class="flex gap-2 pt-1">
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
        delta: is_number(current) && is_number(assigns.reference) && current - assigns.reference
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
        class="block text-[11px] text-parchment-dim mt-0.5 tabular-nums"
      >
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
        {if @ratio, do: MehungryWeb.NumFmt.num(@ratio), else: "—"}
      </span>
      <span :if={is_nil(@ratio)} class="block text-[11px] text-parchment-dim">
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
    <span :if={@value} class="block text-[11px] text-parchment-dim mt-0.5 tabular-nums">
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
      <p class="text-[11px] uppercase tracking-wide font-semibold text-parchment-dim mb-2">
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
        <p class="text-[11px] uppercase tracking-wide font-semibold text-parchment-dim mb-1">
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

  attr(:sent?, :boolean, default: false)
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
          {gettext("Your questionnaire hasn't been answered yet.")}
          <span :if={not @can_email?} class="text-parchment-dim">
            {gettext("This client has no login, so fill it in with them at the session.")}
          </span>
        </p>
        <%= cond do %>
          <% not @can_email? -> %>
          <% @sent? -> %>
            <span class="text-sm text-parchment-dim inline-flex items-center gap-1">
              <.icon name="hero-check" class="w-4 h-4" /> {gettext("Sent")}
            </span>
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

  def onboarding_answers_panel(assigns) do
    ~H"""
    <.panel_card :if={@onboarding_answers != []} class="mb-6">
      <details class="group">
        <summary class="flex items-center gap-2 cursor-pointer select-none list-none">
          <.icon
            name="hero-chevron-right"
            class="w-4 h-4 text-parchment-dim transition-transform group-open:rotate-90"
          />
          <h2 class="text-base font-semibold text-parchment">
            {gettext("Onboarding answers")}
          </h2>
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
        <.action variant={:secondary} size={:sm} type="submit">{gettext("Save")}</.action>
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
          "This client has no login yet, so they can't read messages here until they claim their account (Clients → Get claim link)."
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

    assigns = assign(assigns, totals: totals, off_band?: off_band?)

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
              <tr class="text-left text-[11px] uppercase tracking-wide text-parchment-dim">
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

          <p :if={notes == []} class="text-sm text-parchment-dim italic">
            {gettext("Nothing saved yet. Save findings from the research to see them here.")}
          </p>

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

  # ── Planning: one Plan panel (worklist P2-05) ─────────────────────────────────

  attr(:week, Date, required: true)
  attr(:client_id, :any, required: true)
  attr(:days, :list, required: true)
  attr(:previous_count, :integer, required: true)
  attr(:method, :string, required: true)
  attr(:copy_pending, :any, default: nil)
  slot(:template, required: true)
  slot(:ai, required: true)

  @doc """
  The client's week and the three ways to fill it: copy last week, apply a
  saved template, or draft with AI. Editing a meal happens on the calendar,
  which opens on the same week.
  """
  def plan_panel(assigns) do
    assigns =
      assign(assigns,
        meal_count: Enum.sum(Enum.map(assigns.days, &length(&1.items))),
        week_end: Date.add(assigns.week, 6)
      )

    ~H"""
    <.panel_card id="plan-panel" class="mb-6">
      <div class="flex flex-wrap items-center justify-between gap-3 mb-4">
        <h2 class="text-base font-semibold text-parchment inline-flex items-center gap-2">
          <.icon name="hero-calendar-days" class="w-4 h-4 text-basil" />
          {gettext("Plan")}
        </h2>
        <div class="flex items-center gap-1">
          <.link
            patch={plan_week_path(@client_id, Date.add(@week, -7))}
            class="p-1.5 rounded-lg text-parchment-dim hover:text-parchment hover:bg-ink-panel2"
            aria-label={gettext("Previous week")}
          >
            <.icon name="hero-chevron-left" class="w-4 h-4" />
          </.link>
          <span id="plan-week-label" class="text-sm text-parchment font-medium tabular-nums px-1">
            {MehungryWeb.DateFmt.strftime(@week, "%b %-d")} – {MehungryWeb.DateFmt.strftime(
              @week_end,
              "%b %-d, %Y"
            )}
          </span>
          <.link
            patch={plan_week_path(@client_id, Date.add(@week, 7))}
            class="p-1.5 rounded-lg text-parchment-dim hover:text-parchment hover:bg-ink-panel2"
            aria-label={gettext("Next week")}
          >
            <.icon name="hero-chevron-right" class="w-4 h-4" />
          </.link>
        </div>
        <%!-- The week as a printable plan, in Greek or English (Phase 4). --%>
        <.action
          id="print-plan"
          variant={:secondary}
          size={:sm}
          navigate={
            ~p"/nutritionist/clients/#{@client_id}/plan/print?#{[week: Date.to_iso8601(@week)]}"
          }
        >
          <.icon name="hero-printer" class="w-4 h-4" /> {gettext("Print plan")}
        </.action>
        <.action
          variant={:secondary}
          size={:sm}
          navigate={~p"/nutritionist/clients/#{@client_id}/calendar/#{Date.to_iso8601(@week)}"}
        >
          <.icon name="hero-pencil-square" class="w-4 h-4" /> {gettext("Edit in calendar")}
        </.action>
      </div>

      <%!-- What is on the client's calendar this week --%>
      <p :if={@meal_count == 0} class="text-parchment-dim text-sm mb-4">
        {gettext("Nothing planned for this week yet.")}
      </p>
      <ol
        :if={@meal_count > 0}
        id="plan-week-days"
        class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-7 gap-2 mb-4"
      >
        <li :for={day <- @days} class="rounded-lg bg-ink-panel2/60 p-2 min-w-0">
          <p class="text-xs font-semibold text-parchment mb-1">
            {MehungryWeb.DateFmt.strftime(day.date, "%a %-d")}
          </p>
          <p :if={day.items == []} class="text-xs text-parchment-dim">—</p>
          <ul class="space-y-0.5">
            <li :for={item <- day.items} class="text-xs min-w-0">
              <span class="text-parchment-dim">{MehungryWeb.MealTypeLabels.label(item.meal_type)}</span>
              <span class="block text-parchment truncate" title={item.title}>{item.title}</span>
            </li>
          </ul>
        </li>
      </ol>

      <%!-- Three ways to fill the week --%>
      <div
        role="tablist"
        aria-label={gettext("Fill this week")}
        class="flex flex-wrap gap-1 border-b border-ink-panel2 mb-4"
      >
        <button
          :for={
            {method, label} <- [
              {"copy", gettext("Copy last week")},
              {"template", gettext("Apply template")},
              {"ai", gettext("Draft with AI")}
            ]
          }
          type="button"
          role="tab"
          id={"plan-tab-#{method}"}
          aria-selected={to_string(@method == method)}
          phx-click="plan_method"
          phx-value-method={method}
          class={[
            "px-3 py-2 -mb-px border-b-2 text-sm font-medium transition-colors",
            if(@method == method,
              do: "border-paprika text-parchment",
              else: "border-transparent text-parchment-dim hover:text-parchment"
            )
          ]}
        >
          {label}
        </button>
      </div>

      <div :if={@method == "copy"} id="plan-method-copy">
        <%= cond do %>
          <% @previous_count == 0 -> %>
            <p class="text-parchment-dim text-sm">
              {gettext("The week before (%{from} – %{to}) has no meals to copy.",
                from: MehungryWeb.DateFmt.strftime(Date.add(@week, -7), "%b %-d"),
                to: MehungryWeb.DateFmt.strftime(Date.add(@week, -1), "%b %-d")
              )}
            </p>
          <% @copy_pending -> %>
            <MehungryWeb.MealPlanModePrompt.mode_prompt
              existing={@copy_pending}
              whose={:client}
              mode_event="copy_week_mode"
              cancel_event="copy_week_cancel"
            />
          <% true -> %>
            <p class="text-parchment-dim text-sm mb-3">
              {ngettext(
                "Copies the %{count} meal of %{from} – %{to} onto the same days of this week. Each meal keeps its recipe, portions and time.",
                "Copies the %{count} meals of %{from} – %{to} onto the same days of this week. Each meal keeps its recipe, portions and time.",
                @previous_count,
                count: @previous_count,
                from: MehungryWeb.DateFmt.strftime(Date.add(@week, -7), "%b %-d"),
                to: MehungryWeb.DateFmt.strftime(Date.add(@week, -1), "%b %-d")
              )}
            </p>
            <.action variant={:secondary} size={:sm} phx-click="copy_week">
              <.icon name="hero-document-duplicate" class="w-4 h-4" /> {gettext("Copy last week")}
            </.action>
        <% end %>
      </div>

      <div :if={@method == "template"}>{render_slot(@template)}</div>
      <div :if={@method == "ai"}>{render_slot(@ai)}</div>
    </.panel_card>
    """
  end

  defp plan_week_path(client_id, %Date{} = week),
    do: ~p"/nutritionist/clients/#{client_id}?tab=planning&week=#{Date.to_iso8601(week)}"

  # ── Zone 3 (right): AI meal-plan assistant ───────────────────────────────────────────

  attr(:ai_running, :boolean, default: false)
  attr(:ai_steps, :list, default: [])
  attr(:ai_result, :any, default: nil)
  attr(:ai_error, :any, default: nil)
  attr(:ai_preferences, :string, default: "")
  attr(:ai_pending, :any, default: nil)
  attr(:client_id, :any, required: true)
  attr(:week, Date, required: true)
  attr(:dietary_phase, :string, default: nil)

  # Draft with AI, one of the Plan panel's three ways to fill a week (P2-05).
  # It drafts the panel's week; the draft is reviewed before reaching the client.
  def ai_assist_panel(assigns) do
    assigns = assign(assigns, :state, ai_state(assigns))

    ~H"""
    <div id="plan-method-ai">
      <div class="flex items-start justify-between gap-3 mb-3">
        <p class="text-parchment-dim text-sm">
          {gettext(
            "Drafts this week from the client's file. You review the draft before anything reaches their calendar."
          )}
        </p>
        <.link
          :if={@state == :idle}
          patch={~p"/nutritionist/clients/#{@client_id}?tab=record"}
          id="ai-dietary-phase"
          class="shrink-0 text-xs px-2 py-1 rounded-full bg-ink-panel2 text-parchment-dim hover:text-parchment"
        >
          {gettext("Dietary phase")}: {dietary_phase_label(@dietary_phase) || gettext("None")}
        </.link>
        <button
          :if={@state in [:done, :error]}
          phx-click="ai_dismiss"
          class="text-parchment-dim hover:text-parchment text-xs"
        >
          {gettext("Dismiss")}
        </button>
      </div>

      <!-- Idle: the prompt form -->
      <.form
        :if={@state == :idle}
        for={%{}}
        id="ai-assist-form"
        phx-submit="ai_assist"
        class="flex gap-2"
      >
        <input
          type="text"
          name="preferences"
          value={@ai_preferences}
          placeholder={gettext("Dietary notes for this client, e.g. 'low-carb, avoid shellfish'")}
          class="flex-1 bg-ink-panel2 border border-ink-panel2 rounded-lg px-3 py-2 text-parchment text-sm placeholder-parchment-dim focus:outline-none focus:border-paprika"
        />
        <input type="hidden" name="week" value={Date.to_iso8601(@week)} />
        <.action
          variant={:secondary}
          size={:sm}
          type="submit"
          class="whitespace-nowrap"
          disabled={not is_nil(@ai_pending)}
        >
          {gettext("Draft 7-day Plan")}
        </.action>
      </.form>

      <!-- The chosen week already has meals: fill gaps or replace? -->
      <MehungryWeb.MealPlanModePrompt.mode_prompt
        :if={@state == :idle and @ai_pending}
        existing={@ai_pending.existing}
        whose={:client}
        mode_event="ai_assist_mode"
        cancel_event="ai_assist_cancel"
      />

      <!-- Running / streamed steps -->
      <%!-- Repeats of the same step (the planner searches the catalogue many
            times) show once, with a count. --%>
      <div :if={@ai_running or @ai_steps != []} class="space-y-1.5 mt-2" aria-live="polite">
        <div
          :for={{{step, times}, idx} <- Enum.with_index(collapse_steps(@ai_steps))}
          class="flex items-center gap-2"
        >
          <%= if idx == length(collapse_steps(@ai_steps)) - 1 and @ai_running do %>
            <span class="w-2 h-2 rounded-full bg-basil animate-pulse shrink-0"></span>
          <% else %>
            <.icon name="hero-check" class="w-3.5 h-3.5 text-basil shrink-0" />
          <% end %>
          <span class={[
            "text-sm",
            if(idx == length(collapse_steps(@ai_steps)) - 1 and @ai_running,
              do: "text-parchment",
              else: "text-parchment-dim"
            )
          ]}>
            {step}
            <span :if={times > 1} class="text-parchment-dim tabular-nums">×{times}</span>
          </span>
        </div>
      </div>

      <!-- A finished draft shows as the review panel above (PlanDraftReview). -->

      <!-- Error -->
      <div
        :if={@state == :error}
        class="mt-3 p-3 bg-error-500/15 border border-error-500/40 rounded-lg"
      >
        <p class="text-error-500 text-sm">{@ai_error}</p>
      </div>
      <.action :if={@state == :error} variant={:ghost} size={:sm} phx-click="ai_dismiss" class="mt-2">
        {gettext("Try again")}
      </.action>
    </div>
    """
  end

  # ── Zone 3 (right): assign a saved plan ──────────────────────────────────────────────

  attr(:plan_options, :list, default: [])
  attr(:assign_plan_form, :any, required: true)
  attr(:client_name, :string, default: nil)
  attr(:assign_confirm_msg, :string, default: nil)
  attr(:plan_preview, :any, default: nil)

  # Apply template, one of the Plan panel's three ways to fill a week (P2-05):
  # one of the nutritionist's finished blueprint plans, laid onto the calendar.
  def assign_plan_panel(assigns) do
    ~H"""
    <div id="plan-method-template">
      <%= if @plan_options == [] do %>
        <p class="text-parchment-dim text-sm">
          {gettext("You have no completed plans yet.")}
          <.link navigate={~p"/nutritionist/blueprints"} class="text-basil hover:underline">
            {gettext("Build one in Meal Blueprints →")}
          </.link>
        </p>
      <% else %>
        <p class="text-parchment-dim text-sm mb-3">
          {gettext(
            "Lay one of your saved plans (from Blueprints) onto %{name}'s calendar. The plan's 7 days start from the chosen date —",
            name: @client_name
          )}
          <span class="text-paprika-soft">{gettext("any meals already on that week are replaced.")}</span>
        </p>
        <.form
          for={@assign_plan_form}
          id="assign-plan-form"
          phx-change="preview_assign"
          phx-submit="assign_plan"
          class="flex flex-wrap items-end gap-3"
        >
          <div class="flex-1 min-w-[12rem]">
            <label class="block text-sm text-parchment-dim mb-1">{gettext("Plan")}</label>
            <.input
              field={@assign_plan_form[:plan_id]}
              type="select"
              prompt={gettext("Choose a plan…")}
              options={@plan_options}
            />
          </div>
          <div>
            <label class="block text-sm text-parchment-dim mb-1">{gettext("Start date")}</label>
            <.input field={@assign_plan_form[:start_date]} type="date" />
          </div>
          <.action
            variant={:secondary}
            size={:sm}
            type="submit"
            phx-disable-with={gettext("Adding…")}
            data-confirm={@assign_confirm_msg}
          >
            {gettext("Add to calendar")}
          </.action>
        </.form>

        <!-- What this plan lays down — shown before the replace, not after -->
        <div :if={@plan_preview} class="mt-4 pt-4 border-t border-ink-panel2">
          <p class="text-[11px] uppercase tracking-wide font-semibold text-parchment-dim mb-2">
            {gettext("This plan lays down")}
          </p>
          <div class="grid grid-cols-1 sm:grid-cols-2 gap-x-6 gap-y-3">
            <div :for={day <- @plan_preview}>
              <p class="text-xs font-semibold text-parchment mb-1">
                {gettext("Day %{n}", n: day.day)}
              </p>
              <ul class="space-y-0.5">
                <li :for={item <- day.items} class="text-xs text-parchment-dim flex gap-1.5">
                  <span class="text-paprika-soft shrink-0">
                    {MehungryWeb.MealTypeLabels.label(item.meal_type)}
                  </span>
                  <span class="text-parchment truncate">{item.title}</span>
                </li>
              </ul>
            </div>
          </div>
        </div>
      <% end %>
    </div>
    """
  end

  # ── Zone 4: history (appointments / ratings / plans) ──────────────────────────────────

  attr(:appointments, :list, required: true)
  attr(:noted_appointment_ids, :any, required: true)
  attr(:tz, :string, default: nil)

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
          <h3 class="text-[11px] uppercase tracking-wide font-semibold text-parchment-dim mb-2">
            {gettext("Upcoming")}
          </h3>
          <div class="space-y-3">
            <.appointment_line :for={appt <- @upcoming} appt={appt} tz={@tz} noted?={false} />
          </div>
        </div>
        <div :if={@past != []}>
          <h3 class="text-[11px] uppercase tracking-wide font-semibold text-parchment-dim mb-2">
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

  defp appointment_line(assigns) do
    ~H"""
    <div class="border-b border-ink-panel2 pb-3 last:border-0">
      <div class="flex items-start justify-between">
        <p class="text-parchment text-sm font-medium">
          {MehungryWeb.SessionTitle.for_professional(@appt)}
        </p>
        <span class="text-parchment-dim text-xs shrink-0 ml-2 tabular-nums">
          {MehungryWeb.LocalTime.strftime(@appt.scheduled_at, @tz, "%b %d, %Y · %H:%M")}
        </span>
      </div>
      <p :if={@appt.notes} class="text-parchment-dim text-xs mt-1">{@appt.notes}</p>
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

  # Consecutive identical progress steps as `{step, times}`.
  defp collapse_steps(steps) do
    steps |> Enum.chunk_by(& &1) |> Enum.map(&{hd(&1), length(&1)})
  end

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

  # Precedence error > done > running > idle, so the three AI flags can never
  # render a contradictory combination.
  defp ai_state(%{ai_error: e}) when not is_nil(e), do: :error
  defp ai_state(%{ai_result: r}) when not is_nil(r), do: :done
  defp ai_state(%{ai_running: true}), do: :running
  defp ai_state(_), do: :idle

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
end
