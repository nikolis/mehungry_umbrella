defmodule Mehungry.Professionals.LowSaltPhaseTest do
  @moduledoc """
  Worklist 8-G: the low-salt phase keeps the obviously salty products out of AI
  drafts by name and pre-fills a 2,000 mg sodium limit (WHO) on the file.
  """
  use Mehungry.DataCase

  import Mehungry.FoodFixtures, only: [ingredient_fixture: 1]

  alias Mehungry.Professionals.{DietaryPhase, NutrientLimits}

  test "salty products are left out by name; unsalted ones stay" do
    cube = ingredient_fixture(%{name: "Soup, beef broth, bouillon, cube"})
    anchovy = ingredient_fixture(%{name: "Fish, anchovy, canned in oil"})
    butter = ingredient_fixture(%{name: "Butter, without salt, unsalted"})
    tomato = ingredient_fixture(%{name: "Tomatoes, red, ripe, raw"})

    ids = DietaryPhase.ingredient_ids("low_salt")
    assert cube.id in ids and anchovy.id in ids
    refute butter.id in ids or tomato.id in ids
    assert DietaryPhase.guidance("low_salt") =~ "LOW SALT"
  end

  test "the sodium limit is pre-filled" do
    assert NutrientLimits.suggested("low_salt", false) == %{"sodium_mg" => 2000}
  end
end
