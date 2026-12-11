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

    test "the curated label wins over a translated USDA name, on every surface (9-C)" do
      lentils = ingredient_fixture(%{name: "Lentils, mature seeds, cooked, boiled, without salt"})
      el(lentils, "Φακές, ώριμοι σπόροι, μαγειρεμένες, βρασμένες, χωρίς αλάτι")

      assert hd(names("φακές")) == "Φακές βρασμένες"

      # The grid, the printout and the client's calendar read the same name.
      assert Mehungry.Food.workspace_ingredient_names([lentils.id], "el") == %{
               lentils.id => "Φακές βρασμένες"
             }

      assert GreekKitchenNames.labels_by_id([lentils.id]) == %{lentils.id => "Φακές βρασμένες"}
      # English is untouched.
      assert Mehungry.Food.workspace_ingredient_names([lentils.id], "en") == %{}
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

  describe "cow's milk (9-C)" do
    setup do
      low = ingredient_fixture(%{name: "Milk, low fat (1%)"})
      ingredient_fixture(%{name: "Milk, reduced fat (2%)"})
      ingredient_fixture(%{name: "Milk, whole"})
      ingredient_fixture(%{name: "Milk, fat free (skim)"})

      soy =
        ingredient_fixture(%{name: "Soy milk, plain, test #{System.unique_integer([:positive])}"})

      el(soy, "γάλα σόγιας")

      formula =
        ingredient_fixture(%{
          name: "Infant formula, ABBOTT NUTRITION, SIMILAC, GO AND GROW, powder"
        })

      el(formula, "βρεφικό γάλα σε σκόνη")
      %{low: low}
    end

    test "γάλα finds cow's milk first, infant formula last" do
      found = names("γάλα")

      assert Enum.take(found, 4) == [
               "Γάλα 1%",
               "Γάλα 2%",
               "Γάλα πλήρες 3,5%",
               "Γάλα αποβουτυρωμένο 0%"
             ]

      assert List.last(found) == "Βρεφικό γάλα σε σκόνη"
    end

    test "the everyday ways of asking for it" do
      assert hd(names("γάλα αγελάδος")) == "Γάλα 1%"
      assert hd(names("γάλα 1,5%")) == "Γάλα 1%"
      assert hd(names("γάλα ημιαποβουτυρωμένο")) == "Γάλα 1%"
      assert hd(names("γάλα πλήρες")) == "Γάλα πλήρες 3,5%"
      assert hd(names("γάλα 0%")) == "Γάλα αποβουτυρωμένο 0%"
    end

    test "another milk is not cow's milk; formula when asked for" do
      assert names("γάλα σόγιας") == ["Γάλα σόγιας"]
      assert hd(names("βρεφικό γάλα")) == "Βρεφικό γάλα σε σκόνη"
    end
  end
end
