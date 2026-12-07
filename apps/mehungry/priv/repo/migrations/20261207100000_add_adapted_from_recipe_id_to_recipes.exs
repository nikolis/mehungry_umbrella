defmodule Mehungry.Repo.Migrations.AddAdaptedFromRecipeIdToRecipes do
  use Ecto.Migration

  # A recipe saved from the macro adapter (Food.MacroAdapter) points back at
  # the recipe it was adapted from, so the copy can credit "Adapted from …".
  # `meal_only` marks a copy a nutritionist made for one of a client's calendar
  # meals: it lives on that meal and is left out of every recipe list.
  def change do
    alter table(:recipes) do
      add :adapted_from_recipe_id, references(:recipes, on_delete: :nilify_all)
      add :meal_only, :boolean, null: false, default: false
    end

    create index(:recipes, [:adapted_from_recipe_id])
  end
end
