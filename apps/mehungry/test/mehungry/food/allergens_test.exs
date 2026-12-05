defmodule Mehungry.Food.AllergensTest do
  use ExUnit.Case, async: true

  alias Mehungry.Food.Allergens

  test "the 14 EU allergens, labelled in English and Greek" do
    assert length(Allergens.codes()) == 14
    assert "peanuts" in Allergens.codes()
    assert Allergens.label("sesame") == "Sesame"
    assert Allergens.label("sesame", "el") == "Σουσάμι"
    assert Allergens.label("lactose", "el") == "Λακτόζη"
  end

  test "guard terms cover English and Greek, with accent-free variants" do
    terms = Allergens.guard_terms(["sesame"])
    assert "tahini" in terms
    assert "ταχίν" in terms
    assert "ταχιν" in terms
  end

  test "two-word terms keep their space" do
    assert "sea bass" in Allergens.guard_terms(["fish"])
    assert "ice cream" in Allergens.guard_terms([], ["lactose"])
  end

  test "gluten / coeliac reuses the gluten allergen terms; soft intolerances add none" do
    assert Allergens.guard_terms([], ["gluten_coeliac"]) == Allergens.guard_terms(["gluten"])
    assert Allergens.guard_terms([], ["fructose", "histamine", "other"]) == []
    assert Allergens.enforced_intolerance?("lactose")
    refute Allergens.enforced_intolerance?("histamine")
  end

  test "unknown codes are ignored" do
    assert Allergens.guard_terms(["unknown"], ["nope"]) == []
  end
end
