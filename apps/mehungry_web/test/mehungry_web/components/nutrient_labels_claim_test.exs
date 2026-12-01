defmodule MehungryWeb.NutrientLabelsClaimTest do
  use ExUnit.Case, async: true

  alias MehungryWeb.NutrientLabels

  test "English claim labels use the plain nutrient name" do
    Gettext.with_locale(MehungryWeb.Gettext, "en", fn ->
      assert NutrientLabels.claim_label("Iron") == "High in Iron"
    end)
  end

  test "Greek claim labels decline the nutrient after σε" do
    Gettext.with_locale(MehungryWeb.Gettext, "el", fn ->
      assert NutrientLabels.claim_label("Iron") == "Υψηλή σε σίδηρο"
      assert NutrientLabels.claim_label("Vitamin C") == "Υψηλή σε βιταμίνη C"
    end)
  end

  test "every EU NRV nutrient has a Greek claim form" do
    Gettext.with_locale(MehungryWeb.Gettext, "el", fn ->
      for name <- Map.keys(Mehungry.Food.NutrientClaims.nrv()) do
        refute NutrientLabels.claim_name(name) == name, "no Greek claim form for #{name}"
      end
    end)
  end

  test "names outside the NRV table fall back to the display name" do
    assert NutrientLabels.claim_name("Not A Nutrient") == "Not A Nutrient"
  end
end
