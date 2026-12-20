defmodule MehungryWeb.NutritionistLive.ProgressReport do
  @moduledoc """
  The **printable progress report** of one client (outside review C-9): the
  goal, a trend chart for each measurement with at least two readings, and a
  table of the change from visit to visit, under the practice letterhead,
  ready to "Print / Save as PDF" and hand to the client.

  It is client-safe by construction: this module reads only the measurement
  history, the chart context and the intake's goal. It never loads visit
  notes, conditions or allergies, and prints no date of birth or contact
  details.

  The language is chosen on the page (`?lang=el|en`); the default is the
  client's own language, or the workspace's for a client with no login. Print
  styles live in `assets/css/app.css` (`#printable`), which also repaint the
  charts' dark-theme colours for white paper.
  """
  use MehungryWeb, :live_view

  alias Mehungry.{Accounts, Professionals}
  alias MehungryWeb.{AnthropometricLabels, DateFmt, MeasurementChart}

  @langs ~w(el en)

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    professional_id = socket.assigns.current_user.id

    case fetch_record(professional_id, id) do
      nil ->
        {:ok,
         socket
         |> put_flash(:error, gettext("Record not found."))
         |> push_navigate(to: ~p"/nutritionist/clients")}

      record ->
        # The file's access log (D-8); once per clock hour.
        Professionals.log_client_record_access(record, "opened_progress_report")

        {:ok,
         socket
         |> assign(:record, record)
         |> assign(:past, Professionals.past_client?(record))
         |> assign(:profile, Professionals.get_professional_profile(professional_id))
         |> assign(:default_lang, default_lang(record))}
    end
  end

  defp fetch_record(professional_id, id) do
    Professionals.get_client_record!(professional_id, id)
  rescue
    Ecto.NoResultsError -> nil
    Ecto.Query.CastError -> nil
  end

  # The client reads the paper: their own language when they have a login,
  # else the language the nutritionist works in.
  defp default_lang(record) do
    user = Accounts.get_user!(record.user_id)
    workspace = Gettext.get_locale(MehungryWeb.Gettext)

    cond do
      Accounts.managed_unclaimed?(user) -> if(workspace in @langs, do: workspace, else: "en")
      Accounts.get_user_language(user.id) == "el" -> "el"
      true -> "en"
    end
  end

  @impl true
  def handle_params(params, _uri, socket) when is_map_key(socket.assigns, :record) do
    record = socket.assigns.record
    lang = if params["lang"] in @langs, do: params["lang"], else: socket.assigns.default_lang

    # The page is printed in the chosen language: this LiveView process only.
    # Set before anything is built — the charts embed translated text and dates.
    Gettext.put_locale(MehungryWeb.Gettext, lang)

    today = MehungryWeb.LocalTime.today(socket.assigns[:tz])

    # A visit dated in the future is not a measurement yet (as on the Overview).
    history =
      record.id
      |> Professionals.measurement_history()
      |> Enum.reject(&(Date.compare(&1.date, today) == :gt))

    context = Professionals.measurement_context(record.id)

    charts =
      for %{key: key} <- MeasurementChart.cards(history, context) do
        %{
          key: key,
          label: chart_label(key),
          svg: MeasurementChart.chart_svg(history, key, context),
          captions: captions(context, key)
        }
      end

    {:noreply,
     socket
     |> assign(:lang, lang)
     |> assign(:today, today)
     |> assign(:charts, charts)
     |> assign(:table, if(charts != [], do: MeasurementChart.change_table(history, context)))
     |> assign(:period, period(history))
     |> assign_goal(record, context)
     |> assign(:page_title, gettext("Progress report: %{name}", name: record.full_name))}
  end

  # The redirect of a record that was not found: nothing to build.
  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  # Only the goal is read from the intake. The child / pregnancy flags come
  # from the chart context, so the goal and the charts never disagree.
  defp assign_goal(socket, record, context) do
    intake = Professionals.get_latest_intake(record.id)
    text = intake && is_binary(intake.goal) && String.trim(intake.goal)

    socket
    |> assign(:goal_text, if(text in [nil, false, ""], do: nil, else: text))
    |> assign(
      :goal_type,
      if(context[:child] || context[:pregnant], do: nil, else: context[:goal_type])
    )
    |> assign(:goal_weight, MeasurementChart.goal(context, "weight_kg"))
  end

  defp period([]), do: nil
  defp period(history), do: {List.first(history).date, List.last(history).date}

  # The heading names the unit: the report hides the charts' rotated axis
  # title (app.css), which runs into the tick labels at the larger text size.
  defp chart_label(key) do
    name =
      if key == "bp_systolic",
        do: gettext("Blood pressure"),
        else: MeasurementChart.metric_label(key)

    case MeasurementChart.metric_unit(key) do
      nil -> name
      unit -> "#{name} (#{unit})"
    end
  end

  # The chart's legend in words: its colour swatches do not survive on paper.
  defp captions(context, key) do
    context
    |> MeasurementChart.legend_items(key)
    |> Enum.flat_map(fn
      {:band, range} ->
        [gettext("Healthy range: %{range} (shaded on the chart when in view)", range: range)]

      :goal ->
        [gettext("Dashed orange line: goal")]

      :diastolic ->
        [gettext("Solid line: systolic. Dashed line: diastolic.")]

      :iom_band ->
        [gettext("Shaded band: IOM 2009 gain range for the week")]

      _ ->
        []
    end)
  end

  # ── Render ──────────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <div id="printable" class="max-w-4xl mx-auto">
      <div class="flex flex-wrap items-center justify-between gap-3 no-print mb-2">
        <MehungryWeb.NutritionistNav.breadcrumbs
          :if={!@past}
          class=""
          items={[
            {gettext("Clients"), ~p"/nutritionist/clients"},
            {@record.full_name, ~p"/nutritionist/clients/#{@record.user_id}"},
            {gettext("Progress report"), nil}
          ]}
        />
        <MehungryWeb.NutritionistNav.breadcrumbs
          :if={@past}
          class=""
          items={[
            {gettext("Past clients"), ~p"/nutritionist/clients?view=past"},
            {@record.full_name, ~p"/nutritionist/records/#{@record.id}"},
            {gettext("Progress report"), nil}
          ]}
        />
        <div class="flex flex-wrap items-center gap-2">
          <div
            id="report-language"
            class="flex items-center gap-1 rounded-lg border border-line p-0.5"
          >
            <%!-- navigate, not patch: a patch re-renders only what changed, so
                 text from gettext over unchanged assigns kept the old language. --%>
            <.link
              :for={{code, label} <- [{"el", "Ελληνικά"}, {"en", "English"}]}
              navigate={~p"/nutritionist/records/#{@record.id}/progress?#{[lang: code]}"}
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
          <.action
            id="report-print"
            variant={:secondary}
            size={:sm}
            onclick="window.print()"
            disabled={@charts == []}
          >
            <.icon name="hero-printer" class="w-4 h-4" /> {gettext("Print / Save as PDF")}
          </.action>
        </div>
      </div>
      <p class="no-print text-xs text-parchment-dim mb-4">
        {gettext(
          "Only measurements and the goal are printed — no visit notes, conditions or allergies."
        )}
      </p>

      <header class="record-letterhead flex flex-wrap items-start justify-between gap-4 pb-4 mb-6 border-b border-ink-panel2">
        <MehungryWeb.NutritionistLive.PracticeLetterhead.practice
          profile={@profile}
          fallback_name={MehungryWeb.ProfessionalName.of(@current_user)}
        />
        <div class="text-sm sm:text-right">
          <p class="text-parchment-dim text-xs uppercase tracking-wide">
            {gettext("Progress report")}
          </p>
          <h1 class="text-2xl font-display font-bold text-parchment">{@record.full_name}</h1>
          <p :if={@charts != [] && @period} id="report-period" class="text-parchment-dim">
            {gettext("Measurements from %{from} to %{to}",
              from: DateFmt.strftime(elem(@period, 0), "%d/%m/%Y"),
              to: DateFmt.strftime(elem(@period, 1), "%d/%m/%Y")
            )}
          </p>
          <p class="text-parchment-dim text-xs mt-1">
            {gettext("Printed on %{date}", date: DateFmt.strftime(@today, "%d/%m/%Y"))}
          </p>
        </div>
      </header>

      <p :if={@charts == []} id="report-empty" class="text-parchment-dim text-sm">
        {gettext(
          "There are not enough measurements for a report yet. It needs at least two readings of one measurement."
        )}
      </p>

      <%= if @charts != [] do %>
        <section
          :if={@goal_text || @goal_type || @goal_weight}
          id="report-goal"
          class="mb-6 text-sm text-parchment space-y-1"
        >
          <p :if={@goal_text || @goal_type}>
            <span class="text-parchment-dim">{gettext("Goal:")}</span>
            <span :if={@goal_text} class="whitespace-pre-line">{@goal_text}</span>
            <span :if={@goal_type} class="text-parchment-dim">
              <%= if @goal_text do %>
                ({AnthropometricLabels.goal_type_label(@goal_type)})
              <% else %>
                {AnthropometricLabels.goal_type_label(@goal_type)}
              <% end %>
            </span>
          </p>
          <p :if={@goal_weight} class="tabular-nums">
            {gettext("Goal weight: %{kg} kg", kg: MeasurementChart.fmt_num(@goal_weight))}
          </p>
        </section>

        <div id="report-charts" class="grid grid-cols-1 sm:grid-cols-2 print:grid-cols-2 gap-4 mb-6">
          <section
            :for={{chart, index} <- Enum.with_index(@charts)}
            id={"report-chart-#{chart.key}"}
            class={[
              "bg-ink-panel border border-ink-panel2 rounded-xl p-4",
              index == 0 && "sm:col-span-2 print:col-span-2"
            ]}
          >
            <h2 class="text-sm font-semibold text-parchment mb-1">{chart.label}</h2>
            <div class="w-full">{chart.svg}</div>
            <p :for={caption <- chart.captions} class="text-xs text-parchment-dim mt-1">
              {caption}
            </p>
          </section>
        </div>

        <section id="report-changes">
          <h2 class="text-lg font-bold text-parchment mb-1">{gettext("Change between visits")}</h2>
          <p class="text-xs text-parchment-dim mb-2">
            {gettext("Under each value: the change since the previous measurement.")}
          </p>
          <div class="overflow-x-auto">
            <table class="w-full text-sm tabular-nums">
              <thead class="text-left text-xs font-semibold text-parchment-dim">
                <tr class="border-b border-ink-panel2">
                  <th scope="col" class="px-1.5 py-2">{gettext("Date")}</th>
                  <th :for={col <- @table.columns} scope="col" class="px-1.5 py-2 text-right">
                    {col.label}
                  </th>
                </tr>
              </thead>
              <tbody class="divide-y divide-ink-panel2">
                <tr :for={row <- @table.rows}>
                  <th
                    scope="row"
                    class="px-1.5 py-2 text-left font-normal text-parchment align-top whitespace-nowrap"
                  >
                    {DateFmt.strftime(row.date, "%d/%m/%Y")}
                  </th>
                  <td :for={cell <- row.cells} class="px-1.5 py-2 text-right align-top">
                    <span :if={cell.value} class="block text-parchment whitespace-nowrap">
                      {cell.value}
                    </span>
                    <span :if={cell.delta} class="block text-xs text-parchment-dim whitespace-nowrap">
                      {cell.delta}
                    </span>
                  </td>
                </tr>
              </tbody>
              <tfoot>
                <tr id="report-total" class="border-t border-ink-panel2">
                  <th scope="row" class="px-1.5 py-2 text-left font-semibold text-parchment">
                    {gettext("Since the first measurement")}
                  </th>
                  <td
                    :for={total <- @table.total}
                    class="px-1.5 py-2 text-right font-semibold text-parchment whitespace-nowrap"
                  >
                    {total}
                  </td>
                </tr>
              </tfoot>
            </table>
          </div>
        </section>
      <% end %>
    </div>
    """
  end
end
