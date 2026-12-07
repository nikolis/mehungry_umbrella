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
end
