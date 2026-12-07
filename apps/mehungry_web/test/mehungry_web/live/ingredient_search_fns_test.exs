defmodule MehungryWeb.IngredientSearchFnsTest do
  @moduledoc """
  The picker closures expose an `icon_fn` that resolves a result set to
  `%{ingredient_id => emoji}` — the contract `SelectComponentDeep` relies on to
  show an emoji per option. It resolves from the English base name / species
  override, so it is identical across locales.
  """
  use MehungryWeb.ConnCase, async: true

  import Mehungry.FoodFixtures

  alias MehungryWeb.IngredientSearchFns

  test "search_fns/2 exposes an icon_fn mapping result ids to emojis" do
    tomato = ingredient_fixture(%{name: "Tomato, raw"})

    for language <- ["en", "el"] do
      fns = IngredientSearchFns.search_fns(language, nil)
      assert is_function(fns.icon_fn, 1)
      assert fns.icon_fn.([%{id: tomato.id}]) == %{tomato.id => "🍅"}
    end
  end

  test "search_fns/2 exposes a detail_fn with kcal and macros per 100 g" do
    user = Mehungry.AccountsFixtures.user_fixture()
    {_recipe, ids} = macro_recipe_fixture(user)

    fns = IngredientSearchFns.search_fns("en", nil)
    details = fns.detail_fn.([%{id: ids.chicken}, %{id: ids.salt}])

    assert details[ids.chicken] == "100 g: 165 kcal · P 31 g · C 0 g · F 4 g"
    refute Map.has_key?(details, ids.salt)
  end

  describe "item_fn matches either language, whatever the UI language" do
    setup do
      Mehungry.Languages.ensure_language("el")
      leek = ingredient_fixture(%{name: "Zzqleek, raw"})

      {:ok, _} =
        Mehungry.Food.Localization.upsert_ingredient_translation(leek.id, "el", "Ζζκπράσο")

      %{leek: leek}
    end

    test "Greek UI, English term: found and labelled in Greek", %{leek: leek} do
      fns = IngredientSearchFns.search_fns("el", nil)
      hit = Enum.find(fns.item_fn.("zzqleek"), &(&1.id == leek.id))

      assert fns.label_fn.(hit) == "Ζζκπράσο"
    end

    test "English UI, Greek term: found and labelled in English", %{leek: leek} do
      fns = IngredientSearchFns.search_fns("en", nil)
      hit = Enum.find(fns.item_fn.("ζζκπράσο"), &(&1.id == leek.id))

      assert fns.label_fn.(hit) == "Zzqleek, raw"
    end
  end
end
