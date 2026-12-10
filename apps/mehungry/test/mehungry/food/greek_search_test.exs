defmodule Mehungry.Food.GreekSearchTest do
  @moduledoc """
  Worklist 7-C: a Greek ingredient search finds everyday kitchen words
  (`GreekKitchenNames`), matches every word in any order, puts the food before
  a dish that holds it, and falls back to the English catalogue words a Greek
  word maps to. Shared by the workspace, the consumer pickers and `/api/v1`.
  """
  use Mehungry.DataCase

  import Mehungry.FoodFixtures

  alias Mehungry.Food.{GreekKitchenNames, IngredientSearch, IngredientTranslation}
  alias Mehungry.Repo

  setup do
    Mehungry.Languages.get_language_by_name("el") ||
      Mehungry.Languages.create_language(%{name: "el"})

    :ok
  end

  defp el(ingredient, name, status \\ "verified") do
    Repo.insert!(%IngredientTranslation{
      ingredient_id: ingredient.id,
      language_name: "el",
      name: name,
      status: status
    })
  end

  defp names(term, locale \\ "el"),
    do: term |> IngredientSearch.search_any_language(locale) |> Enum.map(& &1.name)

  describe "kitchen words" do
    test "a food with no Greek name is found and shown under the curated label" do
      ingredient_fixture(%{name: "Kefir"})
      ingredient_fixture(%{name: "Cheese, gruyere"})

      assert hd(names("κεφίρ")) == "Κεφίρ"
      assert hd(names("Γραβιέρα")) == "Γραβιέρα"
      # An English UI gets the catalogue name.
      assert hd(names("κεφίρ", "en")) == "Kefir"
    end

    test "a verified Greek name wins over the curated label" do
      gruyere = ingredient_fixture(%{name: "Cheese, gruyere"})
      el(gruyere, "Τυρί γραβιέρα Κρήτης")

      assert hd(names("γραβιέρα")) == "Τυρί γραβιέρα Κρήτης"
    end

    test "χόρτα means the greens, best first; alternatives and multi-word keys" do
      ingredient_fixture(%{name: "Amaranth leaves, cooked, boiled, drained, without salt"})

      ingredient_fixture(%{
        name: "Dandelion greens, cooked, boiled, drained, without salt"
      })

      ingredient_fixture(%{name: "Egg, whole, raw, fresh"})
      ingredient_fixture(%{name: "Bread, barley, toasted"})
      ingredient_fixture(%{name: "Crackers, rusk toast"})

      assert Enum.take(names("χόρτα"), 2) == ["Ραδίκια βραστά", "Βλίτα βραστά"]
      assert hd(names("αυγά")) == "Αυγό, ολόκληρο, ωμό"

      assert [%{name: "Bread, barley, toasted"}, %{name: "Crackers, rusk toast"}] =
               GreekKitchenNames.lookup("παξιμάδι κριθαρένιο")
    end

    test "a short key is the whole word only" do
      ingredient_fixture(%{name: "Honey"})
      ingredient_fixture(%{name: "Eggplant, raw"})

      assert [%{name: "Honey"}] = GreekKitchenNames.lookup("μέλι")
      assert [%{name: "Eggplant, raw"}] = GreekKitchenNames.lookup("μελιτζάνα")
    end
  end

  describe "Greek translations" do
    test "every word, in any order, accents and final ς ignored" do
      peanuts = ingredient_fixture(%{name: "Groundnuts, test #{System.unique_integer()}"})
      el(peanuts, "Φιστίκια, αράπικα, ψημένα")

      assert "Φιστίκια, αράπικα, ψημένα" in names("αραπικα φιστικια")
      assert "Φιστίκια, αράπικα, ψημένα" in names("ΦΙΣΤΙΚΙΑ ΑΡΑΠΙΚΑ")
    end

    test "the food itself before a dish that holds it" do
      pasta = ingredient_fixture(%{name: "Pasta test #{System.unique_integer()}"})
      el(pasta, "Πάστα με κρόκο")
      yolk = ingredient_fixture(%{name: "Yolk test #{System.unique_integer()}"})
      el(yolk, "Κρόκος, ωμός, φρέσκος")

      assert names("κρόκος") |> Enum.take(1) == ["Κρόκος, ωμός, φρέσκος"]
    end

    test "a word inside another word doesn't match" do
      sweet = ingredient_fixture(%{name: "Candy test #{System.unique_integer()}"})
      el(sweet, "Καραμέλα")

      refute "Καραμέλα" in names("μέλα")
    end

    test "an unverified draft is matched through its English word but not shown" do
      kale = ingredient_fixture(%{name: "Zzkale, raw"})
      el(kale, "Λαχανίδα ωμή", "ai_draft")

      found = names("λαχανίδα")
      assert hd(found) == "Zzkale, raw"
      refute "Λαχανίδα ωμή" in found
    end
  end
end
