defmodule MehungryWeb.VisitMeasurements do
  @moduledoc """
  The body measurements a visit records, in one place (worklist P2-06): which
  fields the visit forms offer, their labels and units, and the readings a
  visit shows (with the computed waist-to-hip ratio). Used by the client file's
  visit form and reference pane, the appointment "Log measurement" form and the
  printable record, so they can't drift apart.

  Standard sites: waist, hip (stored as `glutes_cm` — the WHO hip site is the
  widest part of the buttocks), mid-upper arm, thigh, calf. Hands and feet were
  offered before; a visit that has them still shows and edits them.
  """
  use Gettext, backend: MehungryWeb.Gettext

  alias Mehungry.Professionals.Anthropometrics

  # {field, unit}, in form order.
  @inputs [
    {:weight_kg, "kg"},
    {:body_fat_percentage, "%"},
    {:waist_cm, "cm"},
    {:glutes_cm, "cm"},
    {:muscle_mass_kg, "kg"},
    {:arm_cm, "cm"},
    {:thigh_cm, "cm"},
    {:calf_cm, "cm"},
    # Blood pressure (6-H).
    {:bp_systolic, "mmHg"},
    {:bp_diastolic, "mmHg"}
  ]

  @legacy [{:hands_cm, "cm"}, {:feet_cm, "cm"}]

  @doc "The names of what the visit form records, in its order (5-H: the chart caption)."
  def form_labels, do: Enum.map(@inputs, fn {field, _unit} -> label(field) end)

  @doc "The reader-facing name of a measurement field."
  def label(:weight_kg), do: gettext("Weight")
  def label(:body_fat_percentage), do: gettext("Body fat")
  def label(:waist_cm), do: gettext("Waist")
  def label(:glutes_cm), do: gettext("Hip")
  def label(:waist_hip_ratio), do: gettext("Waist-to-hip ratio")
  def label(:muscle_mass_kg), do: gettext("Muscle mass")
  def label(:arm_cm), do: gettext("Mid-upper arm")
  def label(:thigh_cm), do: gettext("Thigh")
  def label(:calf_cm), do: gettext("Calf")
  def label(:bp_systolic), do: gettext("Blood pressure (systolic)")
  def label(:bp_diastolic), do: gettext("Blood pressure (diastolic)")
  def label(:hands_cm), do: gettext("Hands")
  def label(:feet_cm), do: gettext("Feet")
  def label(:bmi), do: gettext("BMI")
  def label(:bmr_kcal), do: gettext("BMR")

  @doc """
  The `{field, unit}` inputs a visit form shows: the standard sites, plus the
  old hands/feet fields only when `note` already has a value in them.
  """
  def inputs(note \\ nil) do
    @inputs ++ Enum.filter(@legacy, fn {field, _} -> note && Map.get(note, field) end)
  end

  @doc """
  What a visit measured, as `{label, value, unit}` for every recorded value, the
  waist-to-hip ratio included when waist and hip are both there.
  """
  def readings(note) do
    for {field, unit} <- @inputs ++ [{:waist_hip_ratio, ""}] ++ @legacy,
        value = value(note, field),
        not is_nil(value),
        do: {label(field), value, unit}
  end

  defp value(note, :waist_hip_ratio),
    do: Anthropometrics.waist_hip_ratio(Map.get(note, :waist_cm), Map.get(note, :glutes_cm))

  defp value(note, field), do: Map.get(note, field)

  @doc """
  A typed form value as a number, accepting a decimal comma ("77,3"); nil when
  blank or not a number. For live previews only — the changeset does the real
  parsing.
  """
  def parse(nil), do: nil
  def parse(value) when is_number(value), do: value

  def parse(value) when is_binary(value) do
    case value |> String.trim() |> String.replace(",", ".") |> Float.parse() do
      {number, ""} -> number
      _ -> nil
    end
  end

  def parse(_), do: nil
end
