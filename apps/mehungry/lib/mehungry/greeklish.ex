defmodule Mehungry.Greeklish do
  @moduledoc """
  Greek → Latin transliteration for URLs (slugs), close to ELOT 743 /
  everyday Greeklish: "Ελένη Παπαδάκη" → "eleni papadaki", "Ουρανία" → "ourania".

  Expects lowercase text with accents already stripped (NFD + no combining
  marks); anything that isn't Greek passes through unchanged.
  """

  # Pairs first, so "ου" is not read as "o" + "y".
  @digraphs [{"ου", "ou"}, {"αυ", "av"}, {"ευ", "ev"}, {"ηυ", "iv"}, {"γγ", "ng"}, {"γκ", "gk"}]

  @letters %{
    "α" => "a",
    "β" => "v",
    "γ" => "g",
    "δ" => "d",
    "ε" => "e",
    "ζ" => "z",
    "η" => "i",
    "θ" => "th",
    "ι" => "i",
    "κ" => "k",
    "λ" => "l",
    "μ" => "m",
    "ν" => "n",
    "ξ" => "x",
    "ο" => "o",
    "π" => "p",
    "ρ" => "r",
    "σ" => "s",
    "ς" => "s",
    "τ" => "t",
    "υ" => "y",
    "φ" => "f",
    "χ" => "ch",
    "ψ" => "ps",
    "ω" => "o"
  }

  @doc "Transliterates Greek letters in `text` to Latin."
  def transliterate(text) when is_binary(text) do
    text =
      Enum.reduce(@digraphs, text, fn {greek, latin}, acc -> String.replace(acc, greek, latin) end)

    text
    |> String.graphemes()
    |> Enum.map_join(&Map.get(@letters, &1, &1))
  end
end
