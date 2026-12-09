defmodule MehungryWeb.CalendarLive.RecipePickerTest do
  @moduledoc "6-B: the meal dialog's recipe picker shows and searches both languages."
  use MehungryWeb.ConnCase

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias MehungryWeb.CalendarLive.Components

  test "titles in the workspace language, searchable in the other" do
    recipe = recipe_fixture(user_fixture(), %{title: "Lentil soup"})

    unless Mehungry.Languages.get_language_by_name("el"),
      do: {:ok, _} = Mehungry.Languages.create_language(%{name: "el"})

    {:ok, _} =
      Mehungry.AI.Bot.upsert_recipe_translation(%{
        recipe_id: recipe.id,
        language_name: "el",
        title: "Φακές σούπα",
        description: "",
        steps: []
      })

    id = Integer.to_string(recipe.id)

    {[{^id, "Φακές σούπα"}], meta} = Components.recipe_picker([recipe], %{}, "el")
    assert "Lentil soup" in meta[id].also

    {[{^id, "Lentil soup"}], meta} = Components.recipe_picker([recipe], %{}, "en")
    assert "Φακές σούπα" in meta[id].also

    assert MehungryWeb.SelectComponent.search_items("φακές", [{id, "Lentil soup"}], %{
             id => meta[id].also
           }) == [{id, "Lentil soup"}]
  end
end
