defmodule Mehungry.Health.ClinicalConditions do
  @moduledoc """
  The conditions a nutritionist picks for a client, or browses research for
  (worklist 5-F): clinical ones only, each once, the common ones first.

    * **Clinical only** — food-poisoning and contaminant entries
      (`"Foodborne Illness"`: botulism, lead poisoning…) and dietary patterns are
      not a client's diagnosis.
    * **Each once** — two entries showing the same name (two rows translated to
      the same Greek, a seeded duplicate) are one choice; the one with an ICD-10
      code is kept.
    * **Common first** — what a dietitian records most (type 2 diabetes, PCOS,
      IBS, hypertension, dyslipidaemia, obesity…), in that order, then the rest
      as they came.

  Works on any list: `key` gets the `Health.Condition` out of an element (the
  research catalog's entries wrap it), and names are compared as displayed
  (already localized), ignoring case and accents.
  """

  @excluded_categories ["Foodborne Illness", "dietary_pattern"]

  # English base names, in the order they lead the list.
  @common [
    "Type 2 Diabetes Mellitus",
    "Polycystic Ovary Syndrome",
    "Irritable Bowel Syndrome",
    "Hypertension",
    "Dyslipidemia",
    "Obesity",
    "Prediabetes",
    "Metabolic Syndrome",
    "Non-Alcoholic Fatty Liver Disease",
    "Hypercholesterolemia",
    "Hypothyroidism",
    "Gastroesophageal Reflux Disease",
    "Celiac Disease",
    "Type 1 Diabetes Mellitus",
    "Gestational Diabetes Mellitus",
    "Chronic Kidney Disease",
    "Gout",
    "Osteoporosis",
    "Iron Deficiency Anaemia"
  ]

  # Greek names and the abbreviations Greek clinicians type, for the common
  # conditions (8-G): matched whatever the workspace language, and shown in
  # Greek when the catalogue has no translation yet. Keyed on the English name.
  @greek %{
    "Type 2 Diabetes Mellitus" => {"Σακχαρώδης διαβήτης τύπου 2", ["ΣΔ2", "διαβήτης"]},
    "Polycystic Ovary Syndrome" => {"Σύνδρομο πολυκυστικών ωοθηκών", ["ΣΠΩ"]},
    "Irritable Bowel Syndrome" => {"Σύνδρομο ευερέθιστου εντέρου", ["ΣΕΕ"]},
    "Hypertension" => {"Υπέρταση", ["αρτηριακή υπέρταση"]},
    "Dyslipidemia" => {"Δυσλιπιδαιμία", ["λιπίδια"]},
    "Obesity" => {"Παχυσαρκία", []},
    "Prediabetes" => {"Προδιαβήτης", ["διαβήτης"]},
    "Metabolic Syndrome" => {"Μεταβολικό σύνδρομο", []},
    "Non-Alcoholic Fatty Liver Disease" =>
      {"Μη αλκοολική λιπώδης νόσος του ήπατος", ["λιπώδες ήπαρ", "MASLD"]},
    "Hypercholesterolemia" => {"Υπερχοληστερολαιμία", ["χοληστερίνη", "χοληστερόλη"]},
    "Hypothyroidism" => {"Υποθυρεοειδισμός", ["θυρεοειδής", "Hashimoto"]},
    "Gastroesophageal Reflux Disease" => {"Γαστροοισοφαγική παλινδρόμηση", ["ΓΟΠΝ", "reflux"]},
    "Celiac Disease" => {"Κοιλιοκάκη", []},
    "Type 1 Diabetes Mellitus" => {"Σακχαρώδης διαβήτης τύπου 1", ["ΣΔ1", "διαβήτης"]},
    "Gestational Diabetes Mellitus" =>
      {"Διαβήτης κύησης", ["σακχαρώδης διαβήτης κύησης", "ΣΔΚ", "ΔΚ", "εγκυμοσύνη", "GDM"]},
    "Chronic Kidney Disease" =>
      {"Χρόνια νεφρική νόσος", ["ΧΝΝ", "νεφρική ανεπάρκεια", "νεφροπάθεια", "CKD"]},
    "Gout" => {"Ουρική αρθρίτιδα", ["ουρικό οξύ", "αρθρίτιδα"]},
    "Osteoporosis" => {"Οστεοπόρωση", []},
    "Iron Deficiency Anaemia" => {"Σιδηροπενική αναιμία", ["αναιμία", "σίδηρος"]}
  }

  @doc "The English names of the common conditions, in order."
  def common_names, do: @common

  @doc """
  The built-in Greek name of a common condition (by its English name), or nil.
  A translation in the catalogue wins; this is the fallback until one exists.
  """
  def greek_name(english_name) do
    case Enum.find(@greek, fn {en, _} -> normalize(en) == normalize(english_name) end) do
      {_en, {el, _aliases}} -> el
      nil -> nil
    end
  end

  defp greek_terms(condition) do
    name = Map.get(condition, :base_name) || condition.name

    case Enum.find(@greek, fn {en, _} -> normalize(en) == normalize(name) end) do
      {_en, {el, aliases}} -> [el | aliases]
      nil -> []
    end
  end

  @doc "Clinical, de-duplicated, common first (see the moduledoc)."
  def for_picker(items, key \\ & &1) do
    items
    |> Enum.filter(&clinical?(key.(&1)))
    |> dedupe(key)
    |> common_first(key)
  end

  @doc """
  Up to `limit` conditions matching `query`, as the picker shows them: a blank
  query gives the common ones; otherwise every word of the query must start a
  word of the name, its English name, a synonym or the ICD-10 code (accents and
  case ignored: "διαβητης" finds "Διαβήτης τύπου 2", "E11" type 2 diabetes by
  its code).
  """
  def search(conditions, query, limit \\ 8) do
    words = query |> to_string() |> normalize() |> String.split(~r/[\s,]+/u, trim: true)

    case words do
      # Every common condition, so kidney disease and gestational diabetes
      # (15th and 16th) are offered too (8-G).
      [] -> Enum.filter(conditions, &common?/1)
      _ -> conditions |> Enum.filter(&matches?(&1, words)) |> Enum.take(limit)
    end
  end

  defp matches?(condition, words) do
    haystack =
      [condition.name, Map.get(condition, :base_name), Map.get(condition, :icd10_code)]
      |> Kernel.++(Map.get(condition, :synonyms) || [])
      |> Kernel.++(greek_terms(condition))
      |> Enum.reject(&is_nil/1)
      |> Enum.map_join(" ", &normalize/1)

    Enum.all?(words, &Regex.match?(~r/(?<![\p{L}\p{N}])#{Regex.escape(&1)}/u, haystack))
  end

  @doc "False for food poisoning / contaminants and dietary patterns."
  def clinical?(%{category: category}), do: category not in @excluded_categories
  def clinical?(_), do: false

  @doc "True when the condition is one of the common ones."
  def common?(condition), do: rank(condition) != nil

  defp dedupe(items, key) do
    items
    |> Enum.group_by(&normalize(key.(&1).name))
    |> Map.values()
    |> Enum.map(fn group -> Enum.min_by(group, &no_code?(key.(&1))) end)
    |> then(fn kept ->
      keep = MapSet.new(kept, &key.(&1).id)
      Enum.filter(items, &MapSet.member?(keep, key.(&1).id))
    end)
  end

  defp no_code?(%{icd10_code: code}) when is_binary(code) and code != "", do: false
  defp no_code?(_), do: true

  defp common_first(items, key) do
    {common, rest} = Enum.split_with(items, &common?(key.(&1)))
    Enum.sort_by(common, &rank(key.(&1))) ++ rest
  end

  # Matched on the English base name, which localizing keeps in `base_name` when
  # present; otherwise on the name itself.
  defp rank(condition) do
    name = Map.get(condition, :base_name) || condition.name
    Enum.find_index(@common, &(normalize(&1) == normalize(name)))
  end

  defp normalize(name) when is_binary(name),
    do: name |> String.downcase() |> Mehungry.Food.Allergens.strip_accents() |> String.trim()

  defp normalize(_), do: ""
end
