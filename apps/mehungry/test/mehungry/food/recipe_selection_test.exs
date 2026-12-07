defmodule Mehungry.Food.RecipeSelectionTest do
  @moduledoc "The meal dialog's recipe list: public recipes and the person's own."
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.Food

  test "lists public recipes and the person's own private ones, never other people's" do
    me = user_fixture()
    other = user_fixture()

    public = recipe_fixture(other)
    mine = recipe_fixture(me, %{private: true})
    theirs = recipe_fixture(other, %{private: true})

    ids = me |> Food.list_user_recipes_for_selection() |> Enum.map(& &1.id)

    assert public.id in ids
    assert mine.id in ids
    refute theirs.id in ids

    refute theirs.id in Enum.map(Food.list_user_recipes_for_selection(nil), & &1.id)
  end
end
