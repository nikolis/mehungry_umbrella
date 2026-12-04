defmodule Mehungry.Social.VideoPostAttempt do
  @moduledoc """
  One attempt to post a recipe's insight video to one destination on a social
  network (`social_video_post_attempts`). See `Mehungry.Social.VideoPosts`.

  `status`: `"pending"` (queued) → `"posting"` (the job is running) →
  `"posted"` (with `recipe_social_post_id`) or `"failed"` (with `error`, in
  words a person can read).
  """
  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(pending posting posted failed)

  schema "social_video_post_attempts" do
    belongs_to :user, Mehungry.Accounts.User
    belongs_to :recipe, Mehungry.Food.Recipe
    belongs_to :video, Mehungry.InsightVideo.Video
    belongs_to :recipe_social_post, Mehungry.Social.RecipePost
    field :platform, :string
    field :target_id, :string
    field :target_name, :string
    # The author's edited text; nil posts the generated caption.
    field :text, :string
    # What the person chose for this post, where the network asks (TikTok:
    # `Mehungry.Social.TikTok.PostSettings`).
    field :options, :map, default: %{}
    field :status, :string, default: "pending"
    field :error, :string

    timestamps()
  end

  def changeset(attempt, attrs) do
    attempt
    |> cast(attrs, [
      :user_id,
      :recipe_id,
      :video_id,
      :recipe_social_post_id,
      :platform,
      :target_id,
      :target_name,
      :text,
      :options,
      :status,
      :error
    ])
    |> validate_required([:user_id, :recipe_id, :video_id, :platform, :status])
    |> validate_inclusion(:status, @statuses)
    |> foreign_key_constraint(:video_id)
  end
end
