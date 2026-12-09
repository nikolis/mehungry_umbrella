defmodule MehungryWeb.SelectComponentSearchTest do
  use ExUnit.Case, async: true

  alias MehungryWeb.SelectComponent

  @recipes [
    {"1", "Beef Soup Stock"},
    {"2", "20-minute Chicken Creole"},
    {"3", "Apple Cake"},
    {"4", "Chicken Salad"},
    {"5", "Ambrosia"}
  ]

  test "only recipes that match the words typed are listed" do
    assert SelectComponent.search_items("chicken", @recipes) ==
             [{"4", "Chicken Salad"}, {"2", "20-minute Chicken Creole"}]
  end

  test "a typo still finds the word" do
    assert {"2", "20-minute Chicken Creole"} in SelectComponent.search_items("chiken", @recipes)
    refute {"1", "Beef Soup Stock"} in SelectComponent.search_items("chiken", @recipes)
  end

  test "several words: a typo, a partial word or another order still match" do
    for query <- ["chiken salad", "salad chicken", "chicken sal"] do
      assert {"4", "Chicken Salad"} in SelectComponent.search_items(query, @recipes),
             "#{query} should find Chicken Salad"
    end

    # Every word must match: "chicken cake" is neither recipe.
    refute {"4", "Chicken Salad"} in SelectComponent.search_items("chicken cake", @recipes)
    refute {"3", "Apple Cake"} in SelectComponent.search_items("chicken cake", @recipes)
  end

  test "an empty query lists the first items" do
    assert SelectComponent.search_items("", @recipes) == @recipes
  end

  describe "Greek (6-B)" do
    @greek [{"10", "Φακές σούπα"}, {"11", "Κοτόπουλο λεμονάτο"}, {"12", "Anytime Pizza"}]

    test "a Greek query searches instead of listing the first items" do
      assert SelectComponent.search_items("φακές", @greek) == [{"10", "Φακές σούπα"}]
      assert SelectComponent.search_items("κοτόπουλο", @greek) == [{"11", "Κοτόπουλο λεμονάτο"}]
    end

    test "accents and the final sigma don't matter" do
      assert SelectComponent.search_items("φακες", @greek) == [{"10", "Φακές σούπα"}]
      assert SelectComponent.search_items("ΚΟΤΟΠΟΥΛΟ", @greek) == [{"11", "Κοτόπουλο λεμονάτο"}]
    end

    test "nothing matching lists nothing" do
      assert SelectComponent.search_items("φασολάδα", @greek) == []
    end

    test "an item also answers to its other names" do
      items = [{"1", "Lentil soup"}, {"2", "Apple Cake"}]
      also = %{"1" => ["Φακές σούπα"]}

      assert SelectComponent.search_items("φακές", items, also) == [{"1", "Lentil soup"}]
      assert SelectComponent.search_items("lentil", items, also) == [{"1", "Lentil soup"}]
    end
  end
end
