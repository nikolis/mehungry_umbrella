defmodule MehungryWeb.MealBlueprintLive.Index do
  @moduledoc """
  Library of the user's meal-plan blueprints: list, create (name-only modal that
  seeds the 7×5 skeleton and jumps to the editor), duplicate, delete, and
  generate plans from a blueprint.

  Generated plans are **independent of the calendar** — each is listed under its
  blueprint in an expandable accordion, and a plan lands on the calendar only
  when the user imports it (choosing a start date). Multiple plans per blueprint
  can coexist so the user picks whichever they like.

  Since this is the nutritionist-facing library, the import modal also lets them
  pick **who** the plan is imported for: themselves or any of their assigned
  clients (the plan is written to that client's calendar).
  """
  use MehungryWeb, :live_view

  alias Mehungry.Accounts
  alias Mehungry.MealBlueprints
  alias Mehungry.MealBlueprints.DietPatterns
  alias Mehungry.Professionals
  alias MehungryWeb.Api.MealPlanWorker

  @impl true
  def render(assigns) do
    ~H"""
    <%!-- The workspace frame and header (worklist 7-G), not the consumer skin. --%>
    <div class="max-w-3xl pb-16">
      <div>
        <.page_header
          title={gettext("Templates")}
          subtitle={
            gettext(
              "Ready-made weeks — your own and the starter diet patterns — to apply to a client's plan."
            )
          }
        >
          <:actions :if={@blueprints != []}>
            <.template_actions />
          </:actions>
        </.page_header>

        <div
          :if={@blueprints == []}
          id="templates-empty"
          class="rounded-xl border border-dashed border-line px-6 py-12 text-center"
        >
          <p class="text-parchment-dim text-sm mb-4">
            {gettext(
              "You don't have any templates yet. Create one, or add the starter diet patterns."
            )}
          </p>
          <div class="flex flex-wrap justify-center gap-2">
            <.template_actions />
          </div>
        </div>

        <div class="space-y-3">
          <div
            :for={bp <- @blueprints}
            id={"blueprint-#{bp.id}"}
            class="bg-ink-panel rounded-xl border border-ink-panel2 overflow-hidden"
          >
            <div class="p-4 flex flex-wrap items-start justify-between gap-x-4 gap-y-3">
              <.link
                patch={~p"/nutritionist/blueprints/#{bp.id}/edit"}
                class="min-w-0 flex-1 basis-60"
              >
                <div class="font-semibold text-parchment flex flex-wrap items-center gap-2">
                  <span class="min-w-0">{bp.name}</span>
                  <span class={[
                    "text-xs font-medium px-2 py-0.5 rounded-full",
                    if(bp.visibility == "public",
                      do: "bg-basil/20 text-basil",
                      else: "bg-ink-panel2 text-parchment-dim"
                    )
                  ]}>
                    {if bp.visibility == "public", do: gettext("Public"), else: gettext("Private")}
                  </span>
                </div>
                <div :if={bp.description} class="text-parchment-dim text-sm truncate">
                  {bp.description}
                </div>
                <div class="text-parchment-dim text-xs mt-1">
                  {gettext("Typical day · 5 meals")}
                </div>
              </.link>
              <div class="flex flex-wrap items-center gap-2 shrink-0">
                <.link
                  :if={bp.visibility == "public" && bp.slug}
                  navigate={~p"/blueprints/#{bp.slug}"}
                  class="px-2 py-1.5 rounded-lg text-sm text-basil hover:bg-basil/10 transition whitespace-nowrap"
                  target="_blank"
                >
                  {gettext("View public")}
                </.link>
                <.action
                  variant={:secondary}
                  size={:sm}
                  phx-click="generate"
                  phx-value-id={bp.id}
                  disabled={MapSet.member?(@generating_ids, bp.id)}
                  class="whitespace-nowrap"
                >
                  {if MapSet.member?(@generating_ids, bp.id),
                    do: gettext("Generating…"),
                    else: gettext("Generate")}
                </.action>
                <.action
                  variant={:ghost}
                  size={:sm}
                  patch={~p"/nutritionist/blueprints/#{bp.id}/edit"}
                >
                  {gettext("Edit")}
                </.action>
                <.action variant={:ghost} size={:sm} phx-click="duplicate" phx-value-id={bp.id}>
                  {gettext("Duplicate")}
                </.action>
                <.action
                  variant={:ghost}
                  size={:sm}
                  phx-click="delete"
                  phx-value-id={bp.id}
                  data-confirm={gettext("Delete this template?")}
                  class="hover:text-status-crit"
                >
                  {gettext("Delete")}
                </.action>
              </div>
            </div>

            <%!-- Generated plans accordion (independent of the calendar) --%>
            <div
              :for={plan <- Map.get(@plans_by_blueprint, bp.id, [])}
              class="border-t border-ink-panel2"
            >
              <div class="w-full flex items-center justify-between px-4 py-2.5">
                <button
                  type="button"
                  phx-click="toggle_plan"
                  phx-value-id={plan.id}
                  class="min-w-0 flex items-center gap-2 text-left flex-1 hover:opacity-80 transition"
                >
                  <span class={[
                    "transition-transform text-parchment-dim text-xs",
                    MapSet.member?(@expanded_plans, plan.id) && "rotate-90"
                  ]}>
                    ▶
                  </span>
                  <span class="text-sm text-parchment truncate">{plan.name}</span>
                  <.plan_status_badge status={plan.status} />
                  <span
                    :if={plan.imported_at}
                    class="text-[10px] px-1.5 py-0.5 rounded bg-basil/20 text-basil"
                  >
                    {gettext("imported")}
                  </span>
                </button>
                <div class="flex items-center gap-3 shrink-0 ml-2">
                  <span class="text-parchment-dim text-xs">
                    {ngettext("%{count} meal", "%{count} meals", plan.meals_count)}
                  </span>
                  <button
                    :if={plan.status == "completed"}
                    phx-click="open_import"
                    phx-value-id={plan.id}
                    data-confirm={
                      plan.imported_at &&
                        "This plan is already on your calendar. Import it again onto another week?"
                    }
                    class="px-2.5 py-1 rounded-lg text-xs font-semibold bg-paprika hover:bg-paprika-soft text-ink transition"
                  >
                    {gettext("Import")}
                  </button>
                  <button
                    type="button"
                    phx-click="delete_plan"
                    phx-value-id={plan.id}
                    data-confirm={
                      "Delete this plan? " <>
                        if(plan.imported_at,
                          do: "Meals already on your calendar will stay.",
                          else: "This can't be undone."
                        )
                    }
                    aria-label={gettext("Delete plan")}
                    class="px-2 py-1 rounded-lg text-xs font-semibold text-parchment-dim hover:text-paprika transition"
                  >
                    {gettext("Delete")}
                  </button>
                </div>
              </div>

              <div
                :if={MapSet.member?(@expanded_plans, plan.id)}
                class="px-4 pb-3 pt-1 bg-ink/40"
              >
                <div :if={plan.status == "failed"} class="text-paprika text-xs mb-2">
                  {plan.error || "Generation failed."}
                </div>
                <div :if={plan.meals == []} class="text-parchment-dim text-xs py-2">
                  {gettext("No meals in this plan.")}
                </div>
                <div class="space-y-3">
                  <div :for={{day_index, meals} <- group_by_day_index(plan.meals)}>
                    <.day_header
                      day_index={day_index}
                      report={day_report(@compat, plan.id, day_index)}
                    />
                    <div class="space-y-1.5">
                      <div :for={m <- meals} class="flex items-center gap-2 group">
                        <span class="text-parchment-dim text-[11px] w-24 shrink-0">
                          {MehungryWeb.MealTypeLabels.label(m.meal_type)}
                        </span>
                        <div class="min-w-0 flex-1">
                          <.recipe_line m={m} />
                          <.ingredient_lines m={m} />
                          <.meal_badges report={meal_report(@compat, plan.id, m.id)} />
                        </div>
                        <div class="flex items-center gap-1 shrink-0 opacity-0 group-hover:opacity-100 transition">
                          <button
                            type="button"
                            phx-click="edit_plan_meal"
                            phx-value-id={m.id}
                            class="px-2 py-1 rounded text-[11px] text-parchment-dim hover:text-parchment hover:bg-ink-panel2 transition"
                          >
                            {gettext("Edit")}
                          </button>
                          <button
                            type="button"
                            phx-click="delete_plan_meal"
                            phx-value-id={m.id}
                            data-confirm={gettext("Remove this meal from the plan?")}
                            class="px-2 py-1 rounded text-[11px] text-parchment-dim hover:text-paprika transition"
                          >
                            ✕
                          </button>
                        </div>
                      </div>
                    </div>
                  </div>
                </div>
                <.link
                  :if={plan.imported_at}
                  navigate={~p"/calendar"}
                  class="inline-block mt-2 text-xs text-basil hover:underline"
                >
                  {gettext("View on calendar →")}
                </.link>
              </div>
            </div>
          </div>
        </div>
      </div>

      <.modal
        :if={@live_action == :new}
        id="new-blueprint-modal"
        show
        on_cancel={JS.patch(~p"/nutritionist/blueprints")}
      >
        <h2 class="text-lg font-display font-medium text-parchment mb-4">
          {gettext("New template")}
        </h2>
        <.simple_form for={@new_form} phx-submit="create">
          <.input
            field={@new_form[:name]}
            type="text"
            label={gettext("Name")}
            placeholder={gettext("e.g. Low-FODMAP week")}
          />
          <:actions>
            <.button type="primary">{gettext("Create & edit")}</.button>
          </:actions>
        </.simple_form>
      </.modal>

      <.modal
        :if={@import_form}
        id="import-plan-modal"
        show
        on_cancel={JS.push("close_import")}
      >
        <h2 class="text-lg font-display font-medium text-parchment mb-2">
          {gettext("Import to calendar")}
        </h2>
        <p class="text-parchment-dim text-sm mb-4">
          {gettext("Choose the start date — the plan's 7 days will be laid out from there.")}
          <span class="text-paprika-soft">
            {gettext(
              "Every meal already logged on the selected calendar during that week (including meals entered by hand) will be permanently deleted and replaced."
            )}
          </span>
        </p>
        <.simple_form for={@import_form} phx-submit="import_plan">
          <.input
            :if={@clients != []}
            field={@import_form[:target_user_id]}
            type="select"
            label={gettext("Import for")}
            options={client_options(@clients, @user)}
          />
          <.input field={@import_form[:start_date]} type="date" label={gettext("Start date")} />
          <:actions>
            <.button
              type="primary"
              data-confirm={
                gettext(
                  "This replaces that whole week on the selected calendar — any meals already logged there will be deleted. Continue?"
                )
              }
            >
              {gettext("Add to calendar")}
            </.button>
          </:actions>
        </.simple_form>
      </.modal>

      <.modal
        :if={@editing_plan_meal}
        id="edit-meal-modal"
        show
        on_cancel={JS.push("close_meal_edit")}
      >
        <.live_component
          module={MehungryWeb.MealBlueprintLive.PlanMealFormComponent}
          id={"plan-meal-form-#{@editing_plan_meal.id}"}
          plan_meal={@editing_plan_meal}
          current_user={@user}
        />
      </.modal>
    </div>
    """
  end

  # ── view helpers ──────────────────────────────────────────────────────────────

  # The page's two actions: in the header, or in the empty state (7-G).
  defp template_actions(assigns) do
    ~H"""
    <.action
      variant={:secondary}
      phx-click="add_diet_patterns"
      data-confirm={gettext("Add the starter diet patterns you don't already have?")}
    >
      {gettext("+ Starter diet patterns")}
    </.action>
    <.action patch={~p"/nutritionist/blueprints/new"}>{gettext("+ New template")}</.action>
    """
  end

  defp plan_status_badge(%{status: "generating"} = assigns) do
    ~H"""
    <span class="text-[10px] px-1.5 py-0.5 rounded bg-amber-500/20 text-amber-400">{gettext(
      "generating…"
    )}</span>
    """
  end

  defp plan_status_badge(%{status: "failed"} = assigns) do
    ~H"""
    <span class="text-[10px] px-1.5 py-0.5 rounded bg-paprika/20 text-paprika">{gettext("failed")}</span>
    """
  end

  defp plan_status_badge(assigns), do: ~H""

  # ── compatibility indicators ────────────────────────────────────────────────

  # Day heading + whole-day blueprint indicators: calorie over/under target,
  # a violation count, and any required compound/nutrient no meal covers today.
  attr(:day_index, :any, required: true)
  attr(:report, :any, default: nil)

  defp day_header(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center gap-1.5 mb-1.5">
      <span class="text-parchment-dim text-xs font-semibold uppercase tracking-wide">
        {gettext("Day %{n}", n: @day_index)}
      </span>
      <.calorie_badge :if={@report} report={@report} />
      <span
        :if={@report && @report["violation_count"] > 0}
        class="inline-flex items-center gap-1 text-[10px] px-1.5 py-0.5 rounded-full bg-paprika/20 text-paprika"
        title={"#{@report.violation_count} blueprint violation(s) among today's meals"}
      >
        ⚠ {@report.violation_count}
      </span>
      <span
        :for={miss <- missing_required(@report)}
        class="text-[10px] px-1.5 py-0.5 rounded-full bg-ink-panel2 text-parchment-dim normal-case"
        title={"Blueprint requires #{miss}, but no meal today includes it"}
      >
        missing: {miss}
      </span>
    </div>
    """
  end

  defp missing_required(%{"missing_required" => list}) when is_list(list), do: list
  defp missing_required(_), do: []

  # Day energy vs the blueprint's calorie aim, hidden when the day has no target.
  attr(:report, :map, required: true)

  defp calorie_badge(%{report: %{"calorie_status" => "no_target"}} = assigns), do: ~H""

  defp calorie_badge(assigns) do
    ~H"""
    <span
      class={[
        "inline-flex items-center gap-1 text-[10px] px-1.5 py-0.5 rounded-full [font-variant-numeric:tabular-nums]",
        calorie_badge_class(@report["calorie_status"])
      ]}
      title={calorie_tooltip(@report)}
    >
      {@report["calorie_total"]} / {@report["calorie_target"]} kcal
      <span :if={@report["calorie_status"] != "ok"}>{calorie_delta_label(@report["calorie_delta"])}</span>
    </span>
    """
  end

  defp calorie_badge_class("over"), do: "bg-paprika/20 text-paprika"
  defp calorie_badge_class("under"), do: "bg-amber-500/20 text-amber-400"
  defp calorie_badge_class("ok"), do: "bg-basil/20 text-basil"
  defp calorie_badge_class(_), do: "bg-ink-panel2 text-parchment-dim"

  defp calorie_delta_label(delta) when is_integer(delta) and delta > 0, do: "· +#{delta}"
  defp calorie_delta_label(delta) when is_integer(delta), do: "· #{delta}"
  defp calorie_delta_label(_), do: ""

  defp calorie_tooltip(%{"calorie_status" => :over, "calorie_delta" => d}),
    do: "#{d} kcal over the day's calorie target"

  defp calorie_tooltip(%{calorie_status: :under, calorie_delta: d}),
    do: "#{abs(d)} kcal under the day's calorie target"

  defp calorie_tooltip(_), do: "On the day's calorie target"

  # Per-meal badges: red for an avoided compound/nutrient present, green for a
  # required one. Hover (native title) explains each.
  attr(:report, :any, default: nil)

  defp meal_badges(%{report: nil} = assigns), do: ~H""
  defp meal_badges(%{report: %{"violations" => [], "matches" => []}} = assigns), do: ~H""

  defp meal_badges(assigns) do
    ~H"""
    <div class="flex flex-wrap gap-1 mt-1">
      <.compat_badge :for={e <- @report.violations} entry={e} />
      <.compat_badge :for={e <- @report.matches} entry={e} />
    </div>
    """
  end

  attr(:entry, :map, required: true)

  defp compat_badge(assigns) do
    ~H"""
    <span
      class={[
        "inline-flex items-center gap-1 text-[10px] px-1.5 py-0.5 rounded-full cursor-help normal-case",
        badge_class(@entry.direction)
      ]}
      title={badge_tooltip(@entry)}
    >
      {badge_icon(@entry.direction)} {@entry.name}
    </span>
    """
  end

  defp badge_class(:avoid), do: "bg-paprika/20 text-paprika border border-paprika/40"
  defp badge_class(:required), do: "bg-basil/20 text-basil border border-basil/40"

  defp badge_icon(:avoid), do: "⚠"
  defp badge_icon(:required), do: "✓"

  defp badge_tooltip(%{direction: :avoid, via: :family, name: name}),
    do: "Contains #{name} — a compound family this blueprint says to avoid"

  defp badge_tooltip(%{direction: :required, via: :family, name: name}),
    do: "Includes #{name} — a compound family this blueprint requires"

  defp badge_tooltip(%{direction: :avoid, kind: :compound, name: name}),
    do: "Contains #{name}, which this blueprint says to avoid"

  defp badge_tooltip(%{direction: :avoid, kind: :nutrient, name: name}),
    do: "High in #{name}, which this blueprint says to avoid"

  defp badge_tooltip(%{direction: :required, kind: :compound, name: name}),
    do: "Includes #{name}, which this blueprint requires"

  defp badge_tooltip(%{direction: :required, kind: :nutrient, name: name}),
    do: "Provides #{name}, which this blueprint requires"

  # Compatibility lookups into the @compat map (keyed by plan id).
  defp day_report(compat, plan_id, day_index) do
    compat
    |> Map.get(plan_id, %{})
    |> Map.get("days", %{})
    |> Map.get(Integer.to_string(day_index))
  end

  defp meal_report(compat, plan_id, meal_id) do
    compat
    |> Map.get(plan_id, %{})
    |> Map.get("meals", %{})
    |> Map.get(Integer.to_string(meal_id))
  end

  # Groups a plan's meals by their relative day (1..7) for accordion display.
  defp group_by_day_index(meals) do
    meals
    |> Enum.group_by(& &1.day_index)
    |> Enum.sort_by(fn {day_index, _} -> day_index end)
  end

  # A compact recipe row: small thumbnail, title, and a muted basic-info line.
  defp recipe_line(%{m: %{recipe: recipe}} = assigns) when not is_nil(recipe) do
    ~H"""
    <div class="flex items-center gap-2 py-0.5">
      <div class="w-9 h-9 rounded-md overflow-hidden bg-ink-panel2 shrink-0">
        <img
          :if={@m.recipe.image_url}
          src={@m.recipe.image_url}
          alt={@m.recipe.title}
          class="w-full h-full object-cover"
        />
        <div
          :if={!@m.recipe.image_url}
          class="w-full h-full flex items-center justify-center text-parchment-dim text-xs"
        >
          🍽
        </div>
      </div>
      <div class="min-w-0">
        <div class="text-sm text-parchment truncate">{@m.recipe.title}</div>
        <div class="text-parchment-dim text-[11px] truncate">{recipe_info(@m.recipe)}</div>
      </div>
    </div>
    """
  end

  defp recipe_line(assigns), do: ~H""

  # Compact ingredient rows (a meal may hold several): name on the left, quantity
  # + unit on the right.
  defp ingredient_lines(%{m: %{ingredients: ingredients}} = assigns)
       when is_list(ingredients) and ingredients != [] do
    ~H"""
    <div
      :for={ing <- @m.ingredients}
      class="flex items-center justify-between gap-2 py-0.5 pl-1"
    >
      <div class="flex items-center gap-2 min-w-0">
        <span class="w-9 h-9 rounded-md bg-basil/15 text-basil flex items-center justify-center text-xs shrink-0">
          🥗
        </span>
        <span class="text-sm text-parchment truncate">{ing.ingredient.name}</span>
      </div>
      <span class="text-parchment-dim text-xs shrink-0 [font-variant-numeric:tabular-nums]">
        {format_quantity(ing.quantity)} {Mehungry.Food.RecipeIngredient.unit_label(ing)}
      </span>
    </div>
    """
  end

  defp ingredient_lines(assigns), do: ~H""

  # Muted "2 servings · Easy · 25 min" line, dropping any parts that are missing.
  defp recipe_info(recipe) do
    [
      recipe.servings && "#{recipe.servings} servings",
      difficulty_label(recipe.difficulty),
      cooking_time(recipe)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
  end

  defp difficulty_label(1), do: "Easy"
  defp difficulty_label(2), do: "Medium"
  defp difficulty_label(3), do: "Difficult"
  defp difficulty_label(_), do: nil

  defp cooking_time(%{cooking_time_lower_limit: t}) when is_integer(t) and t > 0, do: "#{t} min"
  defp cooking_time(_), do: nil

  defp format_quantity(q) when is_float(q) do
    if q == Float.round(q), do: q |> trunc() |> Integer.to_string(), else: Float.to_string(q)
  end

  defp format_quantity(nil), do: ""
  defp format_quantity(q), do: to_string(q)

  # ── lifecycle ─────────────────────────────────────────────────────────────────

  @impl true
  def mount(_params, session, socket) do
    user = Accounts.get_user_by_session_token(session["user_token"])

    socket =
      socket
      |> assign(:user, user)
      |> assign(:page_title, gettext("Templates"))
      |> assign(:new_form, to_form(%{"name" => ""}, as: :blueprint))
      # Safe empty defaults so the disconnected (first-paint) render is valid; the
      # real per-user data is loaded once the socket connects (this is a private,
      # noindex page the user always upgrades to WS, so the dead-render queries
      # would be wasted DB-pool load). See docs/implementation/liveview_optimization_plan.md.
      |> assign(:blueprints, [])
      |> assign(:plans_by_blueprint, %{})
      |> assign(:clients, [])
      |> assign(:expanded_plans, MapSet.new())
      |> assign(:compat, %{})
      |> assign(:generating_ids, MapSet.new())
      |> assign(:import_plan_id, nil)
      |> assign(:import_form, nil)
      |> assign(:editing_plan_meal, nil)

    socket =
      if connected?(socket) do
        # Generation runs as an Oban job and reports on this topic. A run whose
        # worker was hard-killed is failed first so its plan stops reading
        # "generating".
        MehungryWeb.Endpoint.subscribe(MealPlanWorker.topic(user.id))
        Mehungry.MealPlanJobs.fail_stale_for_user(user.id)
        schedule_generation_liveness()

        blueprints = MealBlueprints.list_blueprints_for_user(user.id)
        plans_by_blueprint = load_plans(user.id, blueprints)

        socket
        |> assign(:blueprints, blueprints)
        |> assign(:plans_by_blueprint, plans_by_blueprint)
        |> assign(:generating_ids, generating_ids(plans_by_blueprint))
        |> assign(:clients, load_client_targets(user.id))
      else
        socket
      end

    {:ok, socket}
  end

  @impl true
  def handle_params(_params, _uri, socket) do
    {:noreply, socket}
  end

  # ── events ────────────────────────────────────────────────────────────────────

  @impl true
  def handle_event("create", %{"blueprint" => %{"name" => name}}, socket) do
    user = socket.assigns.user
    name = String.trim(name)

    if name == "" do
      {:noreply, put_flash(socket, :error, gettext("Please enter a name."))}
    else
      case MealBlueprints.create_blueprint(MealBlueprints.default_blueprint_attrs(user.id, name)) do
        {:ok, blueprint} ->
          {:noreply, push_navigate(socket, to: ~p"/nutritionist/blueprints/#{blueprint.id}/edit")}

        {:error, _changeset} ->
          {:noreply, put_flash(socket, :error, gettext("Could not create the template."))}
      end
    end
  end

  @impl true
  def handle_event("add_diet_patterns", _params, socket) do
    user = socket.assigns.user
    # Re-seed: instantiate any missing diet pattern AND refresh unedited copies to
    # the latest template, leaving user-edited copies alone (safe to click
    # repeatedly). The blueprints are self-contained — no backing condition.
    {:ok, tally} = DietPatterns.sync_for_user(user.id)

    {:noreply,
     socket |> put_flash(:info, DietPatterns.sync_summary(tally)) |> reload_blueprints()}
  end

  @impl true
  def handle_event("duplicate", %{"id" => id}, socket) do
    user = socket.assigns.user
    blueprint = MealBlueprints.get_blueprint!(user.id, id)
    {:ok, _copy} = MealBlueprints.duplicate_blueprint(blueprint)

    {:noreply, reload_blueprints(socket)}
  end

  @impl true
  def handle_event("delete", %{"id" => id}, socket) do
    user = socket.assigns.user
    blueprint = MealBlueprints.get_blueprint!(user.id, id)
    {:ok, _} = MealBlueprints.delete_blueprint(blueprint)

    {:noreply, reload_blueprints(socket)}
  end

  @impl true
  def handle_event("toggle_plan", %{"id" => id}, socket) do
    id = String.to_integer(id)

    expanded =
      if MapSet.member?(socket.assigns.expanded_plans, id) do
        MapSet.delete(socket.assigns.expanded_plans, id)
      else
        MapSet.put(socket.assigns.expanded_plans, id)
      end

    {:noreply, socket |> assign(:expanded_plans, expanded) |> refresh_compat()}
  end

  @impl true
  def handle_event("generate", %{"id" => id}, socket) do
    user = socket.assigns.user
    blueprint_id = String.to_integer(id)

    cond do
      MapSet.member?(socket.assigns.generating_ids, blueprint_id) ->
        {:noreply, socket}

      Mehungry.MealPlanJobs.check_quota(user.id) == {:error, :quota_exceeded} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "You've reached your meal-plan generation limit for this month."
         )}

      true ->
        start_generation(socket, blueprint_id)
    end
  end

  @impl true
  def handle_event("open_import", %{"id" => id}, socket) do
    plan_id = String.to_integer(id)
    today = Date.utc_today()

    {:noreply,
     socket
     |> assign(:import_plan_id, plan_id)
     |> assign(
       :import_form,
       to_form(
         %{
           "start_date" => Date.to_iso8601(today),
           "target_user_id" => Integer.to_string(socket.assigns.user.id)
         },
         as: :import
       )
     )}
  end

  @impl true
  def handle_event("close_import", _params, socket) do
    {:noreply, socket |> assign(:import_plan_id, nil) |> assign(:import_form, nil)}
  end

  @impl true
  def handle_event("import_plan", %{"import" => params}, socket) do
    user = socket.assigns.user
    start_date = params["start_date"]

    with plan_id when not is_nil(plan_id) <- socket.assigns.import_plan_id,
         {:ok, date} <- Date.from_iso8601(start_date),
         {:ok, target} <- resolve_import_target(socket, params["target_user_id"]),
         plan <- MealBlueprints.get_plan!(user.id, plan_id) do
      {:ok, created, skipped, deleted} =
        MealBlueprints.import_plan_to_calendar(target.id, plan, date, added_by: user.id)

      {:noreply,
       socket
       |> assign(:import_plan_id, nil)
       |> assign(:import_form, nil)
       |> put_flash(:info, import_message(created, skipped, deleted, target, user))
       |> reload_blueprints()}
    else
      _ ->
        {:noreply,
         socket
         |> assign(:import_plan_id, nil)
         |> assign(:import_form, nil)
         |> put_flash(:error, gettext("Could not import this plan."))}
    end
  end

  @impl true
  def handle_event("delete_plan", %{"id" => id}, socket) do
    user = socket.assigns.user
    plan_id = String.to_integer(id)

    case safe_get_plan(user.id, plan_id) do
      %_{} = plan ->
        {:ok, _} = MealBlueprints.delete_plan(plan)

        {:noreply,
         socket
         |> assign(:expanded_plans, MapSet.delete(socket.assigns.expanded_plans, plan_id))
         |> put_flash(:info, gettext("Plan deleted."))
         |> reload_blueprints()}

      nil ->
        {:noreply, put_flash(socket, :error, gettext("Plan not found."))}
    end
  end

  @impl true
  def handle_event("edit_plan_meal", %{"id" => id}, socket) do
    case safe_get_plan_meal(socket.assigns.user.id, String.to_integer(id)) do
      %_{} = meal -> {:noreply, assign(socket, :editing_plan_meal, meal)}
      nil -> {:noreply, put_flash(socket, :error, gettext("Meal not found."))}
    end
  end

  @impl true
  def handle_event("close_meal_edit", _params, socket) do
    {:noreply, assign(socket, :editing_plan_meal, nil)}
  end

  @impl true
  def handle_event("delete_plan_meal", %{"id" => id}, socket) do
    case safe_get_plan_meal(socket.assigns.user.id, String.to_integer(id)) do
      %_{} = meal ->
        {:ok, _} = MealBlueprints.delete_plan_meal(meal)
        {:noreply, socket |> put_flash(:info, gettext("Meal removed.")) |> reload_blueprints()}

      nil ->
        {:noreply, put_flash(socket, :error, gettext("Meal not found."))}
    end
  end

  # Creates the plan row ("generating") and hands the run to the shared
  # `MealPlanWorker` — an Oban job, so it finishes even if this page is closed.
  # The worker stores the meals on the plan (or marks it failed).
  defp start_generation(socket, blueprint_id) do
    user = socket.assigns.user
    blueprint = MealBlueprints.get_blueprint!(user.id, blueprint_id)
    start_date = Date.utc_today()

    {:ok, plan} =
      MealBlueprints.create_plan(%{
        name: "Plan · #{Calendar.strftime(start_date, "%b %-d, %Y")}",
        start_date: start_date,
        status: "generating",
        blueprint_id: blueprint.id,
        user_id: user.id
      })

    enqueued =
      MealPlanWorker.enqueue(%{
        user_id: user.id,
        start_date: start_date,
        notes: MealBlueprints.blueprint_preferences(blueprint),
        blueprint_id: blueprint.id,
        blueprint_plan_id: plan.id
      })

    socket =
      case enqueued do
        {:ok, _job} ->
          assign(socket, :expanded_plans, MapSet.put(socket.assigns.expanded_plans, plan.id))

        {:error, _reason} ->
          MealBlueprints.update_plan(plan, %{status: "failed", error: "could not start"})

          put_flash(
            socket,
            :error,
            gettext("Could not start the plan generation. Please try again.")
          )
      end

    {:noreply, reload_blueprints(socket)}
  end

  # ── plan-meal edit form (PlanMealFormComponent) ─────────────────────────────────

  @impl true
  def handle_info({:plan_meal_saved, %{flash: flash}}, socket) do
    # Reload closes the modal and re-runs refresh_compat, so the day badges update.
    {:noreply,
     socket
     |> assign(:editing_plan_meal, nil)
     |> put_flash(:info, flash)
     |> reload_blueprints()}
  end

  @impl true
  def handle_info({:plan_meal_edit_cancelled}, socket) do
    {:noreply, assign(socket, :editing_plan_meal, nil)}
  end

  # ── async generation result (MealPlanWorker → `meal_plan:<user_id>`) ──────────
  # Only blueprint-plan runs are handled here; the same topic also carries the
  # user's calendar generations.

  @impl true
  def handle_info(
        %Phoenix.Socket.Broadcast{
          event: "result",
          payload: %{blueprint_plan_id: plan_id, meals: result}
        },
        socket
      )
      when not is_nil(plan_id) do
    {:noreply,
     socket
     |> put_flash(
       :info,
       "Generated a #{result["created_count"]}-meal plan. Review it, then import to your calendar."
     )
     |> reload_blueprints()}
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{
          event: "progress",
          payload: %{blueprint_plan_id: plan_id, status: "error"} = payload
        },
        socket
      )
      when not is_nil(plan_id) do
    {:noreply,
     socket
     |> put_flash(:error, payload[:error] || gettext("Could not generate the plan."))
     |> reload_blueprints()}
  end

  def handle_info(%Phoenix.Socket.Broadcast{topic: "meal_plan:" <> _}, socket) do
    {:noreply, socket}
  end

  # A worker that is hard-killed broadcasts nothing, so while any blueprint reads
  # "Generating…" the runs are reconciled periodically and the list reloaded.
  def handle_info(:generation_liveness, socket) do
    schedule_generation_liveness()

    if MapSet.size(socket.assigns.generating_ids) > 0 do
      Mehungry.MealPlanJobs.fail_stale_for_user(socket.assigns.user.id)
      {:noreply, reload_blueprints(socket)}
    else
      {:noreply, socket}
    end
  end

  @generation_liveness_ms 15_000
  defp schedule_generation_liveness,
    do: Process.send_after(self(), :generation_liveness, @generation_liveness_ms)

  defp reload_blueprints(socket) do
    user = socket.assigns.user
    blueprints = MealBlueprints.list_blueprints_for_user(user.id)

    plans_by_blueprint = load_plans(user.id, blueprints)

    socket
    |> assign(:blueprints, blueprints)
    |> assign(:plans_by_blueprint, plans_by_blueprint)
    |> assign(:generating_ids, generating_ids(plans_by_blueprint))
    |> refresh_compat()
  end

  # The blueprints with a run in flight — read from the plan rows (the durable
  # truth), so the "Generating…" state survives leaving and re-opening the page.
  defp generating_ids(plans_by_blueprint) do
    for {blueprint_id, plans} <- plans_by_blueprint,
        Enum.any?(plans, &(&1.status == "generating")),
        into: MapSet.new(),
        do: blueprint_id
  end

  # Recomputes the blueprint-compatibility report for every currently-expanded,
  # completed plan (cheap: usually one open at a time). Keyed by plan id so the
  # render can look up each day/meal's badges. Runs after any edit that changes a
  # plan's meals, so indicators stay live.
  defp refresh_compat(socket) do
    user = socket.assigns.user
    plans_by_bp = socket.assigns.plans_by_blueprint

    expanded = socket.assigns.expanded_plans

    compat =
      for {bp_id, plans} <- plans_by_bp,
          plan <- plans,
          MapSet.member?(expanded, plan.id),
          plan.status == "completed",
          report = safe_compat(user.id, bp_id, plan.id),
          not is_nil(report),
          into: %{} do
        {plan.id, report}
      end

    assign(socket, :compat, compat)
  end

  defp safe_compat(user_id, blueprint_id, plan_id) do
    plan = MealBlueprints.get_plan!(user_id, plan_id)
    plan.compatibility
  rescue
    _ -> nil
  end

  defp load_plans(user_id, blueprints) do
    Map.new(blueprints, fn bp ->
      {bp.id, MealBlueprints.list_plans_for_blueprint(user_id, bp.id)}
    end)
  end

  defp safe_get_plan(user_id, plan_id) do
    MealBlueprints.get_plan!(user_id, plan_id)
  rescue
    Ecto.NoResultsError -> nil
  end

  defp safe_get_plan_meal(user_id, plan_meal_id) do
    MealBlueprints.get_plan_meal!(user_id, plan_meal_id)
  rescue
    Ecto.NoResultsError -> nil
  end

  # The nutritionist's assigned clients (platform users with a real calendar),
  # the pool the plan can be imported for alongside the nutritionist themselves.
  defp load_client_targets(professional_id) do
    professional_id
    |> Professionals.list_clients()
    |> Enum.map(& &1.client)
    |> Enum.reject(&is_nil/1)
  end

  # Select options for the import target: the nutritionist first, then each client.
  defp client_options(clients, user) do
    [{"Myself", Integer.to_string(user.id)}] ++
      Enum.map(clients, fn client ->
        {client_label(client), Integer.to_string(client.id)}
      end)
  end

  defp client_label(%{name: name}) when is_binary(name) and name != "", do: name
  defp client_label(%{email: email}) when is_binary(email), do: email
  defp client_label(_), do: "Client"

  # Resolves (and authorizes) the chosen import target to a %User{}: only the
  # nutritionist themselves or one of their assigned clients is allowed.
  defp resolve_import_target(socket, target_user_id) do
    user = socket.assigns.user

    case target_user_id do
      nil ->
        {:ok, user}

      "" ->
        {:ok, user}

      id_str ->
        with {id, ""} <- Integer.parse(id_str),
             target when not is_nil(target) <- find_import_target(socket, id) do
          {:ok, target}
        else
          _ -> :error
        end
    end
  end

  defp find_import_target(socket, id) do
    user = socket.assigns.user

    if id == user.id do
      user
    else
      Enum.find(socket.assigns.clients, &(&1.id == id))
    end
  end

  defp import_message(created, skipped, deleted, target, user) do
    whose =
      if target.id == user.id, do: "your calendar", else: "#{client_label(target)}'s calendar"

    [
      "Added #{created} meals to #{whose}",
      deleted > 0 && ", replacing #{deleted} existing meal#{plural(deleted)} that week",
      skipped > 0 && " (#{skipped} skipped)",
      "."
    ]
    |> Enum.reject(&(&1 == false))
    |> Enum.join()
  end

  defp plural(1), do: ""
  defp plural(_), do: "s"
end
