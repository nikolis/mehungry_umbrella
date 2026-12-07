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

  test "an empty query lists the first items" do
    assert SelectComponent.search_items("", @recipes) == @recipes
  end
end
