defmodule Mehungry.Repo.Migrations.AddNutrientCoverageToRecipes do
  use Ecto.Migration

  # The share of a recipe's grams that comes from ingredients with nutrient data
  # (0.0..1.0), written with `nutrients`/`badges` by Recipes.put_nutrient_info/2.
  # Nil until the recipe is next recomputed. Food.NutritionTags reads it to gate
  # the #high-protein / #high-fiber / #low-carb hashtags.
  def change do
    alter table(:recipes) do
      add :nutrient_coverage, :float
    end
  end
end
