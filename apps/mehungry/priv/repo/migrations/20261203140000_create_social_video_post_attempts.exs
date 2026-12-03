defmodule Mehungry.Repo.Migrations.CreateSocialVideoPostAttempts do
  use Ecto.Migration

  # Posting a video takes minutes (the network processes it first), so it runs
  # as a background job. One row per attempt keeps the outcome where the person
  # can find it after the dialog is closed (see Mehungry.Social.VideoPosts).
  #
  # `recipe_social_posts.media_type` tells an image post from a video post.
  def change do
    create table(:social_video_post_attempts) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :recipe_id, references(:recipes, on_delete: :delete_all), null: false
      add :video_id, references(:recipe_insight_videos, on_delete: :delete_all), null: false
      add :recipe_social_post_id, references(:recipe_social_posts, on_delete: :nilify_all)
      add :platform, :string, null: false
      add :target_id, :string
      add :target_name, :string
      add :text, :text
      add :status, :string, null: false, default: "pending"
      add :error, :text

      timestamps()
    end

    create index(:social_video_post_attempts, [:user_id, :recipe_id, :platform])

    alter table(:recipe_social_posts) do
      add :media_type, :string, null: false, default: "image"
    end
  end
end
