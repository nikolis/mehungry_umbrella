defmodule MehungryWeb.ClientFilesCsv do
  @moduledoc """
  The nutritionist's own client files as CSV (outside review C-7): the client
  list (`roster/1`, one line per client), one client's visits (`visits/1`,
  one line per visit with its measurements and notes) and one client's lab
  values (`labs/1`, one line per reading, D-2). The rows come from
  `Mehungry.Professionals.client_roster_export/2` and
  `client_visits_export/3`; the file format is `MehungryWeb.Csv`.

  What the client list says about allergies is the nutritionist's own record —
  the codes and notes on the file and the latest assessment's free text. The
  client's own answers (shown only with their consent) and unconfirmed
  suggestions are not written to the file. The stand-in email address of a
  client with no login is never exported.
  """
  use Gettext, backend: MehungryWeb.Gettext

  alias Mehungry.Accounts
  alias Mehungry.Food.Allergens
  alias Mehungry.Professionals.Anthropometrics
  alias Mehungry.Professionals.ClientExport
  alias Mehungry.Professionals.DietaryHistory.Fields
  alias MehungryWeb.{AnthropometricLabels, ClientNames, Csv, VisitMeasurements}
  alias MehungryWeb.DietaryHistory.Labels
  alias MehungryWeb.NutritionistLive.ClientDetailComponents

  # The assessment's free-text answers the client list carries: why they came,
  # and the safety flags the client file keeps always visible.
  @detail_keys ["reason_for_visit" | Fields.detail_groups()[:flags]]

  @doc "The client list: one line per row of `Professionals.client_roster_export/2`."
  def roster(rows) do
    locale = Gettext.get_locale(MehungryWeb.Gettext)
    details = detail_columns()

    header =
      [
        gettext("Full name"),
        gettext("Status"),
        gettext("Date of birth"),
        gettext("Email"),
        gettext("Phone"),
        gettext("Address"),
        gettext("Postal code"),
        gettext("Sex"),
        with_unit(gettext("Height"), "m"),
        gettext("Goal"),
        gettext("Goal notes"),
        with_unit(gettext("Daily calorie target"), "kcal"),
        gettext("Protein (% of energy)"),
        gettext("Carbohydrate (% of energy)"),
        gettext("Fat (% of energy)"),
        gettext("Health conditions"),
        gettext("Recorded allergies"),
        gettext("Recorded intolerances"),
        gettext("Allergy notes")
      ] ++
        Enum.map(details, &elem(&1, 1)) ++
        Enum.map(ClientExport.latest_metrics(), &measurement_header/1) ++
        [gettext("Measured on"), gettext("Visits"), gettext("Last visit")]

    lines =
      Enum.map(rows, fn row ->
        record = row.record || %{}
        intake = row.intake || %{}
        latest = row.latest || %{}
        answers = Map.get(intake, :details) || %{}

        [
          {:text, ClientNames.name(row.user, row.record)},
          {:text, status_label(row.status)},
          {:text, date(Map.get(record, :date_of_birth))},
          {:text, email(row.user, row.record)},
          {:text, Map.get(record, :phone)},
          {:text, Map.get(record, :address)},
          {:text, Map.get(record, :postal_code)},
          {:text, AnthropometricLabels.sex_label(Map.get(intake, :sex))},
          {:number, Map.get(intake, :height_m)},
          {:text, AnthropometricLabels.goal_type_label(Map.get(intake, :goal_type))},
          {:text, Map.get(intake, :goal)},
          {:number, Map.get(intake, :target_kcal)},
          {:number, Map.get(intake, :target_protein_pct)},
          {:number, Map.get(intake, :target_carbs_pct)},
          {:number, Map.get(intake, :target_fat_pct)},
          {:text, Enum.join(row.conditions, ", ")},
          {:text, codes(Map.get(record, :allergens), locale)},
          {:text, codes(Map.get(record, :intolerances), locale)},
          {:text, Map.get(record, :allergy_notes)}
        ] ++
          Enum.map(details, fn {key, _label} -> {:text, text(Map.get(answers, key))} end) ++
          Enum.map(ClientExport.latest_metrics(), &{:number, Map.get(latest, &1)}) ++
          [
            {:text, date(Map.get(latest, :measured_on))},
            {:number, row.visit_count},
            {:text, date(row.last_visit)}
          ]
      end)

    Csv.encode([Enum.map(header, &{:text, &1}) | lines])
  end

  @doc """
  One client's visits: one line per note of
  `Professionals.client_visits_export/3`. BMI is left empty for a child and in
  pregnancy, BMR for a child — the adult figures do not apply.
  """
  def visits(%{notes: notes, child?: child?, pregnant?: pregnant?}) do
    columns = VisitMeasurements.columns()

    header =
      [gettext("Visit #"), gettext("Date"), gettext("Visit type")] ++
        Enum.map(columns, fn {field, unit} -> with_unit(VisitMeasurements.label(field), unit) end) ++
        [
          VisitMeasurements.label(:waist_hip_ratio),
          VisitMeasurements.label(:bmi),
          with_unit(VisitMeasurements.label(:bmr_kcal), "kcal"),
          gettext("Notes"),
          gettext("Next steps")
        ]

    lines =
      Enum.map(notes, fn note ->
        [
          {:number, note.visit_number},
          {:text, date(note.visit_date)},
          {:text, ClientDetailComponents.modality_label(note.modality)}
        ] ++
          Enum.map(columns, fn {field, _unit} -> {:number, Map.get(note, field)} end) ++
          [
            {:number, ratio(note)},
            {:number, if(child? or pregnant?, do: nil, else: note.bmi)},
            {:number, if(child?, do: nil, else: note.bmr_kcal)},
            {:text, note.body},
            {:text, note.todo}
          ]
      end)

    Csv.encode([Enum.map(header, &{:text, &1}) | lines])
  end

  @doc """
  One client's lab values (D-2): one line per reading of
  `Professionals.client_labs_export/2`, oldest first.
  """
  def labs(%{values: values}) do
    header = [
      gettext("Date"),
      gettext("Marker"),
      gettext("Value"),
      gettext("Unit"),
      gettext("Visit #")
    ]

    lines =
      Enum.map(values, fn value ->
        [
          {:text, date(value.measured_on)},
          {:text, MehungryWeb.LabLabels.marker_label(value.marker)},
          {:number, value.value},
          {:text, value.unit},
          {:number, value.visit_number}
        ]
      end)

    Csv.encode([Enum.map(header, &{:text, &1}) | lines])
  end

  defp detail_columns do
    labels = Map.new(Fields.detail_labels())
    Enum.map(@detail_keys, fn key -> {key, Labels.translate(Map.fetch!(labels, key))} end)
  end

  defp measurement_header(field) do
    {^field, unit} = List.keyfind(VisitMeasurements.columns(), field, 0)
    with_unit(VisitMeasurements.label(field), unit)
  end

  defp with_unit(label, unit), do: "#{label} (#{unit})"

  defp status_label(:current), do: gettext("Current client")
  defp status_label(:past), do: gettext("Past client")

  # The file's address, else the account's — never the stand-in of a client
  # with no login.
  defp email(user, record) do
    file = record && record.email

    if is_binary(file) and String.trim(file) != "" and not Accounts.placeholder_email?(file),
      do: file,
      else: ClientNames.email(user)
  end

  defp codes(codes, locale) when is_list(codes),
    do: Enum.map_join(codes, ", ", &Allergens.label(&1, locale))

  defp codes(_codes, _locale), do: ""

  defp ratio(note) do
    case Anthropometrics.waist_hip_ratio(note.waist_cm, note.glutes_cm) do
      ratio when is_number(ratio) -> Float.round(ratio * 1.0, 2)
      _ -> nil
    end
  end

  defp date(%Date{} = date), do: Date.to_iso8601(date)
  defp date(_), do: ""

  defp text(value) when is_binary(value), do: value
  defp text(nil), do: ""
  defp text(value), do: to_string(value)
end
