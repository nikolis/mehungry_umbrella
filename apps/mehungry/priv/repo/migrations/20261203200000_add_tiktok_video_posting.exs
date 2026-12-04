defmodule Mehungry.Repo.Migrations.AddTiktokVideoPosting do
  use Ecto.Migration

  def change do
    # The connected TikTok account, like `pinterest_token`.
    alter table(:users) do
      add :tiktok_token, :map, default: %{}
    end

    # What the person chose for this one post where a network asks (TikTok:
    # who can see it, comments / duet / stitch, commercial disclosure).
    alter table(:social_video_post_attempts) do
      add :options, :map, default: %{}
    end
  end
end
