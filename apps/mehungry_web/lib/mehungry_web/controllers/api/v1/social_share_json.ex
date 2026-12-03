defmodule MehungryWeb.Api.V1.SocialShareJSON do
  @moduledoc """
  Serializers for the share dialog (spec §21), over
  `Mehungry.Social.ShareDialog`'s answers.
  """
  import MehungryWeb.Api.V1.JSON.Helpers

  @doc "The dialog as it opens: `ShareDialog.targets/2` + `ShareDialog.preview/3`."
  def show(platform, targets, preview) do
    data(%{
      platform: platform,
      connection: to_string(targets.connection),
      connect_url: connect_url(),
      mode: to_string(targets.mode),
      targets: Enum.map(targets.targets, &target/1),
      selected: targets.selected,
      images: images(preview.images),
      preview: preview(preview)
    })
  end

  @doc "One destination: a Facebook Page, an Instagram account or a Pinterest board."
  def target(target), do: Map.take(target, [:id, :name, :meta, :thumb])

  @doc "The post as it will be sent (`ShareDialog.preview/3`)."
  def preview(%{preview: post} = preview) do
    %{
      image: to_string(preview.image),
      image_url: preview.image_url,
      title: post.title,
      text: post.text,
      generated_text: preview.generated_text,
      link: post.link,
      length: post.length,
      limit: post.limit,
      edited: preview.edited?,
      credit_note: preview.credit_note
    }
  end

  @doc "How a post went, per destination (`ShareDialog.post/4`)."
  def results(platform, results) do
    data(%{
      platform: platform,
      posted: Enum.count(results, & &1.ok),
      failed: Enum.count(results, &(not &1.ok)),
      results: Enum.map(results, &Map.take(&1, [:name, :ok, :message]))
    })
  end

  @doc """
  The caller's networks and their posting state per recipe
  (`RecipePosts.latest_by_recipe/1`; nil while post tracking is off for them).
  """
  def posts(platforms, by_recipe) do
    recipes =
      (by_recipe || %{})
      |> Enum.sort_by(fn {recipe_id, _latest} -> recipe_id end, :desc)
      |> Enum.map(fn {recipe_id, latest} ->
        %{recipe_id: recipe_id, posts: Enum.map(latest, &post/1)}
      end)

    data(%{
      enabled: by_recipe != nil,
      connect_url: connect_url(),
      platforms: platforms,
      recipes: recipes
    })
  end

  defp post(%{post: post, count: count}) do
    %{
      platform: post.platform,
      media_type: post.media_type,
      target_name: post.target_name,
      permalink: post.permalink,
      posted_at: utc(post.posted_at),
      count: count,
      stats: post.stats || %{}
    }
  end

  defp images(images) do
    %{
      cover: images.cover,
      graphic: images.graphic,
      graphic_current: images.graphic_current?,
      default: to_string(images.default)
    }
  end

  # Accounts are connected on the website (a browser OAuth flow); the app opens
  # this page when the connection is missing or has expired.
  defp connect_url, do: MehungryWeb.Endpoint.url() <> "/profile?tab=connected_accounts"
end
