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

  describe "Greek names and abbreviations (8-G)" do
    setup do
      %{
        list: [
          c(1, "Chronic Kidney Disease", "Renal", code: "N18"),
          c(2, "Polycystic Ovary Syndrome", "Endocrine", code: "E28.2"),
          c(3, "Type 2 Diabetes Mellitus", "Endocrine", code: "E11"),
          c(4, "Gestational Diabetes Mellitus", "Endocrine", code: "O24.4")
        ]
      }
    end

    test "kidney disease is found by Greek words and its abbreviation", %{list: list} do
      for q <- ["νεφρ", "χρονια νεφρικη", "ΧΝΝ", "νεφρικη ανεπαρκεια"] do
        assert [%{id: 1}] = ClinicalConditions.search(list, q), "no match for #{q}"
      end
    end

    test "the placeholder's own examples find something", %{list: list} do
      assert [%{id: 2}] = ClinicalConditions.search(list, "ΣΠΩ")
      ids = list |> ClinicalConditions.search("διαβήτης") |> Enum.map(& &1.id) |> Enum.sort()
      assert ids == [3, 4]
    end

    test "a blank search offers every common condition, CKD and GDM included", %{list: list} do
      assert list |> ClinicalConditions.search("") |> length() == 4
    end

    test "a common condition has a Greek name to show" do
      assert ClinicalConditions.greek_name("Chronic Kidney Disease") == "Χρόνια νεφρική νόσος"
      assert ClinicalConditions.greek_name("Something rare") == nil
    end
  end
end
