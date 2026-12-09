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

  @doc "The English names of the common conditions, in order."
  def common_names, do: @common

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

    matches =
      case words do
        [] -> Enum.filter(conditions, &common?/1)
        _ -> Enum.filter(conditions, &matches?(&1, words))
      end

    Enum.take(matches, limit)
  end

  defp matches?(condition, words) do
    haystack =
      [condition.name, Map.get(condition, :base_name), Map.get(condition, :icd10_code)]
      |> Kernel.++(Map.get(condition, :synonyms) || [])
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
