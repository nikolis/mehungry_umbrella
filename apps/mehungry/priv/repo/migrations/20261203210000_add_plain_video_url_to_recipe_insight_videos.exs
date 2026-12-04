defmodule Mehungry.Repo.Migrations.AddPlainVideoUrlToRecipeInsightVideos do
  use Ecto.Migration

  def change do
    # The same video without the m3hungry mark, for networks that do not allow
    # an app to put its own branding on what it posts (TikTok). Nil on videos
    # made before this existed.
    alter table(:recipe_insight_videos) do
      add :plain_video_url, :text
    end
  end
end
