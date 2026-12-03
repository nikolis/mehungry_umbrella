defmodule Mehungry.Repo.Migrations.CreateRecipeInsightVideos do
  use Ecto.Migration

  # One row per animated insight video rendered for a recipe (see
  # Mehungry.InsightVideo). `source_image_url` is the recipe cover it was made
  # from, so a video made from an earlier cover can be told apart.
  def change do
    create table(:recipe_insight_videos) do
      add :recipe_id, references(:recipes, on_delete: :delete_all), null: false
      add :video_url, :text, null: false
      add :source_image_url, :text
      add :headline, :string

      timestamps(updated_at: false)
    end

    create index(:recipe_insight_videos, [:recipe_id])
  end
end
