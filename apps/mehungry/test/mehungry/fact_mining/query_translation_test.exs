defmodule Mehungry.FactMining.QueryTranslationTest do
  @moduledoc "Worklist 7-F: a Greek research query is searched in English."
  use Mehungry.DataCase, async: true

  alias Mehungry.FactMining.QueryTranslation

  test "Greek nutrition terms, inflected or not, in English" do
    assert QueryTranslation.to_english("ψευδάργυρος") == {:ok, "zinc"}
    assert QueryTranslation.to_english("ψευδαργύρου") == {:ok, "zinc"}
    assert QueryTranslation.to_english("Ινοσιτόλη") == {:ok, "inositol"}
    assert QueryTranslation.to_english("μυοϊνοσιτόλη") == {:ok, "myo-inositol"}
    assert QueryTranslation.to_english("βιταμίνη D") == {:ok, "vitamin D"}
    assert QueryTranslation.to_english("ωμέγα 3 και φλεγμονή") == {:ok, "omega 3 inflammation"}
    assert QueryTranslation.to_english("ινσουλινοαντίσταση") == {:ok, "insulin resistance"}
  end

  test "an unknown Greek word is reported; an English query is left alone" do
    assert QueryTranslation.to_english("ψευδάργυρος ξυλοκερατιά") ==
             {:untranslated, ["ξυλοκερατιά"]}

    assert QueryTranslation.to_english("zinc") == :not_greek
    assert QueryTranslation.to_english("") == :not_greek
  end
end
