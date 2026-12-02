defmodule Mehungry.Food.IngredientTranslationGateTest do
  @moduledoc """
  The admin gate on ingredient translations: an `ai_draft` name is invisible to
  every user-facing lookup (the English name is used instead) until an admin
  verifies it.
  """
  use Mehungry.DataCase

  import Mehungry.FoodFixtures

  alias Mehungry.Food
  alias Mehungry.Food.{IngredientSearch, IngredientTranslation}
  alias Mehungry.Food.Localization
  alias Mehungry.Languages
  alias Mehungry.Repo

  setup do
    if is_nil(Languages.get_language_by_name("el")), do: Languages.create_language(%{name: "el"})

    draft = ingredient_fixture(%{name: "Gate draft cheese"})
    live = ingredient_fixture(%{name: "Gate live cheese"})

    translate(draft, "πρόχειρο τυρί πύλης", "ai_draft")
    translate(live, "ελεγμένο τυρί πύλης", "verified")

    %{draft: draft, live: live}
  end

  defp translate(ingredient, name, status) do
    Repo.insert!(%IngredientTranslation{
      ingredient_id: ingredient.id,
      language_name: "el",
      name: name,
      status: status
    })
  end

  test "display names skip drafts", %{draft: draft, live: live} do
    names = Localization.ingredient_display_names([draft.id, live.id], "el")

    assert names == %{live.id => "ελεγμένο τυρί πύλης"}
  end

  test "display names by base name skip drafts", %{draft: draft, live: live} do
    names = Localization.ingredient_display_names_by_name([draft.name, live.name], "el")

    assert names == %{live.name => "ελεγμένο τυρί πύλης"}
  end

  test "find_ingredient_translation/2 skips drafts", %{draft: draft, live: live} do
    assert Food.find_ingredient_translation("el", draft.id) == []
    assert Food.find_ingredient_translation("el", live.id) == ["ελεγμένο τυρί πύλης"]
  end

  test "Greek search does not match a draft name", %{draft: draft, live: live} do
    ids = "τυρί πύλης" |> IngredientSearch.search_in_language("el") |> Enum.map(& &1.id)

    assert live.id in ids
    refute draft.id in ids
  end

  test "a draft becomes visible once verified", %{draft: draft} do
    Repo.update_all(
      from(t in IngredientTranslation, where: t.ingredient_id == ^draft.id),
      set: [status: "verified"]
    )

    assert Food.find_ingredient_translation("el", draft.id) == ["πρόχειρο τυρί πύλης"]
  end

  test "an admin save verifies the row, replacing a draft", %{draft: draft} do
    assert {:ok, _} = Food.upsert_ingredient_translation(draft.id, "el", "τυρί πύλης")

    row = Repo.get_by!(IngredientTranslation, ingredient_id: draft.id, language_name: "el")
    assert row.status == "verified"
    assert row.verified_at
    assert Food.find_ingredient_translation("el", draft.id) == ["τυρί πύλης"]
  end
end
