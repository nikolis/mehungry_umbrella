defmodule MehungryWeb.LabLabels do
  @moduledoc """
  Lab values (outside review D-2) in words: each marker's name, a reading with
  the marker's decimals (and the decimal comma in Greek), the usual adult
  range, and the structured reasons `Mehungry.Professionals.ClientLabs`
  returns, as form errors.
  """
  use Gettext, backend: MehungryWeb.Gettext

  alias Mehungry.Professionals.LabMarkers
  alias MehungryWeb.NumFmt

  @doc "A marker's name."
  def marker_label("glucose_fasting"), do: gettext("Fasting glucose")
  def marker_label("glucose_1h_postprandial"), do: gettext("Glucose 1 h after a meal")
  def marker_label("hba1c"), do: gettext("HbA1c")
  def marker_label("cholesterol_total"), do: gettext("Total cholesterol")
  def marker_label("ldl"), do: gettext("LDL cholesterol")
  def marker_label("hdl"), do: gettext("HDL cholesterol")
  def marker_label("triglycerides"), do: gettext("Triglycerides")
  def marker_label("creatinine"), do: gettext("Creatinine")
  def marker_label("egfr"), do: gettext("eGFR")
  def marker_label("potassium"), do: gettext("Potassium (K)")
  def marker_label("phosphorus"), do: gettext("Phosphorus (P)")
  def marker_label("ferritin"), do: gettext("Ferritin")
  def marker_label("vitamin_d"), do: gettext("Vitamin D (25-OH)")
  def marker_label("tsh"), do: gettext("TSH")
  def marker_label("haemoglobin"), do: gettext("Haemoglobin")
  def marker_label(other), do: to_string(other)

  @doc "The marker's unit."
  def unit(key) do
    case LabMarkers.get(key) do
      %{unit: unit} -> unit
      nil -> ""
    end
  end

  @doc "A reading with the marker's decimals: `6,1` / `2,35` / `130`."
  def value_text(key, value) when is_number(value) do
    decimals =
      case LabMarkers.get(key) do
        %{decimals: d} -> d
        nil -> 1
      end

    value
    |> Kernel.*(1.0)
    |> :erlang.float_to_binary(decimals: decimals)
    |> NumFmt.num()
  end

  def value_text(_key, _value), do: ""

  @doc "A reading with its unit: `6,1 %`."
  def reading_text(key, value), do: "#{value_text(key, value)} #{unit(key)}"

  @doc "The usual adult range of a marker, in words, or nil when it has none."
  def range_text(key) do
    case LabMarkers.get(key) do
      %{range: {:between, low, high}, unit: unit} ->
        gettext("Usual adult range: %{low}–%{high} %{unit}",
          low: value_text(key, low),
          high: value_text(key, high),
          unit: unit
        )

      %{range: {:below, value}, unit: unit} ->
        gettext("Usual adult range: below %{value} %{unit}",
          value: value_text(key, value),
          unit: unit
        )

      _ ->
        nil
    end
  end

  @doc "A reason from `ClientLabs.create_many/3`, as a form error."
  def error_text({:out_of_range, min, max}, marker),
    do:
      gettext("Enter it in %{unit} (%{min}–%{max}).",
        unit: unit(marker),
        min: bound(min),
        max: bound(max)
      )

  def error_text(:not_a_number, _marker), do: gettext("Enter a number.")
  def error_text(:future_date, _marker), do: gettext("The date cannot be in the future.")
  def error_text(:required, _marker), do: gettext("Enter the date of the results.")
  def error_text(:foreign_visit, _marker), do: gettext("Choose one of this client's visits.")
  def error_text(:no_values, _marker), do: gettext("Enter at least one value.")
  def error_text(_reason, _marker), do: gettext("Enter a number.")

  defp bound(value) when is_integer(value), do: NumFmt.num(value)

  defp bound(value) when is_float(value) do
    if value == Float.round(value, 0) and value >= 1,
      do: NumFmt.num(trunc(value)),
      else: value |> :erlang.float_to_binary([:compact, decimals: 3]) |> NumFmt.num()
  end
end
