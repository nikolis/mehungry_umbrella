defmodule MehungryWeb.CalendarLive.Calendar.Editor do
  @moduledoc """
  The nutritionist authoring surface: a week-at-a-glance **grid** (meal-type rows
  × 7 day columns) for laying a client's plan down fast.

  Unlike the consumer `Reader` (today-first reading) and the former stacked-
  accordion widget, every slot is visible at once: each cell shows its meals as
  chips, empty cells show "+ add", and a sticky totals row tracks each day's
  energy/macros against the client's target. In-cell add + chip-edit route to the
  parent `ClientCalendar`'s existing modal flow (`add_cell` / `edit_modal`); week
  nav hands the date to the parent (`{:particular_date, …}`). Past-date columns
  render read-only (the parent also guards writes). Degrades to horizontal scroll
  on narrow screens.
  """
  use MehungryWeb, :live_component

  alias MehungryWeb.CalendarLive.Calendar.Locale
  alias Mehungry.NutrientUtils, as: Nu
  alias Mehungry.History.MealType

  @impl true
  def mount(socket), do: {:ok, assign(socket, :current_language, "en")}

  @impl true
  def update(assigns, socket) do
    current_date =
      case assigns.particular_date do
        nil -> Date.utc_today()
        %Date{} = d -> d
        s when is_binary(s) -> parse_date(s)
      end

    language = Map.get(assigns, :current_language, "en")
    first = Date.beginning_of_week(current_date)
    last = Date.add(first, 6)
    days = Enum.map(0..6, &Date.add(first, &1))
    meals = assigns.user_meals

    has_unsorted = Enum.any?(meals, fn m -> normalize_type(Map.get(m, :meal_type)) == nil end)

    # The bedtime snack (9-A) is a row where it's offered (gestational
    # diabetes, `:bedtime_slot`) or where a meal already sits in it.
    bedtime? =
      Map.get(assigns, :bedtime_slot) == true or
        Enum.any?(meals, &(Map.get(&1, :meal_type) == MealType.bedtime()))

    rows = MealType.with_bedtime(bedtime?) ++ if(has_unsorted, do: [nil], else: [])

    {:ok,
     socket
     |> assign(
       current_date: current_date,
       first: first,
       last: last,
       days: days,
       rows: rows,
       cells: group_cells(meals, days, rows, assigns.user && assigns.user.id),
       # Gestational diabetes (10-B): carbohydrate per meal in each cell.
       cell_carbs:
         if(Map.get(assigns, :bedtime_slot) == true,
           do: cell_carbs(meals, days, rows),
           else: %{}
         ),
       client_logged?:
         Enum.any?(meals, &(Map.get(&1, :added_by_id) == (assigns.user && assigns.user.id))),
       client_changed?:
         Enum.any?(meals, fn m ->
           not is_nil(Map.get(m, :client_changed_at)) and
             Map.get(m, :added_by_id) != (assigns.user && assigns.user.id)
         end),
       day_macros: Map.new(days, fn d -> {d, day_macro(meals, d)} end),
       groups: groups_by_type(meals, language),
       today: Date.utc_today(),
       # The nutritionist's Plan passes the client's calorie range (8-H: one
       # calorie expression, the range, everywhere); a person's own calendar
       # its single target. The helpers below take either.
       calorie_target: Map.get(assigns, :calorie_band) || Map.get(assigns, :calorie_target),
       target_href: Map.get(assigns, :target_href),
       # The macro targets the nutritionist set (C-8, `MacroTargets.daily/2`), or
       # nil. Nutritionist Plan only.
       macro_targets: Map.get(assigns, :macro_targets),
       week_past?: Date.compare(last, Date.utc_today()) == :lt,
       device_width: Map.get(assigns, :device_width),
       # A pending AI draft's meals, shown in their cells as "draft" (5-J):
       # %{{date, meal_type} => [label]}. Nutritionist Plan only.
       draft_items: Map.get(assigns, :draft_items) || %{},
       # The pending draft is a sent week reopened, not written by the AI (D-5).
       draft_reopened: Map.get(assigns, :draft_reopened) == true,
       # Meals holding one of the client's allergies, marked in their cell
       # with the allergen's name, or "low lactose" (6-A, 7-B):
       # %{meal_id => %{codes, low_lactose}}. Nutritionist Plan only.
       allergen_meals: Map.get(assigns, :allergen_meals) || %{},
       # Foods the client should avoid — not allergies (10-C): `%{meal_id => [item]}`.
       soft_avoid: Map.get(assigns, :soft_avoid) || %{},
       # The same marks for a pending draft's items (7-B):
       # %{{date, meal_type, label} => %{codes, low_lactose}}.
       draft_marks: Map.get(assigns, :draft_marks) || %{},
       # A pending draft's day totals (`%{date => macro summary}`), shown in the
       # Totals row where the calendar has none yet (6-C).
       draft_macros: Map.get(assigns, :draft_macros) || %{},
       # Each day against the client's nutrient limits (8-G):
       # %{date => [%{text, over?, missing}]}. Nutritionist Plan only.
       limit_days: Map.get(assigns, :limit_days) || %{},
       # Each day's vitamins & minerals (`DayMicronutrients`), and the pending
       # draft's for days the calendar has nothing on yet. Nutritionist Plan only;
       # nil hides the row.
       micro_days: Map.get(assigns, :micro_days),
       draft_micro_days: Map.get(assigns, :draft_micro_days) || %{},
       current_language: language
     )}
  end

  ## ------------------------------------ Render -------------------------------

  @impl true
  def render(assigns) do
    if is_nil(assigns.device_width) do
      MehungryWeb.SvgComponents.get_loading(assigns)
    else
      render_grid(assigns)
    end
  end

  defp render_grid(assigns) do
    assigns =
      assigns
      |> assign(:focus, assigns.current_date)
      |> assign(:focus_macro, assigns.day_macros[assigns.current_date])
      |> assign(:focus_past, past?(assigns.current_date, assigns.today))

    ~H"""
    <div class="bg-ink pt-3 pb-24">
      <%!-- The week is navigated from the page header (7-E). --%>
      <!-- Full week grid (tablet / desktop) -->
      <div class="hidden md:block px-2 sm:px-4 overflow-x-auto">
        <div
          class="min-w-[48rem] grid gap-px bg-line border border-line rounded-xl overflow-hidden"
          style="grid-template-columns: 7.5rem repeat(7, minmax(0, 1fr));"
        >
          <!-- Header row -->
          <div class="bg-ink-panel2"></div>
          <%!-- Today is marked in its header — the date in a filled circle and
               "today" — not by a brand-coloured column; past days are dimmed
               (7-E). --%>
          <div
            :for={day <- @days}
            aria-current={day == @today && "date"}
            class={[
              "group relative bg-ink-panel2 px-1 py-1.5 text-center",
              past?(day, @today) && "opacity-60"
            ]}
          >
            <div class="text-xs uppercase tracking-wide text-parchment-dim">
              {day_name_short(day, @current_language)}
            </div>
            <div class={[
              "mx-auto text-sm font-bold [font-variant-numeric:tabular-nums]",
              if(day == @today,
                do: "flex h-6 w-6 items-center justify-center rounded-full bg-parchment text-ink",
                else: "text-parchment"
              )
            ]}>
              {Calendar.strftime(day, "%-d")}
            </div>
            <span :if={day == @today} class="block text-xs text-parchment">{gettext("today")}</span>
            <%!-- Copy this day's meals onto another day (the page asks which). --%>
            <button
              :if={@day_macros[day]}
              type="button"
              phx-click="copy_day_open"
              phx-value-date={Calendar.strftime(day, "%Y-%m-%d")}
              title={gettext("Copy day")}
              aria-label={
                gettext("Copy the meals of %{day}",
                  day: MehungryWeb.DateFmt.strftime(day, "%A, %B %-d")
                )
              }
              class="absolute right-1 top-1 rounded p-0.5 text-parchment-dim hover:text-parchment focus-visible:opacity-100 transition [@media(hover:hover)]:opacity-0 group-hover:opacity-100"
            >
              <.icon name="hero-document-duplicate" class="w-3.5 h-3.5" />
            </button>
          </div>

          <!-- Meal-type rows -->
          <%= for type <- @rows do %>
            <div class="group relative bg-ink-panel flex items-center justify-between gap-1 px-2 py-2 text-xs font-medium text-parchment-dim [overflow-wrap:break-word]">
              <span class="flex flex-col items-start gap-1">
                <span>{meal_type_label(type, @current_language)}</span>
                <%!-- The slot's groups this week (meals set on several days),
                     each changed only through here or a click on its days. --%>
                <button
                  :if={@groups[type]}
                  type="button"
                  phx-click={JS.toggle(to: "#groups-#{type}")}
                  aria-controls={"groups-#{type}"}
                  title={gettext("Meals on several days")}
                  aria-label={
                    ngettext(
                      "%{count} meal on several days in %{meal}",
                      "%{count} meals on several days in %{meal}",
                      length(@groups[type]),
                      meal: meal_type_label(type, @current_language)
                    )
                  }
                  class="inline-flex items-center gap-0.5 rounded-full border border-basil/40 bg-basil/10 px-1.5 py-0.5 normal-case tracking-normal text-basil hover:bg-basil/20"
                >
                  <.icon name="hero-link" class="w-3 h-3" />{length(@groups[type])}
                </button>
              </span>
              <div
                :if={@groups[type]}
                id={"groups-#{type}"}
                phx-click-away={JS.hide(to: "#groups-#{type}")}
                class="hidden absolute left-full top-1 z-20 ml-1 w-60 rounded-lg border border-ink-panel2 bg-ink-panel p-1 normal-case tracking-normal shadow-lg"
              >
                <button
                  :for={g <- @groups[type]}
                  type="button"
                  phx-click="edit_group"
                  phx-value-group={g.id}
                  class="block w-full rounded px-2 py-1.5 text-left hover:bg-ink-panel2"
                >
                  <span class="flex items-center gap-1 text-xs text-parchment">
                    <.icon name="hero-link" class="w-3 h-3 shrink-0 text-basil" />
                    <span class="truncate">{g.title}</span>
                  </span>
                  <span class="block text-xs text-parchment-dim">{g.days}</span>
                </button>
              </div>
              <%!-- Add one meal to this slot on several days of the week. --%>
              <button
                :if={type && not @week_past?}
                type="button"
                phx-click="add_days_open"
                phx-value-type={type}
                title={gettext("Add to several days")}
                aria-label={
                  gettext("Add to %{meal} on several days",
                    meal: meal_type_label(type, @current_language)
                  )
                }
                class="shrink-0 rounded p-0.5 text-parchment-dim hover:text-paprika-soft focus-visible:opacity-100 transition [@media(hover:hover)]:opacity-0 group-hover:opacity-100"
              >
                <.icon name="hero-squares-plus" class="w-4 h-4" />
              </button>
            </div>
            <.cell
              :for={day <- @days}
              items={@cells[{day, type}]}
              drafts={Map.get(@draft_items, {day, type}, [])}
              draft_reopened={@draft_reopened}
              draft_marks={cell_draft_marks(@draft_marks, day, type)}
              allergen_meals={@allergen_meals}
              soft_avoid={@soft_avoid}
              date_str={Calendar.strftime(day, "%Y-%m-%d")}
              type_str={type || ""}
              past={past?(day, @today)}
              where={slot_and_day(type, day, @current_language)}
              carbs={Map.get(@cell_carbs, {day, type})}
            />
          <% end %>

          <!-- Totals row -->
          <div class="bg-ink-panel flex flex-col justify-center gap-0.5 px-2 py-2">
            <span class="text-xs uppercase tracking-wide text-basil-soft">
              {gettext("Totals")}
            </span>
            <.target_note target={@calorie_target} href={@target_href} />
            <span
              :if={@macro_targets && @macro_targets.kcal}
              id="plan-macro-targets"
              class="text-xs text-parchment-dim [font-variant-numeric:tabular-nums]"
            >
              {gettext("P %{p} g · C %{c} g · F %{f} g",
                p: @macro_targets.protein.g,
                c: @macro_targets.carbs.g,
                f: @macro_targets.fat.g
              )}
            </span>
          </div>
          <.totals
            :for={day <- @days}
            day={day}
            macro={@day_macros[day]}
            draft={@draft_macros[day]}
            draft_reopened={@draft_reopened}
            target={@calorie_target}
            macro_targets={@macro_targets}
          />

          <%!-- Each day against the client's nutrient limits (8-G, renal). --%>
          <%= if @limit_days != %{} do %>
            <div class="bg-ink-panel flex flex-col justify-center px-2 py-2">
              <span class="text-xs uppercase tracking-wide text-basil-soft">
                {gettext("Daily limits")}
              </span>
            </div>
            <div
              :for={day <- @days}
              id={"limits-#{day}"}
              class="bg-ink-panel px-2 py-1.5 text-[11px] leading-snug tabular-nums"
            >
              <p
                :for={line <- Map.get(@limit_days, day, [])}
                class={
                  if(line.over?, do: "text-status-crit font-semibold", else: "text-parchment-dim")
                }
              >
                <span :if={line.over?} aria-hidden="true">⚠ </span>{line.text}
              </p>
            </div>
          <% end %>

          <%!-- Each day's vitamins & minerals: a count to compare days, the
               list in a modal (MehungryWeb.NutritionistLive.VitaminsMinerals). --%>
          <%= if @micro_days do %>
            <div class="bg-ink-panel flex flex-col justify-center px-2 py-2">
              <span class="text-xs uppercase tracking-wide text-basil-soft">
                {gettext("Vitamins & minerals")}
              </span>
            </div>
            <div :for={day <- @days} class="bg-ink px-1 py-1.5 text-center">
              <MehungryWeb.NutritionistLive.VitaminsMinerals.summary_button
                date={day}
                day={@micro_days[day] || @draft_micro_days[day]}
                draft?={is_nil(@micro_days[day]) and not is_nil(@draft_micro_days[day])}
              />
            </div>
          <% end %>
        </div>
      </div>

      <%!-- One legend line instead of "Draft" on every chip (7-E). --%>
      <p
        :if={@draft_items != %{}}
        id="draft-legend"
        class="mt-2 px-3 sm:px-4 flex items-center gap-2 text-xs text-parchment-dim"
      >
        <span class="inline-block h-3 w-5 shrink-0 rounded border border-dashed border-paprika/60 bg-paprika/5"></span>
        <%= if @draft_reopened do %>
          {gettext("Draft — not on the client's calendar until you approve it")}
        <% else %>
          {gettext("AI draft — not on the client's calendar until you approve it")}
        <% end %>
      </p>

      <!-- Focus-day view (phones) -->
      <div class="md:hidden px-3">
        <!-- Day picker: seven columns that always fit (6-J — with a minimum
             width per day the strip scrolled and cut off Sunday). -->
        <div class="grid grid-cols-7 gap-1 pb-1">
          <button
            :for={day <- @days}
            type="button"
            phx-target={@myself}
            phx-click="focus-day"
            phx-value-date={Calendar.strftime(day, "%Y-%m-%d")}
            class={[
              "min-w-0 rounded-lg border px-0.5 py-1.5 text-center transition-colors",
              if(day == @focus,
                do: "border-paprika bg-paprika/10",
                else: "border-ink-panel2 bg-ink-panel"
              )
            ]}
          >
            <div class={[
              "text-xs uppercase tracking-wide",
              if(day == @focus, do: "text-paprika-soft", else: "text-parchment-dim")
            ]}>
              {day_name_short(day, @current_language)}
            </div>
            <div class="text-sm font-bold text-parchment [font-variant-numeric:tabular-nums] leading-tight">
              {Calendar.strftime(day, "%-d")}
            </div>
            <span class={[
              "inline-block w-1 h-1 rounded-full mt-0.5",
              if(@day_macros[day], do: "bg-basil", else: "bg-ink-panel2")
            ]}></span>
          </button>
        </div>

        <!-- Focus day: meal-type sections stacked -->
        <div class="mt-3 space-y-2">
          <div
            :for={type <- @rows}
            class="rounded-xl border border-ink-panel2 bg-ink-panel overflow-hidden"
          >
            <div class="flex items-center justify-between gap-2 px-3 py-2 bg-shade/20">
              <span class="text-xs uppercase tracking-wide text-parchment-dim">
                {meal_type_label(type, @current_language)}
              </span>
              <button
                :if={type && not @week_past?}
                type="button"
                phx-click="add_days_open"
                phx-value-type={type}
                aria-label={
                  gettext("Add to %{meal} on several days",
                    meal: meal_type_label(type, @current_language)
                  )
                }
                class="ml-auto shrink-0 rounded-full px-2.5 py-1 text-parchment-dim hover:text-paprika-soft border border-ink-panel2 hover:border-paprika/40 text-xs transition-colors"
              >
                {gettext("several days")}
              </button>
              <button
                :if={not @focus_past}
                type="button"
                phx-click="add_cell"
                phx-value-date={Calendar.strftime(@focus, "%Y-%m-%d")}
                phx-value-type={type || ""}
                aria-label={
                  gettext("Add a meal — %{where}",
                    where: slot_and_day(type, @focus, @current_language)
                  )
                }
                class="shrink-0 rounded-full px-2.5 py-1 text-paprika-soft hover:text-paprika border border-ink-panel2 hover:border-paprika/40 text-xs transition-colors"
              >
                + {gettext("add")}
              </button>
            </div>
            <div :if={@groups[type]} class="flex flex-wrap gap-1.5 px-3 pt-2">
              <button
                :for={g <- @groups[type]}
                type="button"
                phx-click="edit_group"
                phx-value-group={g.id}
                aria-label={gettext("%{meal} on %{days}", meal: g.title, days: g.days)}
                class="inline-flex max-w-full items-center gap-1 rounded-full border border-basil/40 bg-basil/10 px-2 py-0.5 text-xs text-basil hover:bg-basil/20"
              >
                <.icon name="hero-link" class="w-3 h-3 shrink-0" />
                <span class="truncate">{g.title} · {g.days}</span>
              </button>
            </div>
            <div class="p-2 space-y-1.5">
              <%!-- A pending AI draft's meals for this day, as in the week grid
                   (6-C: the phone showed "No meals" under a waiting draft). --%>
              <span
                :for={label <- Map.get(@draft_items, {@focus, type}, [])}
                class="draft-chip block w-full rounded px-2 py-1.5 text-sm border border-dashed border-paprika/60 bg-paprika/5 text-parchment"
                title={draft_chip_title(@draft_reopened)}
              >
                <span class="sr-only">{gettext("Draft")}:</span>
                <span class="block truncate">{label}</span>
                <MehungryWeb.AllergenMarks.allergen_mark
                  item_name={label}
                  codes={draft_mark(@draft_marks, {@focus, type, label}).codes}
                  low_lactose={draft_mark(@draft_marks, {@focus, type, label}).low_lactose}
                  class="block leading-tight break-words"
                />
              </span>
              <%= for item <- @cells[{@focus, type}] do %>
                <%= if @focus_past do %>
                  <button
                    type="button"
                    phx-click="edit_modal"
                    phx-value-id={item.meal_id}
                    aria-label={
                      gettext("View %{title} — %{where}",
                        title: item.label,
                        where: slot_and_day(type, @focus, @current_language)
                      )
                    }
                    class={[
                      "block w-full text-left rounded px-2 py-1.5 text-sm bg-ink-panel2/70 text-parchment-dim hover:text-parchment transition-colors",
                      item.by_client && "border border-dashed border-parchment-dim/40"
                    ]}
                  >
                    <.chip_text
                      item={item}
                      mark={Map.get(@allergen_meals, item.meal_id)}
                      soft={soft_avoid?(@soft_avoid, item)}
                    />
                  </button>
                <% else %>
                  <button
                    type="button"
                    phx-click="edit_modal"
                    phx-value-id={item.meal_id}
                    aria-label={
                      gettext("Edit %{title} — %{where}",
                        title: item.label,
                        where: slot_and_day(type, @focus, @current_language)
                      )
                    }
                    class={[
                      "block w-full text-left rounded px-2 py-1.5 text-sm transition-colors",
                      if(item.by_client,
                        do:
                          "bg-ink border border-dashed border-parchment-dim/50 text-parchment hover:bg-ink-panel2/60",
                        else: "bg-basil/12 border border-basil/30 text-basil-soft hover:bg-basil/20"
                      )
                    ]}
                  >
                    <.chip_text
                      item={item}
                      mark={Map.get(@allergen_meals, item.meal_id)}
                      soft={soft_avoid?(@soft_avoid, item)}
                    />
                  </button>
                <% end %>
              <% end %>
              <p
                :if={@cells[{@focus, type}] == [] and Map.get(@draft_items, {@focus, type}, []) == []}
                class="text-parchment-dim/40 text-xs px-1 py-0.5"
              >
                {gettext("No meals")}
              </p>
            </div>
          </div>
        </div>

        <!-- Focus day totals -->
        <% focus_status = macro_status(@focus_macro, @macro_targets) %>
        <div class="mt-3 rounded-xl border border-ink-panel2 bg-ink-panel px-4 py-3 flex flex-col gap-1">
          <div class="flex items-center justify-between gap-2">
            <span class="text-xs uppercase tracking-wide text-basil-soft">
              {gettext("Day total")}
            </span>
            <%= if @focus_macro do %>
              <span class="[font-variant-numeric:tabular-nums] text-right">
                <span class={["font-bold", kcal_class(@focus_macro.energy_kcal, @calorie_target)]}>
                  {@focus_macro.energy_kcal}
                </span>
                <span :if={@calorie_target} class="text-parchment-dim text-sm">
                  / {target_text(@calorie_target)} kcal · {meter_text(
                    @focus_macro.energy_kcal,
                    @calorie_target
                  )}
                </span>
                <span :if={focus_status == []} class="text-parchment-dim text-xs ml-2">
                  {macro_line(@focus_macro)}
                </span>
              </span>
            <% else %>
              <span class="text-parchment-dim/50 text-sm">{gettext("No meals")}</span>
            <% end %>
          </div>
          <%!-- The day's macros against the nutritionist's targets (C-8). --%>
          <div
            :if={focus_status != []}
            id="focus-macros"
            class="flex flex-wrap justify-end gap-x-3 text-xs [font-variant-numeric:tabular-nums]"
          >
            <.macro_status_line :for={line <- focus_status} line={line} />
          </div>
        </div>
        <div
          :if={@micro_days && (@micro_days[@current_date] || @draft_micro_days[@current_date])}
          id="focus-micros"
          class="mt-2 flex items-center justify-between rounded-xl border border-ink-panel2 bg-ink-panel px-4 py-2"
        >
          <span class="text-xs uppercase tracking-wide text-basil-soft">
            {gettext("Vitamins & minerals")}
          </span>
          <MehungryWeb.NutritionistLive.VitaminsMinerals.summary_button
            date={@current_date}
            id="focus-micros-button"
            day={@micro_days[@current_date] || @draft_micro_days[@current_date]}
            draft?={is_nil(@micro_days[@current_date])}
            class="text-sm"
          />
        </div>
        <div :if={is_nil(@calorie_target) and @target_href} class="mt-1 px-1">
          <.target_note target={nil} href={@target_href} />
        </div>
        <div
          :if={Map.get(@limit_days, @current_date, []) != []}
          id="focus-limits"
          class="mt-2 rounded-xl border border-ink-panel2 bg-ink-panel px-4 py-2 text-xs tabular-nums"
        >
          <p
            :for={line <- Map.get(@limit_days, @current_date, [])}
            class={if(line.over?, do: "text-status-crit font-semibold", else: "text-parchment-dim")}
          >
            <span :if={line.over?} aria-hidden="true">⚠ </span>{line.text}
          </p>
        </div>
      </div>

      <p
        :if={@client_logged?}
        class="hidden md:flex items-center gap-1.5 px-4 pt-2 text-parchment-dim text-xs"
      >
        <span class="inline-flex items-center gap-1 rounded border border-dashed border-parchment-dim/50 px-1.5 py-0.5">
          <.icon name="hero-user" class="w-3 h-3" />{gettext("meal")}
        </span>
        {gettext("= logged by the client, not part of your plan")}
      </p>
      <p
        :if={@client_changed?}
        class="hidden md:flex items-center gap-1.5 px-4 pt-2 text-parchment-dim text-xs"
      >
        <.icon name="hero-pencil-square" class="w-3.5 h-3.5 text-paprika-soft" />
        {gettext("= you planned it, the client changed it since")}
      </p>
      <p class="hidden md:block px-4 pt-2 text-parchment-dim/60 text-xs">
        <%= if @week_past? do %>
          {gettext("This week is over — click a meal to see it; past days can't be changed.")}
        <% else %>
          {gettext("Click a slot to add a meal · click a meal to edit it · past days are read-only")}
        <% end %>
      </p>
    </div>
    """
  end

  # The draft marks of one cell, by item label (7-B).
  defp cell_draft_marks(marks, _day, _type) when marks == %{}, do: %{}

  defp cell_draft_marks(marks, day, type),
    do: for({{^day, ^type, label}, mark} <- marks, into: %{}, do: {label, mark})

  defp draft_mark(marks, key), do: Map.get(marks, key, %{codes: [], low_lactose: false})

  # A meal chip's text: the title (with a person icon when the client logged
  # it) and, below, what is eaten and its kcal.
  attr :item, :map, required: true
  attr :mark, :map, default: nil, doc: "`%{codes, low_lactose}` for this meal (7-B)"

  attr :soft, :boolean,
    default: false,
    doc: "a food the client should avoid, not an allergy (10-C)"

  defp chip_text(assigns) do
    ~H"""
    <span class="flex items-center gap-1">
      <.icon :if={@item.by_client} name="hero-user" class="w-3 h-3 shrink-0 opacity-70" />
      <.icon
        :if={@item[:changed_by_client]}
        name="hero-pencil-square"
        class="w-3 h-3 shrink-0 text-paprika-soft"
      />
      <.icon
        :if={@item[:swapped]}
        name="hero-arrows-right-left"
        class="w-3 h-3 shrink-0 text-paprika-soft"
      />
      <.icon :if={@item[:group_id]} name="hero-link" class="w-3 h-3 shrink-0 opacity-70" />
      <span class="truncate">{@item.title}</span>
    </span>
    <%!-- A planned food the client swapped for an equivalent (D-11). --%>
    <span :if={@item[:swapped]} class="swapped-mark block text-xs text-paprika-soft break-words">
      {gettext("Swapped by the client · was %{food} (%{grams} g)",
        food: @item.swapped.name,
        grams: @item.swapped.grams
      )}
    </span>
    <%!-- Safety text wraps rather than truncate (7-B). --%>
    <MehungryWeb.AllergenMarks.allergen_mark
      :if={@mark}
      item_name={@item.title}
      codes={@mark.codes}
      low_lactose={@mark.low_lactose}
      class="block leading-tight break-words"
    />
    <%!-- A food on the client's avoid list (10-C): a quiet amber tag, not the
         red allergy style. --%>
    <span
      :if={@soft}
      class="soft-avoid-mark self-start rounded px-1 text-[11px] font-medium bg-status-warn/15 text-status-warn"
      title={gettext("On the client's list of foods to avoid")}
    >
      {gettext("to avoid")}
    </span>
    <span
      :if={@item.detail != ""}
      class="block truncate text-xs opacity-75 [font-variant-numeric:tabular-nums]"
    >
      {@item.detail}
    </span>
    """
  end

  # A reopened sent week was not written by the AI (D-5).
  defp draft_chip_title(true), do: gettext("Draft — review and approve it above")
  defp draft_chip_title(_), do: gettext("AI draft — review and approve it above")

  # One grid cell: chips for the meals in this (day, meal-type), plus add
  # affordances. Chip/add route to the parent LiveView (no phx-target). Past-date
  # cells have no add, and their chips open the meal read-only.
  attr :items, :list, required: true
  attr :date_str, :string, required: true
  attr :type_str, :string, required: true
  attr :past, :boolean, required: true
  attr :where, :string, required: true, doc: "slot and day, for screen readers"
  attr :drafts, :list, default: [], doc: "labels of a pending AI draft's items here (5-J)"
  attr :draft_reopened, :boolean, default: false, doc: "the draft is a reopened sent week (D-5)"
  attr :allergen_meals, :map, default: %{}, doc: "`%{meal_id => mark}` (6-A, 7-B)"

  attr :soft_avoid, :map,
    default: %{},
    doc: "`%{meal_id => [item]}` to avoid, not allergies (10-C)"

  attr :draft_marks, :map, default: %{}, doc: "`%{label => mark}` for the drafts here (7-B)"
  attr :carbs, :any, default: nil, doc: "carbohydrate g for the meal, in GDM (10-B)"

  defp cell(assigns) do
    ~H"""
    <div class={[
      "group p-1 min-h-[3.2rem] flex flex-col gap-1 bg-ink",
      @past && "[&>*]:opacity-60"
    ]}>
      <span
        :if={@carbs}
        class="cell-carbs self-end text-[11px] tabular-nums text-parchment-dim"
        title={gettext("Carbohydrate in this meal")}
      >
        {gettext("C %{g} g", g: @carbs)}
      </span>
      <%!-- What the pending AI draft would put here — not on the client's
           calendar until approved (the review above). --%>
      <span
        :for={label <- @drafts}
        class="draft-chip block w-full rounded px-1.5 py-1 text-xs border border-dashed border-paprika/60 bg-paprika/5 text-parchment"
        title={draft_chip_title(@draft_reopened)}
      >
        <span class="sr-only">{gettext("Draft")}:</span>
        <span class="block truncate">{label}</span>
        <MehungryWeb.AllergenMarks.allergen_mark
          item_name={label}
          codes={draft_mark(@draft_marks, label).codes}
          low_lactose={draft_mark(@draft_marks, label).low_lactose}
          class="block leading-tight break-words"
        />
      </span>
      <%= for item <- @items do %>
        <%= if @past do %>
          <%!-- Past meals open read-only (the page shows them, never saves). --%>
          <button
            type="button"
            phx-click="edit_modal"
            phx-value-id={item.meal_id}
            title={item.title}
            aria-label={gettext("View %{title} — %{where}", title: item.label, where: @where)}
            class={[
              "block w-full text-left rounded px-1.5 py-1 text-xs bg-ink-panel2/70 text-parchment-dim hover:text-parchment transition-colors",
              item.by_client && "border border-dashed border-parchment-dim/40"
            ]}
          >
            <.chip_text
              item={item}
              mark={Map.get(@allergen_meals, item.meal_id)}
              soft={soft_avoid?(@soft_avoid, item)}
            />
          </button>
        <% else %>
          <button
            type="button"
            phx-click="edit_modal"
            phx-value-id={item.meal_id}
            title={item.title}
            aria-label={gettext("Edit %{title} — %{where}", title: item.label, where: @where)}
            class={[
              "block w-full text-left rounded px-1.5 py-1 text-xs transition-colors",
              if(item.by_client,
                do:
                  "bg-ink border border-dashed border-parchment-dim/50 text-parchment hover:bg-ink-panel2/60",
                else: "bg-basil/12 border border-basil/30 text-basil-soft hover:bg-basil/20"
              )
            ]}
          >
            <.chip_text
              item={item}
              mark={Map.get(@allergen_meals, item.meal_id)}
              soft={soft_avoid?(@soft_avoid, item)}
            />
          </button>
        <% end %>
      <% end %>
      <%= cond do %>
        <% @past -> %>
        <% @items == [] -> %>
          <button
            type="button"
            phx-click="add_cell"
            phx-value-date={@date_str}
            phx-value-type={@type_str}
            aria-label={gettext("Add a meal — %{where}", where: @where)}
            class="flex-1 min-h-[2.2rem] rounded border border-dashed border-ink-panel2 text-parchment-dim hover:text-paprika-soft hover:border-paprika/40 focus-visible:opacity-100 text-xs transition [@media(hover:hover)]:opacity-0 group-hover:opacity-100"
          >
            + {gettext("add")}
          </button>
        <% true -> %>
          <button
            type="button"
            phx-click="add_cell"
            phx-value-date={@date_str}
            phx-value-type={@type_str}
            aria-label={gettext("Add another meal — %{where}", where: @where)}
            class="self-start rounded px-1.5 text-parchment-dim hover:text-paprika-soft focus-visible:opacity-100 text-sm leading-none transition [@media(hover:hover)]:opacity-0 group-hover:opacity-100"
          >
            +
          </button>
      <% end %>
    </div>
    """
  end

  # A day's totals cell: energy vs the client's target (coloured) + P/C/F.
  attr :macro, :any, required: true
  attr :draft, :any, default: nil, doc: "the pending draft's totals for the day (6-C)"
  attr :draft_reopened, :boolean, default: false, doc: "the draft is a reopened sent week (D-5)"
  attr :target, :any, default: nil
  attr :day, :any, default: nil
  attr :macro_targets, :any, default: nil, doc: "the nutritionist's macro targets (C-8)"

  defp totals(assigns) do
    assigns = assign(assigns, :macro_status, macro_status(assigns.macro, assigns.macro_targets))

    ~H"""
    <div class="bg-ink px-1 py-2 text-center [font-variant-numeric:tabular-nums]">
      <div
        :if={@draft && is_nil(@macro)}
        class="draft-total text-sm font-bold text-paprika"
        title={
          if @draft_reopened,
            do: gettext("The draft's total for this day, once approved"),
            else: gettext("The AI draft's total for this day, once approved")
        }
      >
        <span class="border-b border-dashed border-paprika/60">{@draft.energy_kcal}</span>
        <span class="sr-only">{gettext("Draft")}</span>
      </div>
      <%= if @macro do %>
        <div class={["text-sm font-bold", kcal_class(@macro.energy_kcal, @target)]}>
          {@macro.energy_kcal}<span :if={over?(@macro.energy_kcal, @target)}>▲</span>
        </div>
        <.target_meter :if={@target} kcal={@macro.energy_kcal} target={@target} />
        <%= if @macro_status == [] do %>
          <div class="text-parchment-dim text-xs leading-tight">{macro_line(@macro)}</div>
        <% else %>
          <div id={"macros-#{@day}"} class="flex flex-col text-xs leading-tight">
            <.macro_status_line :for={line <- @macro_status} line={line} />
          </div>
        <% end %>
      <% else %>
        <div :if={is_nil(@draft)} class="text-parchment-dim/40 text-sm">—</div>
      <% end %>
    </div>
    """
  end

  # "27% of target" with a thin bar: how far the day is from the client's
  # target, so an almost empty day no longer reads as "on target".
  attr :kcal, :integer, required: true
  attr :target, :integer, required: true

  defp target_meter(assigns) do
    top = if is_map(assigns.target), do: assigns.target.max, else: assigns.target
    assigns = assign(assigns, pct: round(assigns.kcal / top * 100), top: top)

    ~H"""
    <div class="mx-auto my-1 w-full max-w-[5.5rem]">
      <div
        class="h-1 rounded-full bg-ink-panel2 overflow-hidden"
        role="meter"
        aria-valuemin="0"
        aria-valuemax={@top}
        aria-valuenow={@kcal}
        aria-label={meter_label(@kcal, @target, @pct)}
      >
        <div
          class={["h-full rounded-full", meter_class(@kcal, @target)]}
          style={"width: #{min(@pct, 100)}%"}
        >
        </div>
      </div>
      <div class={["mt-0.5 text-xs leading-tight", kcal_class(@kcal, @target)]}>
        {meter_text(@kcal, @target)}
      </div>
    </div>
    """
  end

  # Under "Totals": the daily target the totals are coloured against, or — when
  # the client has none — a link to set one on the client file.
  attr :target, :any, default: nil
  attr :href, :string, default: nil

  defp target_note(assigns) do
    ~H"""
    <%= cond do %>
      <% @target -> %>
        <span
          id="plan-calorie-target"
          class="text-xs text-parchment-dim [font-variant-numeric:tabular-nums]"
        >
          <%= if is_map(@target) do %>
            {gettext("Range %{min}–%{max} kcal", min: @target.min, max: @target.max)}
          <% else %>
            {gettext("Target %{kcal} kcal", kcal: @target)}
          <% end %>
        </span>
      <% @href -> %>
        <.link
          navigate={@href}
          class="text-xs leading-tight text-paprika-soft hover:text-paprika underline underline-offset-2"
        >
          {gettext("Set a calorie target")}
        </.link>
      <% true -> %>
    <% end %>
    """
  end

  # "P 11 · C 28 · F 7" — grams, rounded; the same on the grid and on phones.
  defp macro_line(m),
    do:
      gettext("P %{p} · C %{c} · F %{f}",
        p: round(m.protein_g),
        c: round(m.carbs_g),
        f: round(m.fat_g)
      )

  # A day's macros against the nutritionist's targets (C-8); `[]` without a day
  # or without targets in grams — the plain line is shown then.
  defp macro_status(nil, _targets), do: []

  defp macro_status(macro, targets),
    do: Mehungry.Professionals.MacroTargets.status(macro, targets)

  # "P 82 / 113": on target reads green, above is marked ▲, below stays dim.
  # Never the critical colour — that belongs to the Daily limits row.
  attr :line, :map, required: true

  defp macro_status_line(assigns) do
    assigns = assign(assigns, :sentence, macro_sentence(assigns.line))

    ~H"""
    <span class={macro_state_class(@line.state)} title={@sentence}>
      <span aria-hidden="true">
        {macro_figure(@line)}<span :if={@line.state == :over}>▲</span>
      </span>
      <span class="sr-only">{@sentence}</span>
    </span>
    """
  end

  defp macro_state_class(:ok), do: "text-basil"
  defp macro_state_class(:over), do: "text-paprika-soft"
  defp macro_state_class(_under), do: "text-parchment-dim"

  defp macro_figure(%{key: :protein, amount_g: g, target_g: t}),
    do: gettext("P %{g} / %{target}", g: g, target: t)

  defp macro_figure(%{key: :carbs, amount_g: g, target_g: t}),
    do: gettext("C %{g} / %{target}", g: g, target: t)

  defp macro_figure(%{key: :fat, amount_g: g, target_g: t}),
    do: gettext("F %{g} / %{target}", g: g, target: t)

  defp macro_sentence(%{key: key, amount_g: g, target_g: t, state: state}) do
    name =
      case key do
        :protein -> gettext("Protein")
        :carbs -> gettext("Carbs")
        :fat -> gettext("Fat")
      end

    case state do
      :over ->
        gettext("%{name} %{g} g of %{target} g target, above target", name: name, g: g, target: t)

      :under ->
        gettext("%{name} %{g} g of %{target} g target, below target", name: name, g: g, target: t)

      _ok ->
        gettext("%{name} %{g} g of %{target} g target", name: name, g: g, target: t)
    end
  end

  ## ------------------------------------ Event handlers ------------------------

  @impl true
  # Mobile day picker: focus a specific day within the viewed week (hands the date
  # to the parent, which reloads that week's meals and re-renders).
  def handle_event("focus-day", %{"date" => date}, socket) do
    send(self(), {:particular_date, %{"date" => date}})
    {:noreply, socket}
  end

  ## ------------------------------------ Aggregation ---------------------------

  defp soft_avoid?(soft, item), do: item.title in Map.get(soft || %{}, item.meal_id, [])

  defp cell_carbs(meals, days, rows) do
    for day <- days, type <- rows, into: %{} do
      ms =
        Enum.filter(meals, fn m ->
          NaiveDateTime.to_date(m.start_dt) == day and
            normalize_type(Map.get(m, :meal_type)) == type
        end)

      carbs =
        case ms do
          [] -> nil
          _ -> Nu.macro_summary(Nu.summarize_meals_nutrients(ms)).carbs_g
        end

      {{day, type}, if(is_number(carbs) and carbs > 0, do: round(carbs))}
    end
  end

  defp group_cells(meals, days, rows, client_id) do
    for day <- days, type <- rows, into: %{} do
      items =
        meals
        |> Enum.filter(fn m ->
          NaiveDateTime.to_date(m.start_dt) == day and
            normalize_type(Map.get(m, :meal_type)) == type
        end)
        |> Enum.flat_map(&meal_chips(&1, client_id))

      {{day, type}, items}
    end
  end

  # One chip per item on the meal, with what is eaten ("½ portion", "30 g") and
  # its kcal. The kcal runs the item alone through the day totals' own
  # summariser, so a day's chips add up to its total.
  defp meal_chips(meal, client_id) do
    # The client put it on their own calendar (not prescribed). Unknown
    # authorship (older meals) is not marked.
    by_client = not is_nil(client_id) and Map.get(meal, :added_by_id) == client_id
    # A planned meal the client has since changed (8-D).
    changed = not by_client and not is_nil(Map.get(meal, :client_changed_at))

    only = fn kind, item ->
      %{meal | recipe_user_meals: [], ingredient_user_meals: [], free_food_user_meals: []}
      |> Map.put(kind, [item])
    end

    Enum.map(meal.recipe_user_meals, fn r ->
      chip(meal, r.title, recipe_amount(r), only.(:recipe_user_meals, r), by_client, changed)
    end) ++
      Enum.map(meal.ingredient_user_meals, fn i ->
        chip(
          meal,
          i.title,
          ingredient_amount(i),
          only.(:ingredient_user_meals, i),
          by_client,
          changed,
          swapped(i)
        )
      end) ++
      Enum.map(Map.get(meal, :free_food_user_meals, []), fn f ->
        chip(
          meal,
          f.title,
          grams_amount(f.grams),
          only.(:free_food_user_meals, f),
          by_client,
          changed
        )
      end)
  end

  # What the nutritionist planned for a food the client swapped for an
  # equivalent (D-11): `%{name, grams}` in the page's language, or nil.
  defp swapped(%{swapped_from: %{} = from}) do
    %{
      name:
        Mehungry.Professionals.ClientSwaps.snapshot_name(
          from,
          Gettext.get_locale(MehungryWeb.Gettext)
        ),
      grams: from["grams"] && MehungryWeb.NumFmt.num(round(from["grams"]))
    }
  end

  defp swapped(_item), do: nil

  defp chip(meal, title, amount, alone, by_client, changed, swapped \\ nil) do
    kcal =
      case Nu.macro_summary(Nu.summarize_meals_nutrients([alone])) do
        %{energy_kcal: k} when is_number(k) and k > 0 -> round(k)
        _ -> nil
      end

    detail =
      [amount, kcal && gettext("%{kcal} kcal", kcal: kcal)]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" · ")

    # Screen readers get the amount too (the chip's aria-label replaces its text).
    label = if detail == "", do: title, else: "#{title} (#{detail})"
    label = if by_client, do: gettext("%{meal}, logged by the client", meal: label), else: label
    label = if changed, do: gettext("%{meal}, changed by the client", meal: label), else: label

    label =
      if swapped,
        do:
          gettext("%{meal}, swapped by the client from %{food}", meal: label, food: swapped.name),
        else: label

    group_id = Map.get(meal, :meal_group_id)
    label = if group_id, do: gettext("%{meal}, part of a group", meal: label), else: label

    %{
      meal_id: meal.id,
      title: title,
      detail: detail,
      label: label,
      by_client: by_client,
      changed_by_client: changed,
      swapped: swapped,
      group_id: group_id
    }
  end

  defp recipe_amount(%{leftover: true}), do: gettext("leftovers")

  defp recipe_amount(%{consume_portions: n}) when is_number(n) and n > 0,
    do:
      ngettext("%{n} portion", "%{n} portions", if(n == 1, do: 1, else: 2),
        n: MehungryWeb.NumFmt.num(Mehungry.History.RecipeUserMeal.normalize_portions(n))
      )

  defp recipe_amount(_), do: nil

  defp ingredient_amount(%{portions: q, measurement_unit: unit}) when is_number(q),
    do:
      String.trim(
        "#{MehungryWeb.NumFmt.num(Mehungry.History.RecipeUserMeal.normalize_portions(q))} #{unit}"
      )

  defp ingredient_amount(_), do: nil

  defp grams_amount(g) when is_number(g), do: "#{round(g)} g"
  defp grams_amount(_), do: nil

  # The week's groups per meal slot that still have a day to change: %{type =>
  # [%{id, title, days: "Mon, Wed, Fri"}]} — listed on the meal-row label.
  defp groups_by_type(meals, lang) do
    today = Date.utc_today()

    meals
    |> Enum.filter(&Map.get(&1, :meal_group_id))
    |> Enum.group_by(& &1.meal_group_id)
    |> Enum.map(fn {id, ms} ->
      ms = Enum.sort_by(ms, & &1.start_dt, NaiveDateTime)
      dates = Enum.map(ms, &NaiveDateTime.to_date(&1.start_dt))

      %{
        id: id,
        type: normalize_type(hd(ms).meal_type),
        open?: Enum.any?(dates, &(Date.compare(&1, today) != :lt)),
        title: group_title(ms),
        days: Enum.map_join(dates, ", ", &day_name_short(&1, lang))
      }
    end)
    |> Enum.filter(& &1.open?)
    |> Enum.sort_by(& &1.title)
    |> Enum.group_by(& &1.type)
  end

  defp group_title(meals) do
    meal =
      Enum.find(meals, &(not past?(NaiveDateTime.to_date(&1.start_dt), Date.utc_today()))) ||
        hd(meals)

    (Enum.map(meal.recipe_user_meals, & &1.title) ++
       Enum.map(meal.ingredient_user_meals, & &1.title) ++
       Enum.map(Map.get(meal, :free_food_user_meals, []), & &1.title))
    |> Enum.join(" + ")
  end

  defp day_macro(meals, day) do
    case Enum.filter(meals, fn m -> NaiveDateTime.to_date(m.start_dt) == day end) do
      [] -> nil
      ms -> Nu.macro_summary(Nu.summarize_meals_nutrients(ms))
    end
  end

  ## ------------------------------------ Helpers -------------------------------

  defp normalize_type(t) when is_binary(t) do
    if MealType.valid?(t) and t != "", do: t, else: nil
  end

  defp normalize_type(_), do: nil

  # The same words as the meal dialog and the client's own calendar
  # (no type → "Unsorted").
  defp meal_type_label(type, lang), do: MehungryWeb.MealTypeLabels.label(type, lang)

  defp past?(day, today), do: Date.compare(day, today) == :lt

  # "Lunch, Tuesday, December 8" — the slot a control belongs to, for its label.
  defp slot_and_day(type, day, lang),
    do: "#{meal_type_label(type, lang)}, #{MehungryWeb.DateFmt.strftime(day, "%A, %B %-d")}"

  # Over target (5% grace) reads paprika, on target (90–105%) basil, under it
  # neutral — an under-planned day is not "good". No target → neutral.
  defp kcal_class(_kcal, nil), do: "text-parchment"
  defp kcal_class(kcal, %{max: max}) when kcal > max, do: "text-paprika-soft"
  defp kcal_class(kcal, %{min: min}) when kcal >= min, do: "text-basil"
  defp kcal_class(_kcal, %{}), do: "text-parchment"
  defp kcal_class(kcal, target) when kcal > target * 1.05, do: "text-paprika-soft"
  defp kcal_class(kcal, target) when kcal >= target * 0.9, do: "text-basil"
  defp kcal_class(_kcal, _target), do: "text-parchment"

  defp meter_class(kcal, %{max: max}) when kcal > max, do: "bg-paprika"
  defp meter_class(kcal, %{min: min}) when kcal >= min, do: "bg-basil"
  defp meter_class(_kcal, %{}), do: "bg-parchment-dim"
  defp meter_class(kcal, target) when kcal > target * 1.05, do: "bg-paprika"
  defp meter_class(kcal, target) when kcal >= target * 0.9, do: "bg-basil"
  defp meter_class(_kcal, _target), do: "bg-parchment-dim"

  defp over?(_kcal, nil), do: false
  defp over?(kcal, %{max: max}), do: kcal > max
  defp over?(kcal, target), do: kcal > target * 1.05

  defp target_text(%{min: min, max: max}), do: "#{min}–#{max}"
  defp target_text(target), do: target

  # Against a range (8-H): in it, or how far under / over; against a single
  # target, the percentage.
  defp meter_text(kcal, %{min: min, max: max}) do
    cond do
      kcal > max -> gettext("%{kcal} kcal over", kcal: kcal - max)
      kcal < min -> gettext("%{kcal} kcal under", kcal: min - kcal)
      true -> gettext("in range")
    end
  end

  defp meter_text(kcal, target), do: gettext("%{pct}% of target", pct: round(kcal / target * 100))

  defp meter_label(kcal, %{min: min, max: max} = band, _pct),
    do:
      gettext("%{kcal} kcal, range %{min}–%{max}: %{status}",
        kcal: kcal,
        min: min,
        max: max,
        status: meter_text(kcal, band)
      )

  defp meter_label(_kcal, target, pct),
    do: gettext("%{pct}% of the %{target} kcal target", pct: pct, target: target)

  defp parse_date(s) do
    case Date.from_iso8601(s) do
      {:ok, d} -> d
      _ -> Date.utc_today()
    end
  end

  defp day_name_short(%Date{} = date, lang), do: Locale.day_name(date, lang) |> String.slice(0, 3)
end
