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
  alias MehungryWeb.NutritionistLive.ClientDetailComponents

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

        {:ok,
         socket
         |> assign(:record, record)
         |> assign(:past, Professionals.past_client?(record))
         |> assign(:conditions, Professionals.list_client_conditions(client_id))
         |> assign(:intake, Professionals.get_latest_intake(client_id))
         |> assign(:notes, Professionals.list_consultation_notes(client_id))
         |> assign(:profile, Professionals.get_professional_profile(professional_id))
         |> assign(:today, MehungryWeb.LocalTime.today(socket.assigns[:tz]))
         |> assign(:page_title, gettext("Record: %{name}", name: record.full_name))}
    end
  end

  defp fetch_record(professional_id, id) do
    Professionals.get_client_record!(professional_id, id)
  rescue
    Ecto.NoResultsError -> nil
    Ecto.Query.CastError -> nil
  end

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
        <div class="flex items-center gap-2">
          <.action variant={:secondary} size={:sm} onclick="window.print()">
            <.icon name="hero-printer" class="w-4 h-4" /> {gettext("Print / Save as PDF")}
          </.action>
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
        <div :if={@profile} class="text-sm">
          <p class="text-parchment font-semibold">
            {@profile.display_name || @current_user.name}
          </p>
          <p :if={present?(@profile.specialization)} class="text-parchment-dim">
            {@profile.specialization}
          </p>
          <p :if={present?(@profile.registration_number)} class="text-parchment-dim">
            {registration_line(@profile)}
          </p>
          <p
            :for={line <- practice_contact(@profile)}
            class="text-parchment-dim"
          >
            {line}
          </p>
        </div>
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

      <p :if={@conditions != []} class="text-sm text-parchment mb-6">
        <span class="text-parchment-dim">{gettext("Health conditions")}:</span>
        {Enum.map_join(@conditions, ", ", & &1.name)}
      </p>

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
            <.metric label={gettext("Height")} value={@intake.height_m} unit="m" />
            <.metric label={gettext("Weight")} value={@intake.weight_kg} unit="kg" />
            <.metric
              label={gettext("BMI")}
              value={@intake.bmi}
              unit=""
              note={bmi_class_label(Mehungry.Professionals.Anthropometrics.bmi_class(@intake.bmi))}
            />
            <.metric label={gettext("Ideal wt")} value={@intake.ideal_weight_kg} unit="kg" />
            <.metric label={gettext("Usual wt")} value={@intake.usual_weight_kg} unit="kg" />
            <.metric label={gettext("Adjusted wt")} value={@intake.adjusted_weight_kg} unit="kg" />
            <.metric label={gettext("BMR")} value={@intake.bmr_kcal} unit="kcal" />
            <.metric label={gettext("TDEE")} value={@intake.tdee_kcal} unit="kcal" />
            <.metric label={gettext("Target")} value={@intake.target_kcal} unit="kcal" />
          </div>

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

          <%= if recall = @intake.details["recall_24h"] do %>
            <h3 class="text-sm font-semibold text-parchment mt-5 mb-2">
              {gettext("24-hour recall")}
            </h3>
            <dl class="grid grid-cols-1 sm:grid-cols-2 gap-x-6 gap-y-2 text-sm">
              <%= for {key, label} <- @recall_labels, val = recall[key], present?(val) do %>
                <div>
                  <dt class="text-parchment-dim text-xs">{Labels.translate(label)}</dt>
                  <dd class="text-parchment">{val}</dd>
                </div>
              <% end %>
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
                <p :if={measurements(note) != []} class="text-parchment tabular-nums mt-1">
                  {Enum.join(measurements(note), " · ")}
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
        > {@unit}</span>
      </p>
      <p :if={@note} class="text-parchment-dim text-xs">{@note}</p>
    </div>
    """
  end

  # WHO adult BMI class, written out (worklist 3-C 6).
  defp bmi_class_label(:underweight), do: gettext("Underweight")
  defp bmi_class_label(:normal), do: gettext("Healthy weight")
  defp bmi_class_label(:overweight), do: gettext("Overweight")
  defp bmi_class_label(:obese_1), do: gettext("Obesity I")
  defp bmi_class_label(:obese_2), do: gettext("Obesity II")
  defp bmi_class_label(:obese_3), do: gettext("Obesity III")
  defp bmi_class_label(_), do: nil

  defp present?(val), do: is_binary(val) and String.trim(val) != ""

  # "Registered with ΠΣΔΔ · 1234" — as the practitioner entered it.
  defp registration_line(profile) do
    case profile.registration_body do
      body when is_binary(body) and body != "" ->
        gettext("Registered with %{body} · %{number}",
          body: body,
          number: profile.registration_number
        )

      _ ->
        gettext("Registration no. %{number}", number: profile.registration_number)
    end
  end

  defp practice_contact(profile) do
    [profile.office_address, profile.phone, profile.contact_email]
    |> Enum.filter(&present?/1)
  end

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
  defp measurements(note) do
    (MehungryWeb.VisitMeasurements.readings(note) ++
       [{gettext("BMI"), note.bmi, ""}, {gettext("BMR"), note.bmr_kcal, "kcal"}])
    |> Enum.reject(fn {_label, value, _unit} -> is_nil(value) end)
    |> Enum.map(fn {label, value, unit} ->
      String.trim("#{label} #{MehungryWeb.NumFmt.num(value)} #{unit}")
    end)
  end

  defp filled_items(fields, details) when is_map(details) do
    for {key, label} <- fields, val = details[key], present?(val), do: {label, val}
  end

  defp filled_items(_fields, _details), do: []

  defp modality_label("phone"), do: gettext("Phone")
  defp modality_label("online"), do: gettext("Online")
  defp modality_label(_), do: gettext("In person")
end
