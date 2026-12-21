defmodule MehungryWeb.NutritionistLive.ClientRecord do
  @moduledoc """
  Shows a single `ProfessionalClient` record: the latest intake assessment
  (typed anthropometrics + free-text questionnaire + 24h recall) and the
  chronological consultation-note timeline.

  It is also the **printable clinical record** ("Print / Save as PDF"): a
  letterhead with the practitioner's name and registration, the client's name
  and date of birth, each visit's measurements, and page numbers. Print styles
  live in `assets/css/app.css` (`#printable`): black on white whatever the
  screen theme, only the record printed.
  """
  use MehungryWeb, :live_view

  alias Mehungry.Professionals
  alias MehungryWeb.AnthropometricLabels
  alias Mehungry.Professionals.DietaryHistory.Fields
  alias MehungryWeb.DietaryHistory.Labels

  alias MehungryWeb.NutritionistLive.{
    ClientAccessLog,
    ClientDetailComponents,
    ClientDocuments,
    ClientLabs
  }

  defp assign_labs(socket, professional_id, record) do
    values = Professionals.list_client_lab_values(professional_id, record.id)

    socket
    |> assign(:lab_values, values)
    |> assign(:lab_adult_ranges?, Professionals.client_lab_adult_ranges?(record.id))
    |> assign(:lab_selected, values |> List.first() |> then(&(&1 && &1.marker)))
  end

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
        client_id = record.id

        # The file's access log (D-8); once per clock hour.
        Professionals.log_client_record_access(record, "opened_record")

        {:ok,
         socket
         |> assign(:record, record)
         # The client's user id, for the access log panel of a past file.
         |> assign(:client_id, record.user_id)
         |> assign(:access_log, nil)
         |> assign(:past, Professionals.past_client?(record))
         |> assign(:documents, Professionals.list_client_attachments(professional_id, record.id))
         # Lab values (D-2): read here, never printed.
         |> assign_labs(professional_id, record)
         # The allergy card, printed in words with severity (7-B) — the same
         # lines as the plan printout, so the two never disagree.
         |> assign(
           :allergy_lines,
           MehungryWeb.AllergenMarks.card_lines(
             Professionals.client_allergies(professional_id, record.user_id),
             Gettext.get_locale(MehungryWeb.Gettext)
           )
         )
         |> assign(
           :conditions,
           client_id
           |> Professionals.list_client_conditions()
           |> MehungryWeb.ConditionNames.localize()
         )
         |> assign(:notes, Professionals.list_consultation_notes(client_id))
         |> assign(:profile, Professionals.get_professional_profile(professional_id))
         |> assign(:today, MehungryWeb.LocalTime.today(socket.assigns[:tz]))
         |> assign_intake(Professionals.get_latest_intake(client_id))
         |> assign(:page_title, gettext("Record: %{name}", name: record.full_name))}
    end
  end

  # A child's intake (8-F) prints re-derived figures — BMI-for-age, the IOM EER,
  # no adult BMR — never an adult figure an older save stored.
  defp assign_intake(socket, intake) do
    today = socket.assigns.today
    child? = Mehungry.Professionals.Paediatrics.paediatric?(intake && intake.age)

    shown =
      if child?,
        do: Mehungry.Professionals.Anthropometrics.current(intake, [], today),
        else: intake

    # A pregnancy (9-A) is read from every sign on the file, as on the Overview.
    shown = Professionals.with_pregnancy_signal(shown, socket.assigns.record.id)
    pregnancy = shown && Mehungry.Professionals.Pregnancy.status(shown, shown.weight_kg, today)

    socket
    |> assign(:intake, shown)
    |> assign(:pregnancy, pregnancy)
    |> assign(
      :pregnancy_extra,
      if(pregnancy, do: Mehungry.Professionals.Pregnancy.extra_kcal(shown, today), else: 0)
    )
    |> assign(:child?, child?)
    |> assign(
      :growth,
      Mehungry.Professionals.Paediatrics.growth(shown, socket.assigns.record.date_of_birth, today)
    )
  end

  defp fetch_record(professional_id, id) do
    Professionals.get_client_record!(professional_id, id)
  rescue
    Ecto.NoResultsError -> nil
    Ecto.Query.CastError -> nil
  end

  @impl true
  def handle_event("access_log_" <> _ = event, params, socket),
    do: {:noreply, ClientAccessLog.handle_event(event, params, socket)}

  # Read-only here: only choosing which marker's trend to show (D-2).
  def handle_event("labs_select" = event, params, socket),
    do: {:noreply, ClientLabs.handle_event(event, params, socket)}

  # ── Render ──────────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns, :detail_groups, ClientDetailComponents.detail_field_groups())
      |> assign(:recall_labels, Fields.recall_labels())

    ~H"""
    <div id="printable" class="max-w-4xl mx-auto">
      <div class="flex flex-wrap items-center justify-between gap-3 no-print mb-4">
        <MehungryWeb.NutritionistNav.breadcrumbs
          :if={!@past}
          class=""
          items={[
            {gettext("Clients"), ~p"/nutritionist/clients"},
            {@record.full_name, ~p"/nutritionist/clients/#{@record.user_id}"},
            {gettext("Record"), nil}
          ]}
        />
        <MehungryWeb.NutritionistNav.breadcrumbs
          :if={@past}
          class=""
          items={[
            {gettext("Past clients"), ~p"/nutritionist/clients?view=past"},
            {@record.full_name, nil}
          ]}
        />
        <div class="flex flex-wrap items-center gap-2">
          <.action variant={:secondary} size={:sm} onclick="window.print()">
            <.icon name="hero-printer" class="w-4 h-4" /> {gettext("Print / Save as PDF")}
          </.action>
          <a
            :if={@notes != []}
            id="export-visits-csv"
            href={"/nutritionist/exports/clients/#{@record.id}/visits.csv"}
            download
            class="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg border border-parchment-dim/70 text-parchment text-xs font-medium hover:border-paprika-soft"
          >
            <.icon name="hero-arrow-down-tray" class="w-4 h-4" /> {gettext("Download visits (CSV)")}
          </a>
          <a
            :if={@lab_values != []}
            id="export-labs-csv"
            href={"/nutritionist/exports/clients/#{@record.id}/labs.csv"}
            download
            class="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg border border-parchment-dim/70 text-parchment text-xs font-medium hover:border-paprika-soft"
          >
            <.icon name="hero-arrow-down-tray" class="w-4 h-4" /> {gettext(
              "Download lab values (CSV)"
            )}
          </a>
          <.link
            id="record-progress-report-link"
            navigate={~p"/nutritionist/records/#{@record.id}/progress"}
            class="text-paprika text-sm hover:underline"
          >
            {gettext("Progress report →")}
          </.link>
          <.action
            :if={!@past}
            variant={:primary}
            size={:sm}
            navigate={~p"/nutritionist/clients/#{@record.user_id}"}
          >
            {gettext("Edit on client overview")}
          </.action>
        </div>
      </div>

      <div
        :if={@past}
        id="past-client-notice"
        class="no-print mb-4 rounded-xl border border-ink-panel2 bg-ink-panel px-4 py-3 text-sm text-parchment-dim"
      >
        <p class="text-parchment font-medium">{gettext("Past client — read-only")}</p>
        <p>
          {gettext(
            "You can read and print this file. Messaging, meal plans and new visits stopped when the connection ended."
          )}
        </p>
        <p :if={@record.deletion_requested_at} class="text-red-400 mt-1">
          {gettext("They asked you to delete this file on %{date}. You can do it from Past clients.",
            date: MehungryWeb.LocalTime.strftime(@record.deletion_requested_at, @tz, "%b %-d, %Y")
          )}
        </p>
      </div>

      <%!-- Letterhead: who keeps this record, for whom, and when it was printed. --%>
      <header class="record-letterhead flex flex-wrap items-start justify-between gap-4 pb-4 mb-6 border-b border-ink-panel2">
        <MehungryWeb.NutritionistLive.PracticeLetterhead.practice
          profile={@profile}
          fallback_name={@current_user.name}
        />
        <div class="text-sm sm:text-right">
          <p class="text-parchment-dim text-xs uppercase tracking-wide">
            {gettext("Client record")}
          </p>
          <h1 class="text-2xl font-display font-bold text-parchment">{@record.full_name}</h1>
          <p :if={@record.date_of_birth} class="text-parchment-dim">
            {gettext("Born %{date} (age %{age})",
              date: MehungryWeb.DateFmt.strftime(@record.date_of_birth, "%d/%m/%Y"),
              age: age_on(@record.date_of_birth, @today)
            )}
          </p>
          <p :if={client_contact(@record) != ""} class="text-parchment-dim">
            {client_contact(@record)}
          </p>
          <p class="text-parchment-dim text-xs mt-1">
            {gettext("Printed on %{date}", date: MehungryWeb.DateFmt.strftime(@today, "%d/%m/%Y"))}
          </p>
        </div>
      </header>

      <div :if={@conditions != [] or @allergy_lines != []} class="mb-6 space-y-1 text-sm">
        <p :if={@conditions != []} class="text-parchment">
          <span class="text-parchment-dim">{gettext("Health conditions")}:</span>
          {Enum.map_join(@conditions, ", ", & &1.name)}
        </p>
        <p :if={@allergy_lines != []} id="record-allergies" class="text-status-crit">
          <span aria-hidden="true">⚠</span>
          <span class="font-semibold">{gettext("Allergies")}:</span>
          {Enum.join(@allergy_lines, " · ")}
        </p>
      </div>

      <%= if @intake do %>
        <section class="bg-ink-panel border border-ink-panel2 rounded-xl p-5 mb-6">
          <h2 class="text-lg font-bold text-parchment mb-3">
            {gettext("Intake")}
            <%= if @intake.assessed_on do %>
              <span class="text-parchment-dim text-sm font-normal">
                · {MehungryWeb.DateFmt.strftime(@intake.assessed_on, "%d/%m/%Y")}
              </span>
            <% end %>
          </h2>

          <div class="grid grid-cols-2 sm:grid-cols-4 gap-3 mb-4">
            <.metric
              label={gettext("Sex")}
              value={AnthropometricLabels.sex_label(@intake.sex)}
              unit=""
            />
            <.metric label={gettext("Age")} value={@intake.age} unit={gettext("yrs")} />
            <.metric
              label={gettext("Activity")}
              value={AnthropometricLabels.activity_label(@intake.activity_level)}
              unit=""
            />
            <.metric
              label={gettext("Height")}
              value={
                MehungryWeb.NutritionistLive.ClientDetailComponents.height_cm_value(@intake.height_m)
              }
              unit="cm"
            />
            <.metric label={gettext("Weight")} value={@intake.weight_kg} unit="kg" />
            <%!-- In pregnancy (9-A) the class comes from the BMI before
                 pregnancy (IOM 2009), never from today's weight. --%>
            <%= cond do %>
              <% @pregnancy && @pregnancy.pre_bmi -> %>
                <.metric
                  label={gettext("BMI before pregnancy")}
                  value={@pregnancy.pre_bmi}
                  unit=""
                  note={
                    bmi_class_label(
                      Mehungry.Professionals.Anthropometrics.bmi_class(@pregnancy.pre_bmi)
                    )
                  }
                />
              <% @pregnancy -> %>
                <.metric
                  label={gettext("BMI (current)")}
                  value={@intake.bmi}
                  unit=""
                  note={gettext("not classified in pregnancy")}
                />
              <% true -> %>
                <.metric
                  label={gettext("BMI")}
                  value={@intake.bmi}
                  unit=""
                  note={
                    if @child?,
                      do: growth_note(@growth),
                      else:
                        bmi_class_label(Mehungry.Professionals.Anthropometrics.bmi_class(@intake.bmi))
                  }
                />
            <% end %>
            <.metric label={gettext("Ideal wt")} value={@intake.ideal_weight_kg} unit="kg" />
            <.metric label={gettext("Usual wt")} value={@intake.usual_weight_kg} unit="kg" />
            <.metric label={gettext("Adjusted wt")} value={@intake.adjusted_weight_kg} unit="kg" />
            <.metric :if={!@child?} label={gettext("BMR")} value={@intake.bmr_kcal} unit="kcal" />
            <%!-- The energy need in pregnancy: TDEE + the trimester's extra (9-A). --%>
            <.metric
              :if={@pregnancy && is_integer(@intake.tdee_kcal)}
              label={gettext("Need in pregnancy")}
              value={@intake.tdee_kcal + @pregnancy_extra}
              unit="kcal"
              note={
                gettext("TDEE %{base} + %{extra}", base: @intake.tdee_kcal, extra: @pregnancy_extra)
              }
            />
            <.metric
              :if={!(@pregnancy && is_integer(@intake.tdee_kcal))}
              label={if @child?, do: gettext("EER"), else: gettext("TDEE")}
              value={@intake.tdee_kcal}
              unit="kcal"
            />
            <%!-- A target below the energy need in pregnancy says so (10-A),
                 as the Overview does. --%>
            <.metric
              label={gettext("Target")}
              value={@intake.target_kcal}
              unit="kcal"
              note={
                @pregnancy && is_integer(@intake.target_kcal) && is_integer(@intake.tdee_kcal) &&
                  @intake.target_kcal < @intake.tdee_kcal + @pregnancy_extra &&
                  gettext("%{kcal} kcal below the need in pregnancy",
                    kcal: @intake.tdee_kcal + @pregnancy_extra - @intake.target_kcal
                  )
              }
            />
          </div>

          <%!-- The macro split the nutritionist set (C-8). --%>
          <% macro_split = Mehungry.Professionals.MacroTargets.split(@intake) %>
          <p :if={macro_split} id="record-macro-targets" class="text-sm text-parchment mb-4">
            <span class="text-parchment-dim">{gettext("Macro targets")}:</span>
            {gettext("P %{p}% · C %{c}% · F %{f}%",
              p: macro_split.protein_pct,
              c: macro_split.carbs_pct,
              f: macro_split.fat_pct
            )}
          </p>

          <%!-- The pregnancy (8-G): week, gain against IOM 2009, GDM. --%>
          <p :if={@pregnancy} id="record-pregnancy" class="text-sm text-parchment mb-4">
            <span class="text-parchment-dim">{gettext("Pregnancy:")}</span>
            {pregnancy_line(@pregnancy)}
          </p>

          <%= if @intake.goal do %>
            <p class="text-sm text-parchment mb-4">
              <span class="text-parchment-dim">{gettext("Goal:")}</span> {@intake.goal}
              <span :if={@intake.goal_type} class="text-parchment-dim">
                ({AnthropometricLabels.goal_type_label(@intake.goal_type)})
              </span>
            </p>
          <% end %>

          <%= for {group, fields} <- @detail_groups,
                  items = filled_items(fields, @intake.details),
                  items != [] do %>
            <h3 class="text-sm font-semibold text-parchment mt-5 mb-2">
              {ClientDetailComponents.section_title(group)}
            </h3>
            <dl class="grid grid-cols-1 sm:grid-cols-2 gap-x-6 gap-y-2 text-sm">
              <%= for {label, val} <- items do %>
                <div>
                  <dt class="text-parchment-dim text-xs">{Labels.translate(label)}</dt>
                  <dd class="text-parchment whitespace-pre-line">{val}</dd>
                </div>
              <% end %>
            </dl>
          <% end %>

          <%!-- Only when something was recorded: an empty recall prints no
               heading (5-H). --%>
          <% recall_rows = recall_rows(@intake.details["recall_24h"], @recall_labels) %>
          <%= if recall_rows != [] do %>
            <h3 class="text-sm font-semibold text-parchment mt-5 mb-2">
              {gettext("24-hour recall")}
            </h3>
            <dl class="grid grid-cols-1 sm:grid-cols-2 gap-x-6 gap-y-2 text-sm">
              <div :for={{label, val} <- recall_rows}>
                <dt class="text-parchment-dim text-xs">{Labels.translate(label)}</dt>
                <dd class="text-parchment">{val}</dd>
              </div>
            </dl>
          <% end %>
        </section>
      <% end %>

      <section>
        <h2 class="text-lg font-bold text-parchment mb-3">
          {gettext("Consultation notes (%{count})", count: length(@notes))}
        </h2>

        <%= if Enum.empty?(@notes) do %>
          <p class="text-parchment-dim text-sm">{gettext("No consultation notes.")}</p>
        <% else %>
          <ol class="divide-y divide-ink-panel2 border-y border-ink-panel2">
            <%= for note <- @notes do %>
              <li class="py-3 text-sm">
                <div class="flex flex-wrap items-baseline gap-x-3 gap-y-1">
                  <span class="text-parchment font-semibold">
                    {if note.visit_number,
                      do: gettext("Visit %{number}", number: note.visit_number),
                      else: gettext("Visit")}
                  </span>
                  <span class="text-parchment-dim tabular-nums">
                    {if note.visit_date,
                      do: MehungryWeb.DateFmt.strftime(note.visit_date, "%d/%m/%Y"),
                      else: "—"}
                  </span>
                  <span class="text-parchment-dim">· {modality_label(note.modality)}</span>
                </div>
                <p
                  :if={measurements(note, @pregnancy) != []}
                  class="text-parchment tabular-nums mt-1"
                >
                  {Enum.join(measurements(note, @pregnancy), " · ")}
                </p>
                <p :if={present?(note.body)} class="text-parchment whitespace-pre-line mt-1">
                  {note.body}
                </p>
                <p :if={present?(note.todo)} class="text-parchment whitespace-pre-line mt-1">
                  <span class="text-parchment-dim">{gettext("To do")}:</span> {note.todo}
                </p>
              </li>
            <% end %>
          </ol>
        <% end %>
      </section>

      <%!-- Documents on the file (D-1): listed to open, never on the paper.
           Added and deleted on the client file, not here. --%>
      <div id="record-documents" class="no-print print:hidden mt-6">
        <ClientDocuments.documents_panel documents={@documents} readonly class="" />
      </div>

      <%!-- Lab values (D-2): read here, never on the paper. Added and deleted
           on the client file. --%>
      <div id="record-labs" class="no-print print:hidden mt-6">
        <ClientLabs.labs_panel
          values={@lab_values}
          adult_ranges?={@lab_adult_ranges?}
          selected={@lab_selected}
          readonly
          class=""
        />
      </div>

      <%!-- A past file has no Timeline tab: its access log (D-8) sits here,
           never on the paper. --%>
      <div :if={@past && @client_id} class="no-print mt-6">
        <ClientAccessLog.access_log
          access_log={@access_log}
          current_user_id={@current_user.id}
          tz={@tz}
        />
      </div>
    </div>
    """
  end

  attr(:label, :string, required: true)
  attr(:value, :any, required: true)
  attr(:unit, :string, default: "")
  attr(:note, :string, default: nil)

  # An empty measurement takes no space on the page (or the paper).
  defp metric(%{value: nil} = assigns), do: ~H""

  defp metric(assigns) do
    ~H"""
    <div class="bg-ink rounded-lg p-2 text-center">
      <p class="text-parchment-dim text-xs">{@label}</p>
      <p class="text-basil font-semibold text-sm tabular-nums">
        {MehungryWeb.NumFmt.num(@value)}<span
          :if={@unit != ""}
          class="text-parchment-dim font-normal"
        >&nbsp;{@unit}</span>
      </p>
      <p :if={@note} class="text-parchment-dim text-xs">{@note}</p>
    </div>
    """
  end

  # WHO adult BMI class, written out (worklist 3-C 6).
  defp pregnancy_line(p) do
    [
      p.weeks && gettext("week %{weeks}", weeks: p.weeks),
      p.trimester && gettext("trimester %{t}", t: p.trimester),
      p.pre_bmi &&
        gettext("pre-pregnancy BMI %{bmi}", bmi: MehungryWeb.NumFmt.num(p.pre_bmi)),
      p.gain_kg && p.expected &&
        gettext("gained %{gain} kg (IOM 2009 for now: %{lo}–%{hi} kg)",
          gain: MehungryWeb.NumFmt.num(p.gain_kg),
          lo: MehungryWeb.NumFmt.num(elem(p.expected, 0)),
          hi: MehungryWeb.NumFmt.num(elem(p.expected, 1))
        ),
      p.gdm? && gettext("gestational diabetes"),
      p.breastfeeding? && gettext("breastfeeding")
    ]
    |> Enum.reject(&(&1 in [nil, false]))
    |> Enum.join(" · ")
  end

  defp growth_note(%{stage: :unsupported}), do: gettext("Under 2 years: not supported")

  defp growth_note(%{bmi_for_age: %{z: z, category: category}}) do
    sign = if z > 0, do: "+", else: ""

    gettext("BMI-for-age z %{z} · %{category}",
      z: sign <> MehungryWeb.NumFmt.num(z),
      category: growth_category(category)
    )
  end

  defp growth_note(_), do: nil

  defp growth_category(:severe_thinness), do: gettext("Severe thinness")
  defp growth_category(:thinness), do: gettext("Thinness")
  defp growth_category(:normal), do: gettext("Normal for age")
  defp growth_category(:risk_of_overweight), do: gettext("Possible risk of overweight")
  defp growth_category(:overweight), do: gettext("Overweight")
  defp growth_category(:obesity), do: gettext("Obesity")

  defp bmi_class_label(:underweight), do: gettext("Underweight")
  defp bmi_class_label(:normal), do: gettext("Healthy weight")
  defp bmi_class_label(:overweight), do: gettext("Overweight")
  defp bmi_class_label(:obese_1), do: gettext("Obesity I")
  defp bmi_class_label(:obese_2), do: gettext("Obesity II")
  defp bmi_class_label(:obese_3), do: gettext("Obesity III")
  defp bmi_class_label(_), do: nil

  defp present?(val), do: is_binary(val) and String.trim(val) != ""

  defp recall_rows(recall, labels) when is_map(recall),
    do: for({key, label} <- labels, val = recall[key], present?(val), do: {label, val})

  defp recall_rows(_recall, _labels), do: []

  # The client's own contact details — never the internal stand-in address a
  # login-less managed account carries.
  defp client_contact(record) do
    email = if Mehungry.Accounts.placeholder_email?(record.email), do: nil, else: record.email

    [email, record.phone, record.address]
    |> Enum.filter(&present?/1)
    |> Enum.join(" · ")
  end

  defp age_on(dob, today) do
    years = today.year - dob.year
    if {today.month, today.day} < {dob.month, dob.day}, do: years - 1, else: years
  end

  # One line of what was measured at a visit: "Weight 80 kg · BMI 27.7 · …".
  # In pregnancy a visit's BMI (from that day's weight) isn't printed (10-C).
  defp measurements(note, pregnancy) do
    bmi = if pregnancy, do: [], else: [{gettext("BMI"), note.bmi, ""}]

    (MehungryWeb.VisitMeasurements.readings(note) ++
       bmi ++ [{gettext("BMR"), note.bmr_kcal, "kcal"}])
    |> Enum.reject(fn {_label, value, _unit} -> is_nil(value) end)
    |> Enum.map(fn {label, value, unit} ->
      String.trim("#{label} #{MehungryWeb.NumFmt.num(value)} #{unit}")
    end)
  end

  # The intake's allergy text is printed as a note: the allergies themselves
  # are the card's lines above (7-B).
  defp filled_items(fields, details) when is_map(details) do
    for {key, label} <- fields, val = details[key], present?(val) do
      if key == "allergies", do: {gettext("Allergies — intake note"), val}, else: {label, val}
    end
  end

  defp filled_items(_fields, _details), do: []

  defp modality_label("phone"), do: gettext("Phone")
  defp modality_label("online"), do: gettext("Online")
  defp modality_label(_), do: gettext("In person")
end
