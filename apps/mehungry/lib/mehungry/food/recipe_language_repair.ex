defmodule Mehungry.Food.RecipeLanguageRepair do
  @moduledoc """
  One-off repair for recipes saved with the wrong source language.

  Until the source language was detected from the text
  (`Mehungry.Languages.Detection`), a recipe was tagged with the UI language of
  whoever saved it. A recipe written in Greek from the English UI was therefore
  tagged English, AI-"translated" into Greek (its own language), and never
  translated into English.

  `mismatches/0` lists such recipes without changing anything. `repair_all/0`
  fixes each one: corrects `recipes.language_name`, deletes the translation rows
  in the recipe's real language, and queues the translation that was never made.
  Run from `/professional/recipes`.
  """

  import Ecto.Query

  alias Mehungry.Food.Recipe
  alias Mehungry.Food.Recipes
  alias Mehungry.Languages.{Detection, Locale}
  alias Mehungry.Repo

  # Same key Mehungry.Food.Recipes caches under.
  @cache_key_ns Mehungry.Food

  @doc """
  Recipes whose text is written in a different locale than their tag says, as
  `%{id, title, language_name, detected}` maps. Recipes with too little text to
  judge are left out. Read-only.
  """
  def mismatches do
    from(r in Recipe,
      order_by: r.id,
      select: %{
        id: r.id,
        title: r.title,
        description: r.description,
        steps: r.steps,
        language_name: r.language_name
      }
    )
    |> Repo.all()
    |> Enum.flat_map(fn recipe ->
      detected = Detection.recipe_locale(recipe)

      if detected && detected != Locale.locale_of(recipe.language_name) do
        [
          %{
            id: recipe.id,
            title: recipe.title,
            language_name: recipe.language_name,
            detected: detected
          }
        ]
      else
        []
      end
    end)
  end

  @doc """
  Repairs every recipe returned by `mismatches/0`. Returns
  `%{repaired: n, translations_deleted: n, translations_queued: n}`.

  Each repaired recipe costs one AI translation (queued, not run inline).
  """
  def repair_all do
    Enum.reduce(
      mismatches(),
      %{repaired: 0, translations_deleted: 0, translations_queued: 0},
      fn mismatch, acc ->
        code = Recipes.source_language_code(mismatch.detected)

        # Tag only: no nutrient / embedding / meal-role jobs need to re-run.
        from(r in Recipe, where: r.id == ^mismatch.id)
        |> Repo.update_all(set: [language_name: code])

        deleted = Recipes.delete_recipe_translations_in(mismatch.id, mismatch.detected)
        Cachex.del(:recipes_cache, {@cache_key_ns, mismatch.id})

        Recipes.enqueue_recipe_translations(%Recipe{id: mismatch.id, language_name: code})

        %{
          acc
          | repaired: acc.repaired + 1,
            translations_deleted: acc.translations_deleted + deleted,
            translations_queued: acc.translations_queued + length(Locale.locales()) - 1
        }
      end
    )
  end
end
