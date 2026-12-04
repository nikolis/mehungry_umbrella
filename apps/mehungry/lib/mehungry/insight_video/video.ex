defmodule Mehungry.InsightVideo.Video do
  @moduledoc """
  An animated insight video rendered for a recipe (`recipe_insight_videos`): the
  stored MP4's public URL, the headline it shows, and the recipe cover it was
  made from. `plain_video_url` is the same video without the m3hungry mark, for
  networks that do not allow it (nil on videos made before it existed). A recipe may have several over time; the newest is the current one.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias Mehungry.Food.Recipe

  schema "recipe_insight_videos" do
    field :video_url, :string
    field :plain_video_url, :string
    field :source_image_url, :string
    field :headline, :string

    belongs_to :recipe, Recipe

    timestamps(updated_at: false)
  end

  def changeset(video, attrs) do
    video
    |> cast(attrs, [:recipe_id, :video_url, :plain_video_url, :source_image_url, :headline])
    |> validate_required([:recipe_id, :video_url])
    |> foreign_key_constraint(:recipe_id)
  end
end
