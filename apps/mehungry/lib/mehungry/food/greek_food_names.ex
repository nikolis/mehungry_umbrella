defmodule Mehungry.Food.GreekFoodNames do
  @moduledoc """
  English catalogue words for Greek food words (worklist 6-A): "ακτινίδιο" →
  "kiwifruit". The ingredient and recipe names an allergy is checked against
  are mostly English (USDA), so a Greek word in a free-text allergy note
  ("Ακτινίδιο (σοβαρή)") would otherwise never match anything.

  Looked up through the Greek ingredient translations: the ingredients whose
  Greek name has a word starting with the Greek word's stem, and the first word
  of their English name, most common first. Best effort — by name only, like
  every free-text allergy check.
  """
  import Ecto.Query

  alias Mehungry.Food.IngredientTranslation
  alias Mehungry.Food.Allergens
  alias Mehungry.Repo

  @accented "άέήίόύώϊϋΐΰ"
  @plain "αεηιουωιυιυ"

  @doc "Up to two English words for each Greek word in `words`; others are skipped."
  def english_words(words) do
    words
    |> List.wrap()
    |> Enum.filter(&greek?/1)
    |> Enum.flat_map(&lookup/1)
    |> Enum.uniq()
  end

  defp greek?(word), do: Regex.match?(~r/\p{Greek}/u, to_string(word))

  defp lookup(word) do
    stem = stem(word)

    if String.length(stem) < 3 do
      []
    else
      pattern = "(^|[^α-ω])" <> stem

      from(t in IngredientTranslation,
        join: i in assoc(t, :ingredient),
        where: t.language_name == "el",
        where: fragment("translate(lower(?), ?, ?) ~ ?", t.name, @accented, @plain, ^pattern),
        select: i.name,
        limit: 60
      )
      |> Repo.all()
      |> Enum.map(&base_word/1)
      |> Enum.reject(&is_nil/1)
      |> Enum.frequencies()
      |> Enum.sort_by(fn {w, n} -> {-n, w} end)
      |> Enum.take(2)
      |> Enum.map(&elem(&1, 0))
    end
  end

  # "ακτινίδιο" → "ακτινιδ", "φακές" → "φακ": accents off, the ending dropped.
  @doc "A Greek word without accents and its common ending (\"μπανάνα\" → \"μπαναν\")."
  def stem(word) do
    bare = word |> String.downcase() |> Allergens.strip_accents()
    stem = Regex.replace(~r/(ια|ιο|ες|ος|ας|ης|α|ο|η|ι|ε|υ|ς)$/u, bare, "")
    if String.length(stem) >= 4, do: stem, else: bare
  end

  # "Kiwifruit, ZESPRI SunGold, raw" → "kiwifruit"; "Lentils, raw" → "lentil".
  defp base_word(name) do
    case Regex.run(~r/^[A-Za-z]+/, name || "") do
      [w] when byte_size(w) >= 3 ->
        w = String.downcase(w)

        if String.length(w) > 4 and String.ends_with?(w, "s"),
          do: String.slice(w, 0..-2//1),
          else: w

      _ ->
        nil
    end
  end
end
