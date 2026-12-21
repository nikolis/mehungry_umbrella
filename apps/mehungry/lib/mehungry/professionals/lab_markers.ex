defmodule Mehungry.Professionals.LabMarkers do
  @moduledoc """
  The lab markers a nutritionist can record on a client file (outside review
  D-2), in display order, each in one fixed unit — the conventional units of a
  Greek lab report.

  `min`/`max` are **plausibility bounds only**: they catch typos and most
  values typed in another unit (SI glucose, lipids and triglycerides,
  creatinine in µmol/L, HbA1c in mmol/mol, haemoglobin in g/L). They cannot
  catch vitamin D in nmol/L or phosphorus in mmol/L, so the unit is shown at
  every input and every row.

  `range` is a usual **adult** range shown as text only (never a flag or a
  colour), or nil: `{:between, low, high}` or `{:below, value}`.
  """

  @markers [
    %{
      key: "glucose_fasting",
      unit: "mg/dL",
      decimals: 0,
      min: 20,
      max: 1000,
      range: {:between, 70, 99}
    },
    %{
      key: "glucose_1h_postprandial",
      unit: "mg/dL",
      decimals: 0,
      min: 20,
      max: 1000,
      range: nil
    },
    %{key: "hba1c", unit: "%", decimals: 1, min: 3, max: 20, range: {:below, 5.7}},
    %{key: "cholesterol_total", unit: "mg/dL", decimals: 0, min: 50, max: 1000, range: nil},
    %{key: "ldl", unit: "mg/dL", decimals: 0, min: 10, max: 700, range: nil},
    %{key: "hdl", unit: "mg/dL", decimals: 0, min: 5, max: 200, range: nil},
    %{
      key: "triglycerides",
      unit: "mg/dL",
      decimals: 0,
      min: 20,
      max: 5000,
      range: {:below, 150}
    },
    %{key: "creatinine", unit: "mg/dL", decimals: 2, min: 0.1, max: 20, range: nil},
    %{key: "egfr", unit: "mL/min/1.73 m²", decimals: 0, min: 1, max: 200, range: nil},
    %{
      key: "potassium",
      unit: "mmol/L",
      decimals: 1,
      min: 1.5,
      max: 9,
      range: {:between, 3.5, 5.0}
    },
    %{
      key: "phosphorus",
      unit: "mg/dL",
      decimals: 1,
      min: 0.5,
      max: 15,
      range: {:between, 2.5, 4.5}
    },
    %{key: "ferritin", unit: "ng/mL", decimals: 0, min: 1, max: 10_000, range: nil},
    %{key: "vitamin_d", unit: "ng/mL", decimals: 1, min: 2, max: 200, range: nil},
    %{key: "tsh", unit: "µIU/mL", decimals: 2, min: 0.005, max: 150, range: nil},
    %{key: "haemoglobin", unit: "g/dL", decimals: 1, min: 3, max: 25, range: nil}
  ]

  @by_key Map.new(@markers, &{&1.key, &1})
  @keys Enum.map(@markers, & &1.key)

  @doc "Every marker, in display order."
  def all, do: @markers

  @doc "The marker keys, in display order."
  def keys, do: @keys

  @doc "One marker by key, or nil."
  def get(key) when is_binary(key), do: Map.get(@by_key, key)
  def get(_key), do: nil
end
