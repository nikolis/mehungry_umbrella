defmodule MehungryWeb.SpeciesNutritionTextTest do
  use ExUnit.Case, async: true

  alias Mehungry.Food.SpeciesNutritionSummary, as: Summary
  alias MehungryWeb.SpeciesNutritionText, as: Text

  defp node(name, amount, unit, children \\ []) do
    %{"name" => name, "amount" => amount, "measurement_unit" => unit, "children" => children}
  end

  defp tree do
    %{
      "Carbohydrates" =>
        node("Carbohydrates", 8.1, "gram", [
          node("Total Sugars", 3.2, "gram", [
            node("Glucose", 1.5, "gram"),
            node("Fructose", 1.4, "gram")
          ])
        ]),
      "Total Fat" =>
        node("Total Fat", 2.0, "gram", [
          node("Saturated Fat", 0.3, "gram"),
          node("Monounsaturated Fat", 1.0, "gram")
        ]),
      "Minerals" =>
        node("Minerals", 0, "milligram", [
          node("Potassium, K", 123.0, "milligram"),
          node("Iron", 0.25, "milligram")
        ]),
      "Vitamins" => node("Vitamins", 0, "milligram", [node("Vitamin C", 1.3, "milligram")])
    }
  end

  test "in English the sentences equal the core ones the API serves" do
    Gettext.with_locale(MehungryWeb.Gettext, "en", fn ->
      assert Text.composition_summary("Eggplant, raw", tree()) ==
               Summary.composition_summary("Eggplant, raw", tree())

      assert Text.micronutrient_summary("Eggplant", tree()) ==
               Summary.micronutrient_summary("Eggplant", tree())
    end)
  end

  test "in Greek the sentences and the nutrient names are Greek" do
    Gettext.with_locale(MehungryWeb.Gettext, "el", fn ->
      composition = Text.composition_summary("Μελιτζάνα", tree())
      micros = Text.micronutrient_summary("Μελιτζάνα", tree())

      assert composition =~ "Ανά 100 g, Μελιτζάνα περιέχει 3.2 g σάκχαρα συνολικά, κυρίως "
      assert composition =~ "Τα λιπαρά είναι κυρίως ακόρεστα."
      assert micros =~ "Ανά 100 g, Μελιτζάνα παρέχει επίσης: "

      for english <- ~w(Per contains provides glucose fructose iron potassium vitamin and) do
        refute composition =~ english
        refute micros =~ english
      end
    end)
  end

  test "nil when there is nothing to say" do
    assert Text.composition_summary("Eggplant", %{}) == nil
    assert Text.micronutrient_summary("Eggplant", %{}) == nil
  end
end
