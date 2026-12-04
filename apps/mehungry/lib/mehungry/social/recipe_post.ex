defmodule Mehungry.Social.RecipePost do
  @moduledoc """
  One post of a person's own recipe to a social network, with the statistics
  last read for it. See `Mehungry.Social.RecipePosts`.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @platforms ~w(facebook instagram pinterest tiktok)
  @stat_keys ~w(likes comments shares saves reach views clicks)

  schema "recipe_social_posts" do
    belongs_to :user, Mehungry.Accounts.User
    belongs_to :recipe, Mehungry.Food.Recipe
    field :platform, :string
    field :remote_id, :string
    # "image" or "video" (an insight video, posted as a Reel / video pin).
    field :media_type, :string, default: "image"
    field :target_id, :string
    field :target_name, :string
    field :permalink, :string
    field :posted_at, :utc_datetime
    field :stats, :map, default: %{}
    field :stats_fetched_at, :utc_datetime
    field :stats_error, :string

    timestamps()
  end

  @doc "The statistic names a post's `stats` map may carry."
  def stat_keys, do: @stat_keys

  def changeset(post, attrs) do
    post
    |> cast(attrs, [
      :user_id,
      :recipe_id,
      :platform,
      :remote_id,
      :media_type,
      :target_id,
      :target_name,
      :permalink,
      :posted_at
    ])
    |> validate_required([:user_id, :recipe_id, :platform, :remote_id, :posted_at])
    |> validate_inclusion(:platform, @platforms)
    |> validate_inclusion(:media_type, ~w(image video))
    |> unique_constraint([:platform, :remote_id])
    |> foreign_key_constraint(:user_id)
    |> foreign_key_constraint(:recipe_id)
  end

  def stats_changeset(post, attrs) do
    post
    |> cast(attrs, [:stats, :permalink, :stats_fetched_at, :stats_error])
    |> update_change(:stats, &Map.take(&1 || %{}, @stat_keys))
  end
end
