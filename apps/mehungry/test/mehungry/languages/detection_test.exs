defmodule Mehungry.Languages.DetectionTest do
  use ExUnit.Case, async: true

  alias Mehungry.Languages.Detection

  describe "detect_locale/1" do
    test "Greek text is Greek" do
      assert Detection.detect_locale("Φακές σούπα με ντομάτα") == "el"
    end

    test "English text is English" do
      assert Detection.detect_locale("Lentil soup with tomato") == "en"
    end

    test "Greek text with a few English words is still Greek" do
      assert Detection.detect_locale("Ψήνουμε το κοτόπουλο στο air fryer για 20 λεπτά") == "el"
    end

    test "English text with one Greek word is still English" do
      assert Detection.detect_locale("A classic φέτα salad for the summer table") == "en"
    end

    test "Greek typed in Latin letters reads as English" do
      assert Detection.detect_locale("fakes soupa me ntomata") == "en"
    end

    test "too few letters gives no answer" do
      assert Detection.detect_locale("12 / 30") == nil
      assert Detection.detect_locale("") == nil
      assert Detection.detect_locale(nil) == nil
    end
  end

  describe "recipe_locale/1" do
    test "judges title, description and steps together" do
      recipe = %{
        title: "Pasta",
        description: nil,
        steps: [
          %{description: "Βράζουμε τα μακαρόνια σε αλατισμένο νερό."},
          %{description: "Σερβίρουμε με τριμμένο τυρί."}
        ]
      }

      assert Detection.recipe_locale(recipe) == "el"
    end

    test "works without steps" do
      assert Detection.recipe_locale(%{title: "Lentil soup"}) == "en"
    end
  end
end
