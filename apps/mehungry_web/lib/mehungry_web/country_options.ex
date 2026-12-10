defmodule MehungryWeb.CountryOptions do
  @moduledoc """
  The "Where do you live?" country picker shared by the profile edit form and the
  onboarding wizard. The choices come from core's
  `Mehungry.Food.SeasonalAvailability.supported_countries/0` (the countries we have
  seasonal data for); names are localized here.
  """

  use Gettext, backend: MehungryWeb.Gettext

  @doc "`{label, code}` pairs for a `<.input type=\"select\">`."
  def options do
    Mehungry.Food.SeasonalAvailability.supported_countries()
    |> Enum.map(fn %{code: code, name: name} -> {label(code, name), code} end)
  end

  @doc "Why we ask — shown under the picker."
  def explanation do
    gettext(
      "We use your country only to suggest fruit that is in season where you live when we plan your meals. It is never shown on your public profile."
    )
  end

  @doc """
  A country's name in the current language, for any ISO-2 code we list (the
  seasonal countries above and the payout countries, worklist 7-F); `fallback`
  — the English name — for any other.
  """
  def name(code, fallback), do: label(code, fallback)

  # Literal msgids so `mix gettext.extract` picks the names up.
  defp label("GR", _), do: gettext("Greece")
  defp label("AT", _), do: gettext("Austria")
  defp label("BE", _), do: gettext("Belgium")
  defp label("BG", _), do: gettext("Bulgaria")
  defp label("HR", _), do: gettext("Croatia")
  defp label("CY", _), do: gettext("Cyprus")
  defp label("CZ", _), do: gettext("Czechia")
  defp label("DK", _), do: gettext("Denmark")
  defp label("EE", _), do: gettext("Estonia")
  defp label("FI", _), do: gettext("Finland")
  defp label("FR", _), do: gettext("France")
  defp label("DE", _), do: gettext("Germany")
  defp label("HU", _), do: gettext("Hungary")
  defp label("IE", _), do: gettext("Ireland")
  defp label("IT", _), do: gettext("Italy")
  defp label("LV", _), do: gettext("Latvia")
  defp label("LT", _), do: gettext("Lithuania")
  defp label("LU", _), do: gettext("Luxembourg")
  defp label("MT", _), do: gettext("Malta")
  defp label("NL", _), do: gettext("Netherlands")
  defp label("PL", _), do: gettext("Poland")
  defp label("PT", _), do: gettext("Portugal")
  defp label("RO", _), do: gettext("Romania")
  defp label("SK", _), do: gettext("Slovakia")
  defp label("SI", _), do: gettext("Slovenia")
  defp label("ES", _), do: gettext("Spain")
  defp label("SE", _), do: gettext("Sweden")
  defp label(_code, name), do: name
end
