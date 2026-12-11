defmodule Mehungry.Food.FoodDataFixesTest do
  @moduledoc """
  Worklist 10-E: a total fat with no fatty-acid breakdown is kept; USDA foods
  with no energy figure aren't offered; foods sharing a name are told apart;
  names start with a capital; "without salt" doesn't make 🧂.
  """
  use Mehungry.DataCase

  import Mehungry.FoodFixtures

  alias Mehungry.Food.{IngredientSearch, NutrientHierarchyBuilder, SpeciesIcons}

  test "a total fat with no breakdown is kept, not read as 0 g" do
    tree =
      NutrientHierarchyBuilder.build_hierarchy([
        %{
          name: "Total Fat",
          amount: 64.9,
          measurement_unit: "gram",
          nutrient_id: 1,
          children: []
        },
        %{name: "Protein", amount: 7.8, measurement_unit: "gram", nutrient_id: 2, children: []}
      ])

    fat =
      tree[:total_fat] ||
        Enum.find_value(tree, fn {_k, v} -> (is_map(v) and v[:name] == "Total Fat") && v end)

    assert fat
    assert fat.amount == 64.9
  end

  test "without salt describes the cooking, not the food" do
    refute SpeciesIcons.ingredient_icon("Dandelion greens, cooked, boiled, drained, without salt") ==
             "🧂"

    assert SpeciesIcons.ingredient_icon("Salt, table") == "🧂"
  end

  test "names start with a capital; duplicates are told apart or offered once" do
    raw =
      ingredient_fixture(%{
        name: "Rice, white, long-grain, raw #{System.unique_integer([:positive])}"
      })

    cooked =
      ingredient_fixture(%{
        name: "Rice, white, long-grain, cooked #{System.unique_integer([:positive])}"
      })

    o1 = ingredient_fixture(%{name: "Oranges, raw, navels #{System.unique_integer([:positive])}"})

    o2 =
      ingredient_fixture(%{name: "Oranges, raw, valencias #{System.unique_integer([:positive])}"})

    items = [
      %{id: raw.id, name: "ρύζι λευκό"},
      %{id: cooked.id, name: "ρύζι λευκό"},
      %{id: o1.id, name: "πορτοκάλι"},
      %{id: o2.id, name: "πορτοκάλι"}
    ]

    assert Enum.map(IngredientSearch.presentable(items, "el"), & &1.name) ==
             ["Ρύζι λευκό (ωμό)", "Ρύζι λευκό (μαγειρεμένο)", "Πορτοκάλι (ωμό)"]
  end

  test "a USDA food with no energy figure isn't offered; a person's own food is" do
    usda =
      ingredient_fixture(%{name: "Oil, test extra virgin #{System.unique_integer([:positive])}"})

    usda = usda |> Ecto.Changeset.change(fdc_id: 999_999_001) |> Repo.update!()
    own = ingredient_fixture(%{name: "My own oil #{System.unique_integer([:positive])}"})

    names =
      [%{id: usda.id, name: "a"}, %{id: own.id, name: "b"}]
      |> IngredientSearch.presentable("el")
      |> Enum.map(& &1.name)

    assert names == ["B"]
  end
end
