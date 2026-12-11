defmodule MehungryWeb.IngredientSearchFns do
  @moduledoc """
  Shared, locale-aware closures for the ingredient picker (`SelectComponentDeep`).

  Every ingredient picker — recipe creation and the calendar meal form — needs
  the same behaviour: the search matches whichever language the person types in
  (Greek letters → Greek translations, otherwise English base names — see
  `IngredientSearch.search_any_language/3`), and results are labelled/resolved
  in the UI locale. So nobody has to switch the app's language just to find an
  ingredient. Keeping that in one place means a new picker gets it for free.

  Returns `%{item_fn, label_fn, get_by_id_fn, icon_fn, detail_fn}`:
    * `item_fn.(term)` — search function feeding the dropdown
    * `label_fn.(item)` — how a result/selection is displayed
    * `get_by_id_fn.(id)` — resolves a selected id back to an item (name overlaid
      with its Greek translation in `"el"`)
    * `icon_fn.(items)` — a `%{id => emoji}` map for the result set, species-aware
      and locale-independent (derived from the English base name — see
      `Mehungry.Food.ingredient_icons/1`)
    * `detail_fn.(items)` — a `%{id => "100 g: kcal · P · C · F"}` map for the
      result set (`Mehungry.Food.ingredient_macros_per_100g/1`)
  """

  alias Mehungry.Food
  alias Mehungry.Food.IngredientSearch

  @doc """
  Build the picker closures for `language` (e.g. "en"/"el"), scoped to `owner_id`
  so a user's own ingredients are included.
  """
  def search_fns(language, owner_id)

  def search_fns("el", owner_id) do
    %{
      item_fn: fn term -> IngredientSearch.search_any_language(term, "el", owner_id) end,
      label_fn: fn item -> item.name end,
      # The same Greek name the grid, the printout and the client's calendar
      # show (curated kitchen name, else the translation — 9-C), so the name
      # picked in the list stays after the pick.
      get_by_id_fn: fn id ->
        ingredient = Food.get_ingredient!(id)

        case Food.workspace_ingredient_names([id], "el") do
          %{^id => greek_name} -> %{ingredient | name: greek_name}
          _ -> ingredient
        end
      end,
      icon_fn: &icon_map/1,
      detail_fn: &detail_map/1
    }
  end

  def search_fns(_language, owner_id) do
    %{
      item_fn: fn term -> IngredientSearch.search_any_language(term, "en", owner_id) end,
      label_fn: fn item -> Mehungry.Utils.remove_parenthesis(item.name) end,
      get_by_id_fn: &Food.get_ingredient!/1,
      icon_fn: &icon_map/1,
      detail_fn: &detail_map/1
    }
  end

  # `%{ingredient_id => "100 g: 654 kcal · P 15 g · C 14 g · F 65 g"}` for a
  # result set, one batched lookup (`Food.ingredient_macros_per_100g/1`), so a
  # nutritionist sees energy and macros while choosing a food.
  defp detail_map(items) do
    items
    |> Enum.map(& &1.id)
    |> Food.ingredient_macros_per_100g()
    |> Map.new(fn {id, m} ->
      {id,
       Gettext.gettext(MehungryWeb.Gettext, "100 g") <>
         ": " <>
         Gettext.gettext(MehungryWeb.Gettext, "%{kcal} kcal", kcal: m.kcal) <>
         " · " <> MehungryWeb.CalendarLive.Components.macro_text(m)}
    end)
  end

  # `%{ingredient_id => emoji}` for a result set. Works for both locales because
  # the emoji is resolved from each ingredient's id (English base name / species
  # override), not from the display label — see `Mehungry.Food.ingredient_icons/1`.
  defp icon_map(items), do: Food.ingredient_icons(Enum.map(items, & &1.id))
end
