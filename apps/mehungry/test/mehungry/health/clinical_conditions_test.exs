defmodule Mehungry.Health.ClinicalConditionsTest do
  @moduledoc """
  Worklist 5-F: the condition picker and the research list offer clinical
  conditions only, each once, the common ones first, and search them in either
  language without accents.
  """
  use ExUnit.Case, async: true

  alias Mehungry.Health.{ClinicalConditions, Condition}

  defp c(id, name, category, opts \\ []) do
    %Condition{
      id: id,
      name: name,
      category: category,
      icd10_code: opts[:code],
      base_name: opts[:base],
      synonyms: opts[:synonyms] || []
    }
  end

  test "food poisoning and dietary patterns are left out" do
    list = [
      c(1, "Botulism", "Foodborne Illness"),
      c(2, "Mediterranean Diet", "dietary_pattern"),
      c(3, "Gout", "Musculoskeletal", code: "M10")
    ]

    assert [%{id: 3}] = ClinicalConditions.for_picker(list)
  end

  test "two entries with the same shown name are one, the coded one kept" do
    list = [
      c(1, "Σακχαρώδης Διαβήτης", "Endocrine", base: "Diabetes Mellitus"),
      c(2, "Σακχαρώδης διαβήτης", "Endocrine", base: "Diabetes", code: "E11")
    ]

    assert [%{id: 2}] = ClinicalConditions.for_picker(list)
  end

  test "the common conditions lead, in their order, also when shown in Greek" do
    list = [
      c(1, "Anaemia", "Hematological"),
      c(2, "Παχυσαρκία", "Endocrine", base: "Obesity"),
      c(3, "Σακχαρώδης διαβήτης τύπου 2", "Endocrine", base: "Type 2 Diabetes Mellitus"),
      c(4, "Hypertension", "Cardiovascular")
    ]

    assert Enum.map(ClinicalConditions.for_picker(list), & &1.id) == [3, 4, 2, 1]
  end

  test "search: common ones when blank; accents, English name and code otherwise" do
    list =
      ClinicalConditions.for_picker([
        c(1, "Σακχαρώδης διαβήτης τύπου 2", "Endocrine",
          base: "Type 2 Diabetes Mellitus",
          code: "E11"
        ),
        c(2, "Ουρική αρθρίτιδα", "Musculoskeletal", base: "Gout"),
        c(3, "Rare thing", "Metabolic", synonyms: ["Zebra syndrome"])
      ])

    assert Enum.map(ClinicalConditions.search(list, ""), & &1.id) == [1, 2]
    assert [%{id: 1}] = ClinicalConditions.search(list, "διαβητης")
    assert [%{id: 1}] = ClinicalConditions.search(list, "type 2")
    assert [%{id: 1}] = ClinicalConditions.search(list, "e11")
    assert [%{id: 3}] = ClinicalConditions.search(list, "zebra")
    assert [] = ClinicalConditions.search(list, "abetes")
  end
end
