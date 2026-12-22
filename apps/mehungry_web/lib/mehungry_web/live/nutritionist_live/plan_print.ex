defmodule MehungryWeb.NutritionistLive.PlanPrint do
  @moduledoc """
  The printable meal plan (worklist Phase 4): a client's week — each day's
  meals in calendar order with portions, and the day's energy and macros —
  under the practice letterhead, ready to "Print / Save as PDF". The language
  is chosen on the page (`?lang=el|en`, default the nutritionist's own), so a
  Greek plan can be printed from an English workspace. Data comes from
  `History.week_plan/3` (the calendar's own view-model and nutrient pipeline).
  Print styles: `#printable` in `assets/css/app.css`, shared with the record.

  Two viewers (8-E): the nutritionist (`:show`, `/nutritionist/clients/:id/plan/print`,
  with the workspace controls) and the client (`:client`, `/my-nutritionist/plan`,
  the hub's "Download PDF"): their own week under their nutritionist's
  letterhead, in the language of the page, without the workspace's controls.
  """
  use MehungryWeb, :live_view

  alias Mehungry.{Accounts, History, Professionals}
  alias MehungryWeb.NutritionistLive.PracticeLetterhead

  @langs ~w(el en)

  @impl true
  def mount(_params, _session, %{assigns: %{live_action: :client}} = socket) do
    client = socket.assigns.current_user

    case Professionals.get_assignment_for_client(client.id) do
      %{professional_id: professional_id} = assignment ->
        {:ok,
         socket
         |> assign_people(professional_id, client)
         |> assign(:viewer, :client)
         |> assign(:professional_name, MehungryWeb.ProfessionalName.of(assignment.professional))}

      nil ->
        {:ok,
         socket
         |> put_flash(:error, gettext("You don't have a nutritionist yet."))
         |> push_navigate(to: ~p"/my-nutritionist")}
    end
  end

  def mount(%{"id" => id}, _session, socket) do
    professional_id = socket.assigns.current_user.id
    client_id = parse_id(id)

    if client_id && Professionals.get_assignment(professional_id, client_id) do
      # The file's access log (D-8); once per clock hour. The client's own
      # page (the clause above) is not an access to the nutritionist's file.
      Professionals.log_client_access(professional_id, client_id, "opened_plan_print")

      {:ok,
       socket
       |> assign_people(professional_id, Accounts.get_user!(client_id))
       |> assign(:viewer, :professional)
       |> assign(:professional_name, MehungryWeb.ProfessionalName.of(socket.assigns.current_user))}
    else
      {:ok,
       socket
       |> put_flash(:error, gettext("Client not found."))
       |> push_navigate(to: ~p"/nutritionist/clients")}
    end
  end

  defp assign_people(socket, professional_id, client) do
    socket
    |> assign(:professional_id, professional_id)
    |> assign(:client_id, client.id)
    |> assign(:client, client)
    |> assign(:record, Professionals.get_client_record_by_user(professional_id, client.id))
    # One calorie expression, the range, as on the Plan (8-H).
    |> assign(:calorie_band, Professionals.client_calorie_band(professional_id, client.id))
    |> assign(:profile, Professionals.get_professional_profile(professional_id))
    |> assign(:workspace_locale, Gettext.get_locale(MehungryWeb.Gettext))
  end

  # "Remove them and print" (9-D): the blocked items leave the client's meals,
  # then the page reloads its week, ready to print.
  @impl true
  def handle_event("remove_blocked", _params, %{assigns: %{viewer: :professional}} = socket) do
    removed =
      Mehungry.Professionals.CalendarAllergens.remove_items(
        socket.assigns.client_id,
        socket.assigns.blocked
      )

    {:noreply,
     socket
     |> put_flash(
       :info,
       ngettext(
         "Removed 1 item. The plan can be printed.",
         "Removed %{count} items. The plan can be printed.",
         removed
       )
     )
     |> push_patch(to: plan_path(socket.assigns, socket.assigns.week, socket.assigns.lang))}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    # The client reads it in the page's language; the nutritionist picks one.
    lang =
      if socket.assigns.viewer == :professional and params["lang"] in @langs,
        do: params["lang"],
        else: socket.assigns.workspace_locale

    # The page is printed in the chosen language: this LiveView process only.
    Gettext.put_locale(MehungryWeb.Gettext, lang)
    monday = week_param(params["week"])

    # The nutritionist sees only the meals they planned and the client never
    # changed until the client gives health-data consent; the client sees all.
    scope =
      if socket.assigns.viewer == :professional,
        do:
          Professionals.client_calendar_scope(
            socket.assigns.professional_id,
            socket.assigns.client_id
          ).opts,
        else: []

    # Foods with no name in the printed language are sent for translation (5-C).
    if connected?(socket),
      do: History.request_week_translations(socket.assigns.client_id, monday, lang)

    # The client opening their week counts as having seen it (5-J).
    if connected?(socket) and socket.assigns.viewer == :client,
      do:
        Professionals.PlanDrafts.mark_seen(socket.assigns.client_id, monday, Date.add(monday, 6))

    {:noreply,
     socket
     |> assign(:lang, lang)
     |> assign(:week, monday)
     |> assign(:calendar_scope, scope)
     # "Print only the exchanges" (10-B), for a week with hardly any meals.
     |> assign(
       :exchanges_only,
       socket.assigns.viewer == :professional and params["exchanges_only"] == "1"
     )
     |> assign(
       :days,
       History.week_plan(socket.assigns.client_id, monday, lang, [workspace: true] ++ scope)
     )
     |> assign_pregnancy()
     |> assign_gdm()
     |> assign_allergies(lang)
     |> assign_exchanges(lang)
     |> assign(
       :limit_days,
       MehungryWeb.NutrientLimitLines.week(
         socket.assigns.client_id,
         monday,
         (socket.assigns.record && socket.assigns.record.nutrient_limits) || %{},
         MehungryWeb.NutrientLimitLines.weight(
           socket.assigns.record &&
             Professionals.get_current_intake(socket.assigns.record.id)
         ),
         scope
       )
     )
     |> assign(:today, MehungryWeb.LocalTime.today(socket.assigns[:tz]))
     |> assign(:page_title, page_title(socket.assigns))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="printable" class="max-w-4xl mx-auto">
      <div class="no-print mb-4 flex flex-wrap items-center justify-between gap-3">
        <.link
          :if={@viewer == :client}
          navigate={~p"/my-nutritionist"}
          class="text-sm text-paprika hover:text-paprika-soft"
        >
          ← {gettext("Your nutritionist")}
        </.link>
        <MehungryWeb.NutritionistNav.breadcrumbs
          :if={@viewer == :professional}
          items={[
            {gettext("Clients"), ~p"/nutritionist/clients"},
            {client_name(assigns), ~p"/nutritionist/clients/#{@client_id}"},
            {gettext("Plan"), ~p"/nutritionist/clients/#{@client_id}/plan"},
            {gettext("Print"), nil}
          ]}
        />
        <div class="flex flex-wrap items-center gap-2">
          <.link
            patch={plan_path(assigns, Date.add(@week, -7), @lang)}
            class="rounded-lg p-1.5 text-parchment-dim hover:bg-ink-panel2 hover:text-parchment"
            aria-label={gettext("Previous week")}
          >
            <.icon name="hero-chevron-left" class="w-4 h-4" />
          </.link>
          <.link
            patch={plan_path(assigns, Date.add(@week, 7), @lang)}
            class="rounded-lg p-1.5 text-parchment-dim hover:bg-ink-panel2 hover:text-parchment"
            aria-label={gettext("Next week")}
          >
            <.icon name="hero-chevron-right" class="w-4 h-4" />
          </.link>
          <div
            :if={@viewer == :professional}
            id="plan-language"
            class="flex items-center gap-1 rounded-lg border border-line p-0.5"
          >
            <%!-- navigate, not patch: a patch re-renders only what changed, so
                 the day names, meal labels and headings (gettext over
                 unchanged assigns) kept the old language. --%>
            <.link
              :for={{code, label} <- [{"el", "Ελληνικά"}, {"en", "English"}]}
              navigate={plan_path(assigns, @week, code)}
              lang={code}
              aria-current={@lang == code && "true"}
              class={[
                "rounded-md px-2 py-1 text-xs font-medium",
                if(@lang == code,
                  do: "bg-ink-panel2 text-parchment",
                  else: "text-parchment-dim hover:text-parchment"
                )
              ]}
            >
              {label}
            </.link>
          </div>
          <.action size={:sm} onclick="window.print()" disabled={@blocked != []}>
            <.icon name="hero-printer" class="w-4 h-4" /> {gettext("Print / Save as PDF")}
          </.action>
        </div>
      </div>

      <header class="record-letterhead flex flex-wrap items-start justify-between gap-4 pb-4 mb-6 border-b border-ink-panel2">
        <PracticeLetterhead.practice profile={@profile} fallback_name={@professional_name} />
        <div class="text-sm sm:text-right">
          <p class="text-parchment-dim text-xs uppercase tracking-wide">{gettext("Meal plan")}</p>
          <h1 :if={client_name(assigns)} class="text-2xl font-display font-bold text-parchment">
            {client_name(assigns)}
          </h1>
          <p class="text-parchment">
            {gettext("Week %{from} – %{to}",
              from: MehungryWeb.DateFmt.strftime(@week, "%d/%m/%Y"),
              to: MehungryWeb.DateFmt.strftime(Date.add(@week, 6), "%d/%m/%Y")
            )}
          </p>
          <p class="text-parchment-dim text-xs mt-1">
            {gettext("Printed on %{date}", date: MehungryWeb.DateFmt.strftime(@today, "%d/%m/%Y"))}
          </p>
        </div>
      </header>

      <%!-- A week holding a food the client must avoid or is allergic to is not
           printed for them (9-D): the items are listed with a way to remove
           them, and the sheet itself won't print until they're gone. --%>
      <div
        :if={@blocked != []}
        id="plan-print-blocked"
        role="alert"
        class="no-print mb-5 rounded-lg border border-status-crit/50 bg-status-crit/10 px-3 py-2 text-sm text-parchment"
      >
        <p class="font-semibold">
          {gettext("This week holds foods the client must avoid or is allergic to:")}
        </p>
        <ul class="mt-1 list-disc pl-5">
          <li :for={b <- @blocked}>
            {MehungryWeb.DateFmt.strftime(b.date, "%a %-d %b")} · {b.item}
          </li>
        </ul>
        <p class="mt-1 text-parchment-dim">
          {gettext("It can't be printed for the client with them.")}
        </p>
        <.action
          id="plan-print-remove"
          size={:sm}
          class="mt-2"
          phx-click="remove_blocked"
          data-confirm={gettext("Remove these items from the client's meals?")}
        >
          {gettext("Remove them and print")}
        </.action>
      </div>
      <p :if={@blocked != []} class="hidden print:block text-parchment">
        {gettext("This plan holds foods the client must avoid. Remove them before printing.")}
      </p>
      <%!-- An almost-empty week is said before printing (10-B), as Send does:
           print it anyway, or print only the exchanges. --%>
      <p
        :if={@viewer == :professional and not @exchanges_only and empty_days(@days) >= 4}
        id="plan-print-empty"
        class="no-print mb-5 rounded-lg border border-status-warn/60 bg-status-warn/10 px-3 py-2 text-sm text-parchment"
      >
        {ngettext("1 day has no meals.", "%{count} days have no meals.", empty_days(@days))}
        <.link
          :if={@exchange_plan != %{}}
          id="plan-print-exchanges-only"
          patch={plan_path(assigns, @week, @lang) <> "&exchanges_only=1"}
          class="ml-1 text-paprika underline"
        >
          {gettext("Print only the exchanges")}
        </.link>
      </p>
      <p
        :if={@exchanges_only}
        class="no-print mb-5 text-sm text-parchment-dim"
      >
        {gettext("Only the exchanges are printed.")}
        <.link patch={plan_path(assigns, @week, @lang)} class="ml-1 text-paprika underline">
          {gettext("Show the meals")}
        </.link>
      </p>

      <p
        :if={@viewer == :professional and @soft_avoid != []}
        id="plan-print-soft"
        class="no-print mb-5 rounded-lg border border-status-warn/60 bg-status-warn/10 px-3 py-2 text-sm text-parchment"
      >
        {gettext("On the client's list of foods to avoid:")}
        {Enum.map_join(@soft_avoid, ", ", fn h ->
          MehungryWeb.DateFmt.strftime(h.date, "%a %-d %b") <> " · " <> h.item
        end)}
      </p>

      <%!-- Days outside the client's limits, said before printing, on screen
           only (10-A): the lines themselves never print. --%>
      <p
        :if={@viewer == :professional and days_over(@limit_days) > 0}
        id="plan-print-limits"
        class="no-print mb-5 rounded-lg border border-status-warn/60 bg-status-warn/10 px-3 py-2 text-sm text-parchment"
      >
        {ngettext(
          "1 day outside the limits — check it before printing.",
          "%{count} days outside the limits — check them before printing.",
          days_over(@limit_days)
        )}
      </p>
      <div class={@blocked != [] && "print:hidden"}>
        <%!-- Allergies (5-B): the client's allergens and intolerances, on every printout. --%>
        <p
          :if={@allergies != []}
          id="plan-allergies"
          class="mb-5 rounded-lg border border-paprika/60 bg-paprika/10 px-3 py-2 text-sm text-parchment"
        >
          <b class="text-paprika">{gettext("Allergies and intolerances:")}</b>
          {Enum.join(@allergies, " · ")}
        </p>
        <p
          :if={@viewer == :professional and @allergy_suggestions != []}
          id="plan-allergy-suggestions"
          class="no-print mb-5 rounded-lg border border-status-warn/60 px-3 py-2 text-sm text-parchment"
        >
          {gettext("Not printed until you confirm them on the client file:")}
          <b>{Enum.join(@allergy_suggestions, " · ")}</b>
          <.link
            navigate={"/nutritionist/clients/#{@client_id}#recorded-allergies"}
            class="ml-1 text-paprika underline"
          >
            {gettext("Review")}
          </.link>
        </p>

        <p
          :if={Enum.all?(@days, &(&1.slots == [])) and @exchange_plan == %{}}
          class="text-parchment-dim text-sm"
        >
          {gettext("Nothing is planned for this week yet.")}
        </p>

        <section
          :for={day <- @days}
          :if={day.slots != [] and not @exchanges_only}
          id={"plan-day-#{day.date}"}
          class="mb-5 rounded-xl border border-ink-panel2 bg-ink-panel p-4"
        >
          <div class="flex flex-wrap items-baseline justify-between gap-2 border-b border-ink-panel2 pb-2 mb-2">
            <h2 class="text-base font-semibold text-parchment">
              {MehungryWeb.DateFmt.strftime(day.date, "%A %-d %B")}
            </h2>
            <p :if={day.totals} class="text-xs text-parchment-dim tabular-nums">
              {day_totals(day.totals)}
            </p>
          </div>
          <%!-- The day against the client's nutrient limits (8-G): for the
               nutritionist, on screen only — never on the paper the client
               takes home ("at least 175 g carbohydrate" read as "your plan is
               wrong", 10-A). --%>
          <p
            :if={@viewer == :professional and Map.get(@limit_days, day.date, []) != []}
            id={"plan-limits-#{day.date}"}
            class="no-print print:hidden mb-2 flex flex-wrap gap-x-3 text-xs tabular-nums"
          >
            <span
              :for={line <- Map.get(@limit_days, day.date, [])}
              class={if(line.over?, do: "text-status-crit font-semibold", else: "text-parchment-dim")}
            >
              <span :if={line.over?} aria-hidden="true">⚠ </span>{line.text}
            </span>
          </p>
          <table class="w-full text-sm">
            <tbody class="divide-y divide-ink-panel2">
              <tr :for={slot <- day.slots} class="align-top">
                <th scope="row" class="w-36 py-2 pr-3 text-left font-medium text-parchment-dim">
                  {meal_label(slot.meal_type)}
                  <%!-- Carbohydrate per meal in gestational diabetes (10-B). --%>
                  <span
                    :if={(@gdm? and slot[:totals]) && slot.totals[:carbs_g]}
                    class="block text-xs font-normal tabular-nums"
                  >
                    {gettext("C %{g} g", g: round(slot.totals.carbs_g))}
                  </span>
                </th>
                <td class="py-2 text-parchment">
                  <ul class="space-y-0.5">
                    <li :for={item <- slot.items}>
                      {item_text(item)}
                      <%!-- The marks are for the nutritionist, on screen: the
                         client's copy carries none (9-D), and neither does the
                         paper the nutritionist prints, which is the client's copy
                         when they have no login (10-A). --%>
                      <MehungryWeb.AllergenMarks.allergen_mark
                        :if={@viewer == :professional}
                        item_name={item.title}
                        codes={item_mark(@item_marks, item).codes}
                        low_lactose={item_mark(@item_marks, item).low_lactose}
                        class="no-print print:hidden ml-1 text-xs"
                      />
                    </li>
                  </ul>
                </td>
              </tr>
            </tbody>
          </table>
        </section>

        <%!-- Daily exchanges and their food lists (Phase 4), when the client has a plan. --%>
        <section :if={@exchange_plan != %{}} id="plan-exchanges" class="mb-5">
          <h2 class="text-base font-semibold text-parchment mb-2">{gettext("Daily exchanges")}</h2>
          <%!-- Groups not given to meals (10-B): the per-meal columns are left
               off the paper, and the nutritionist is told on screen. --%>
          <p
            :if={@viewer == :professional and @exchange_gaps != []}
            id="print-exchange-gaps"
            class="no-print mb-2 rounded-lg border border-status-warn/60 bg-status-warn/10 px-3 py-2 text-sm text-parchment"
          >
            {ngettext(
              "1 group isn't split into meals (%{groups}): the sheet shows the daily counts only.",
              "%{count} groups aren't split into meals (%{groups}): the sheet shows the daily counts only.",
              length(@exchange_gaps),
              groups: Enum.map_join(@exchange_gaps, ", ", &MehungryWeb.ExchangeLabels.group_label/1)
            )}
          </p>
          <table class="w-full text-sm mb-4">
            <thead class="bg-ink-panel2 text-left text-xs font-semibold text-parchment-dim">
              <tr>
                <th scope="col" class="px-3 py-2">{gettext("Group")}</th>
                <%!-- Per meal when the nutritionist split the day (5-G). --%>
                <th
                  :for={meal <- @exchange_meal_keys}
                  scope="col"
                  class="px-2 py-2 text-center"
                >
                  {MehungryWeb.MealTypeLabels.label(meal, @lang)}
                </th>
                <th scope="col" class="px-3 py-2 text-right">{gettext("Exchanges a day")}</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-ink-panel2">
              <tr :for={{key, n} <- @exchange_rows}>
                <td class="px-3 py-1.5 text-parchment">
                  {MehungryWeb.ExchangeLabels.group_label(key)}
                </td>
                <td
                  :for={meal <- @exchange_meal_keys}
                  class="px-2 py-1.5 text-center tabular-nums text-parchment"
                >
                  {meal_count(@exchange_meals, meal, key)}
                </td>
                <td class="px-3 py-1.5 text-right tabular-nums text-parchment">{count_text(n)}</td>
              </tr>
            </tbody>
          </table>
          <%!-- What the counts add up to (10-B), the same figure the client's
               hub shows — never the plan range, which their grams didn't make. --%>
          <p id="print-exchange-energy" class="text-xs text-parchment-dim tabular-nums mb-1">
            {gettext("About %{kcal} kcal a day · C %{c} g · P %{p} g · F %{f} g",
              kcal: round(@exchange_totals.kcal),
              c: round(@exchange_totals.carbs),
              p: round(@exchange_totals.protein),
              f: round(@exchange_totals.fat)
            )}
          </p>
          <p
            :if={@viewer == :professional and @calorie_band}
            id="print-exchange-range"
            class="no-print text-xs text-parchment-dim tabular-nums mb-4"
          >
            {gettext("Plan range %{min}–%{max} kcal (on screen only).",
              min: @calorie_band.min,
              max: @calorie_band.max
            )}
          </p>

          <div class="grid gap-4 sm:grid-cols-2">
            <div :for={list <- @exchange_lists} class="break-inside-avoid">
              <h3 class="text-sm font-semibold text-parchment mb-1">
                {gettext("1 exchange of %{group} =",
                  group: MehungryWeb.ExchangeLabels.group_label(list.group)
                )}
              </h3>
              <ul class="text-sm text-parchment space-y-0.5">
                <li :for={food <- list.foods}>
                  {food.name} — {portion_text(food)}
                </li>
              </ul>
            </div>
          </div>
          <div
            :if={household_lines(@exchange_lists) != []}
            id="exchange-household-note"
            class="mt-3 text-xs text-parchment-dim"
          >
            <p>{MehungryWeb.ExchangeLabels.household_intro()}</p>
            <ul class="mt-0.5 list-disc pl-4">
              <li :for={line <- household_lines(@exchange_lists)}>{line}</li>
            </ul>
          </div>
          <p
            :if={@exchange_left_out != []}
            id="exchange-allergy-note"
            class="mt-3 text-xs text-parchment-dim"
          >
            {ngettext(
              "%{count} food left out of these lists for the client's allergies: %{foods}.",
              "%{count} foods left out of these lists for the client's allergies: %{foods}.",
              length(@exchange_left_out),
              foods: Enum.join(@exchange_left_out, ", ")
            )}
          </p>
          <p
            :if={@exchange_pregnancy_out != []}
            id="exchange-pregnancy-note"
            class="mt-1 text-xs text-parchment-dim"
          >
            {gettext("Left out in pregnancy (food safety): %{foods}.",
              foods: Enum.join(@exchange_pregnancy_out, ", ")
            )}
          </p>
        </section>
        <%!-- Pregnancy (10-A): what to avoid, on every copy. --%>
        <MehungryWeb.PregnancyFoodSafety.block :if={@pregnant?} locale={@lang} class="mt-5" />
      </div>
    </div>
    """
  end

  # 6-A: the printed allergy lines are the nutritionist's record only — each
  # recorded allergen with what their note says about it, then the rest of the
  # note. Suggestions are listed on screen (not printed) until confirmed. The
  # exchange lists are checked against everything the drafts enforce.
  defp assign_allergies(socket, lang) do
    allergies =
      Mehungry.Professionals.ClientMealContext.enforced_allergies(
        socket.assigns.professional_id,
        socket.assigns.client_id
      )

    labeler = fn
      :allergen, code ->
        Mehungry.Food.Allergens.label(code, lang)

      :intolerance, code ->
        gettext("%{name} intolerance", name: Mehungry.Food.Allergens.label(code, lang))
    end

    suggestions =
      for s <- allergies.suggestions do
        case s do
          %{kind: :entry, text: text} -> text
          %{kind: kind, code: code} -> labeler.(kind, code)
        end
      end

    # Each printed item that holds an allergy names it; a low-lactose food a
    # lactose-intolerant client eats on purpose says so (7-B).
    item_marks =
      allergies
      |> Mehungry.Professionals.CalendarAllergens.marks_for(
        socket.assigns.client_id,
        socket.assigns.week,
        Date.add(socket.assigns.week, 6),
        [locale: lang] ++ socket.assigns.calendar_scope
      )
      |> Map.new(&{{&1.meal_id, &1.ref}, &1})

    blocked =
      if socket.assigns.viewer == :professional,
        do:
          item_marks
          |> Map.values()
          |> Mehungry.Professionals.CalendarAllergens.blocking()
          |> Enum.sort_by(&Date.to_iso8601(&1.date)),
        else: []

    # Foods the client should avoid — not allergies (10-C): said on screen
    # before printing, never printed.
    soft =
      with :professional <- socket.assigns.viewer,
           %{id: record_id} <- socket.assigns[:record],
           %{} = check <- Mehungry.Professionals.ClientFoodNotes.soft_avoid_check(record_id) do
        Mehungry.Professionals.CalendarAllergens.hits_for(
          check,
          socket.assigns.client_id,
          socket.assigns.week,
          Date.add(socket.assigns.week, 6),
          [locale: lang] ++ socket.assigns.calendar_scope
        )
      else
        _ -> []
      end

    socket
    |> assign(:soft_avoid, soft)
    |> assign(:blocked, blocked)
    |> assign(:item_marks, item_marks)
    |> assign(:enforced_allergies, allergies)
    |> assign(:allergies, MehungryWeb.AllergenMarks.card_lines(allergies, lang))
    |> assign(:allergy_suggestions, suggestions)
  end

  # Drops exchange foods the client must avoid; `{lists, left_out_names}`.
  defp without_unsafe_in_pregnancy(lists) do
    alias Mehungry.Professionals.PregnancyFoodSafety

    {kept, out} =
      Enum.map_reduce(lists, [], fn list, out ->
        {bad, ok} =
          Enum.split_with(list.foods, &PregnancyFoodSafety.unsafe?([&1.name | &1.match_names]))

        {%{list | foods: ok}, out ++ Enum.map(bad, & &1.name)}
      end)

    {Enum.reject(kept, &(&1.foods == [])), Enum.uniq(out)}
  end

  # Gestational diabetes (10-B): the phase, or the pregnancy's GDM.
  defp assign_gdm(socket) do
    record = socket.assigns[:record]

    gdm? =
      match?(%{dietary_phase: "gestational_diabetes"}, record) or
        (match?(%{id: _}, record) &&
           match?(
             %{gdm?: true},
             Mehungry.Professionals.Pregnancy.status(
               Professionals.get_current_intake(record.id) || %{},
               nil,
               Date.utc_today()
             )
           ))

    assign(socket, :gdm?, gdm? == true)
  end

  # Whether the client is in pregnancy mode (9-A: any sign on the file).
  defp assign_pregnancy(socket) do
    pregnant? =
      case socket.assigns[:record] do
        %{id: id} ->
          Mehungry.Professionals.Pregnancy.pregnant?(Professionals.get_current_intake(id))

        _ ->
          false
      end

    assign(socket, :pregnant?, pregnant?)
  end

  defp without_allergens(lists, allergies) do
    alias Mehungry.Professionals.ClientAllergies

    if ClientAllergies.checkable?(allergies) do
      {kept, out} =
        Enum.map_reduce(lists, [], fn list, out ->
          {bad, ok} =
            Enum.split_with(
              list.foods,
              &(ClientAllergies.codes_in_names(&1.match_names, allergies) != [])
            )

          {%{list | foods: ok}, out ++ Enum.map(bad, & &1.name)}
        end)

      {Enum.reject(kept, &(&1.foods == [])), Enum.uniq(out)}
    else
      {lists, []}
    end
  end

  defp assign_exchanges(socket, lang) do
    plan = (socket.assigns.record && socket.assigns.record.exchange_plan) || %{}
    keys = Enum.filter(Mehungry.Food.Exchanges.group_keys(), &Map.has_key?(plan, &1))

    meals = (socket.assigns.record && socket.assigns.record.exchange_meals) || %{}

    socket
    |> assign(:exchange_plan, plan)
    |> assign(:exchange_meals, meals)
    # Fully split: a column for every meal (a snack with none reads "–").
    # Not fully split (10-B): no meal columns — a sheet with "–" under groups
    # the client must eat read as "none".
    |> assign(:exchange_gaps, Mehungry.Food.Exchanges.allocation_gaps(plan, meals))
    |> then(fn socket ->
      keys =
        if meals == %{} or socket.assigns.exchange_gaps != [],
          do: [],
          else: Mehungry.Food.Exchanges.meal_keys()

      assign(socket, :exchange_meal_keys, keys)
    end)
    |> assign(:exchange_rows, Enum.map(keys, &{&1, Map.fetch!(plan, &1)}))
    |> assign(:exchange_totals, Mehungry.Food.Exchanges.totals(plan))
    # The practice's own portions (5-G), without the client's allergens (6-A).
    |> then(fn socket ->
      {lists, left_out} =
        keys
        |> Mehungry.Food.Exchanges.lists_for(lang, socket.assigns.professional_id)
        |> without_allergens(socket.assigns.enforced_allergies)

      # In pregnancy, deli meats, pâté, liver and cold-smoked fish come off
      # the lists (10-A).
      {lists, pregnancy_out} =
        if socket.assigns.pregnant?, do: without_unsafe_in_pregnancy(lists), else: {lists, []}

      socket
      |> assign(:exchange_lists, lists)
      |> assign(:exchange_left_out, left_out)
      |> assign(:exchange_pregnancy_out, pregnancy_out)
    end)
  end

  defp meal_count(meals, meal, key) do
    case get_in(meals, [meal, key]) do
      n when is_number(n) and n > 0 -> count_text(n)
      _ -> "–"
    end
  end

  defp count_text(n) when is_number(n) and n == trunc(n), do: Integer.to_string(trunc(n))
  defp count_text(n), do: MehungryWeb.NumFmt.num(n)

  defp portion_text(food) do
    grams = "#{trunc(food.portion_g)} g"

    case MehungryWeb.ExchangeLabels.measure(food) do
      m when is_binary(m) and m != "" -> "#{m} (#{grams})"
      _ -> grams
    end
  end

  # ── Wording ───────────────────────────────────────────────────────────────────

  # The milk group's household portions and what they hold (7-C).
  defp household_lines(lists) do
    lists
    |> Enum.filter(&(&1.group == "milk"))
    |> Enum.flat_map(& &1.foods)
    |> Enum.filter(& &1.household)
    |> Enum.map(&{&1.name, &1.ingredient_id, &1.portion_g})
    |> MehungryWeb.ExchangeLabels.household_lines()
  end

  defp item_mark(marks, item),
    do: Map.get(marks, {item.meal_id, item.ref}, %{codes: [], low_lactose: false})

  defp item_text(%{kind: :recipe, title: title, servings: servings, leftover: leftover}) do
    portion =
      case servings do
        n when is_number(n) and n > 0 ->
          ngettext("%{count} serving", "%{count} servings", round_count(n),
            count: MehungryWeb.NumFmt.num(n)
          )

        _ ->
          nil
      end

    [title, portion, leftover && gettext("leftovers")]
    |> Enum.reject(&(&1 in [nil, false, ""]))
    |> Enum.join(" · ")
  end

  defp item_text(%{kind: :ingredient, title: title, quantity: q, unit: unit}) do
    amount =
      [q && MehungryWeb.NumFmt.num(q), unit] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" ")

    if amount == "", do: title, else: "#{title} — #{amount}"
  end

  defp item_text(%{kind: :food, title: title} = food) do
    amount =
      cond do
        is_binary(food.portion_name) and food.portion_name != "" and is_number(food.portions) ->
          "#{MehungryWeb.NumFmt.num(food.portions)} × #{food.portion_name}"

        is_number(food.grams) ->
          "#{MehungryWeb.NumFmt.num(food.grams)} g"

        true ->
          nil
      end

    if amount, do: "#{title} — #{amount}", else: title || ""
  end

  defp round_count(n) when is_float(n), do: if(n == 1.0, do: 1, else: 2)
  defp round_count(n), do: n

  defp day_totals(t) do
    gettext("%{kcal} kcal · P %{p} g · C %{c} g · F %{f} g",
      kcal: round(t[:energy_kcal] || 0),
      p: round(t[:protein_g] || 0),
      c: round(t[:carbs_g] || 0),
      f: round(t[:total_fat_g] || 0)
    )
  end

  defp empty_days(days), do: Enum.count(days || [], &(&1.slots == []))

  defp days_over(limit_days) do
    Enum.count(limit_days || %{}, fn {_date, lines} -> Enum.any?(lines, & &1.over?) end)
  end

  defp meal_label("breakfast"), do: gettext("Breakfast")
  defp meal_label("morning_snack"), do: gettext("Morning Snack")
  defp meal_label("lunch"), do: gettext("Lunch")
  defp meal_label("afternoon_snack"), do: gettext("Afternoon Snack")
  defp meal_label("dinner"), do: gettext("Dinner")
  defp meal_label("bedtime_snack"), do: gettext("Before Bed")
  defp meal_label(_), do: gettext("Other")

  # ── Helpers ───────────────────────────────────────────────────────────────────

  # The client's own printout never heads it with a login address.
  defp client_name(%{viewer: :client} = assigns) do
    [assigns.record && assigns.record.full_name, assigns.client.name]
    |> Enum.find(&(is_binary(&1) and String.trim(&1) != "" and not String.contains?(&1, "@")))
  end

  defp client_name(%{record: %{full_name: name}}) when is_binary(name) and name != "", do: name
  defp client_name(%{client: client}), do: client.name || gettext("Client")

  defp plan_path(%{viewer: :client}, week, _lang),
    do: ~p"/my-nutritionist/plan?#{[week: Date.to_iso8601(week)]}"

  defp plan_path(%{client_id: client_id}, week, lang),
    do:
      ~p"/nutritionist/clients/#{client_id}/plan/print?#{[week: Date.to_iso8601(week), lang: lang]}"

  defp page_title(%{viewer: :client}), do: gettext("Your meal plan")
  defp page_title(assigns), do: gettext("Plan: %{name}", name: client_name(assigns))

  # Monday of the given ISO date's week; this week when absent or invalid.
  defp week_param(value) do
    date =
      case value && Date.from_iso8601(value) do
        {:ok, d} -> d
        _ -> Date.utc_today()
      end

    Date.add(date, 1 - Date.day_of_week(date))
  end

  defp parse_id(id) do
    case Integer.parse(to_string(id)) do
      {int, ""} -> int
      _ -> nil
    end
  end
end
