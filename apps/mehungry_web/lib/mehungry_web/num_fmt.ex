defmodule MehungryWeb.NumFmt do
  @moduledoc """
  Numbers and money in the reader's language (worklist P2-01).

  Greek writes a decimal comma and puts the euro sign after the amount:
  `77,3 kg`, `1,66 m`, `1.250,00 €`; English keeps `77.3 kg`, `€1,250.00`.
  Only for display — never feed the result back into a form value or an SVG
  coordinate. Pass `locale` where there is no Gettext process locale.
  """

  @doc "The current UI language (`\"el\"` or `\"en\"`)."
  def locale, do: Gettext.get_locale(MehungryWeb.Gettext)

  @doc """
  A measurement as typed or stored, with the reader's decimal mark. Integers,
  floats, `Decimal`s and numeric strings are accepted; `nil` stays `nil`.
  Floats keep their shortest form (`77.3`, not `77.30000001`).
  """
  def num(value, locale \\ nil)
  def num(nil, _locale), do: nil
  def num(v, locale) when is_integer(v), do: localize(Integer.to_string(v), locale)
  def num(v, locale) when is_float(v), do: localize(Float.to_string(v) |> trim_zero(), locale)
  def num(%Decimal{} = v, locale), do: localize(Decimal.to_string(v, :normal), locale)
  # Only a number gets the decimal comma (7-I): free text such as
  # "(1–3 days/wk.)" went through here and printed "(1–3 ημέρες/εβδ,)".
  def num(v, locale) when is_binary(v) do
    if Regex.match?(~r/^\s*-?\d+(\.\d+)?\s*$/, v), do: localize(v, locale), else: v
  end

  @doc "Euros from integer cents: `€60.00` / `60,00 €`. `nil` reads as zero."
  def euros(cents, locale \\ nil)
  def euros(nil, locale), do: euros(0, locale)

  def euros(cents, locale) when is_integer(cents) do
    sign = if cents < 0, do: "-", else: ""
    cents = abs(cents)
    whole = cents |> div(100) |> Integer.to_string()
    frac = cents |> rem(100) |> Integer.to_string() |> String.pad_leading(2, "0")

    if greek?(locale),
      do: "#{sign}#{group(whole, ".")},#{frac} €",
      else: "#{sign}€#{group(whole, ",")}.#{frac}"
  end

  defp greek?(locale), do: (locale || locale()) == "el"

  defp localize(str, locale),
    do: if(greek?(locale), do: String.replace(str, ".", ","), else: str)

  defp trim_zero(str), do: String.replace_suffix(str, ".0", "")

  defp group(digits, sep) do
    digits
    |> String.reverse()
    |> String.graphemes()
    |> Enum.chunk_every(3)
    |> Enum.map_join(sep, &Enum.join/1)
    |> String.reverse()
  end
end
