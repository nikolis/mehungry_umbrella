defmodule Mehungry.Repo.Migrations.CreateRecipeSocialPosts do
  use Ecto.Migration

  # One row per post a person makes of their own recipe to a social network
  # (see Mehungry.Social.RecipePosts). `remote_id` is the network's id for the
  # post (Facebook post id, Instagram media id, Pinterest pin id) — what the
  # statistics are read by; `target_*` is the Page / account / board it went to.
  # `stats` holds whichever of likes/comments/shares/saves/reach/views/clicks
  # the network returned at `stats_fetched_at`.
  def change do
    create table(:recipe_social_posts) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :recipe_id, references(:recipes, on_delete: :delete_all), null: false
      add :platform, :string, null: false
      add :remote_id, :string, null: false
      add :target_id, :string
      add :target_name, :string
      add :permalink, :text
      add :posted_at, :utc_datetime, null: false
      add :stats, :map, null: false, default: %{}
      add :stats_fetched_at, :utc_datetime
      add :stats_error, :text

      timestamps()
    end

    create index(:recipe_social_posts, [:recipe_id])
    create index(:recipe_social_posts, [:user_id])
    create unique_index(:recipe_social_posts, [:platform, :remote_id])
  end
end
