defmodule MehungryWeb.RecipeVideoDownloadController do
  @moduledoc """
  Downloads a recipe's insight video (`Mehungry.InsightVideo.current_video/1`)
  from the Created tab's posting ledger, so a content creator can post it by
  hand to a network that is not connected. Open to the people video posting is
  on for (`Mehungry.Social.video_posting_enabled?/1`) and only for their own or
  their recipe partners' recipes (`Mehungry.Accounts.RecipePartners`).

  `?plain=1` gives the version without the m3hungry mark
  (`recipe_insight_videos.plain_video_url`). The file itself is not proxied: the
  person is redirected to the stored MP4, asked for as an attachment.
  """
  use MehungryWeb, :controller

  alias Mehungry.Accounts.RecipePartners
  alias Mehungry.Food.Recipe
  alias Mehungry.{InsightVideo, Repo, Social}

  def show(conn, %{"id" => id} = params) do
    user = conn.assigns.current_user

    with {recipe_id, ""} <- Integer.parse(id),
         %Recipe{} = recipe <- Repo.get(Recipe, recipe_id),
         true <- Social.video_posting_enabled?(user),
         true <- RecipePartners.partner?(recipe.user_id, user),
         %{} = video <- InsightVideo.current_video(recipe),
         url when is_binary(url) <- video_url(video, params["plain"] == "1") do
      redirect(conn, external: attachment_url(url, filename(recipe, params["plain"] == "1")))
    else
      _ ->
        conn
        |> put_flash(:error, gettext("There is no video to download for this recipe."))
        |> redirect(to: "/profile?tab=created")
    end
  end

  defp video_url(video, true), do: present(video.plain_video_url)
  defp video_url(video, false), do: present(video.video_url)

  defp present(url) when is_binary(url) and url != "", do: url
  defp present(_url), do: nil

  # Supabase Storage serves a public object as an attachment, under the given
  # name, when asked with `?download=<name>`.
  defp attachment_url(url, filename) do
    if String.contains?(url, "/storage/v1/object/public/") do
      uri = URI.parse(url)
      query = URI.decode_query(uri.query || "") |> Map.put("download", filename)
      URI.to_string(%{uri | query: URI.encode_query(query)})
    else
      url
    end
  end

  defp filename(recipe, plain?) do
    slug =
      (recipe.title || "recipe")
      |> String.downcase()
      |> String.replace(~r/[^\p{L}\p{N}]+/u, "-")
      |> String.trim("-")
      |> String.slice(0, 60)

    slug = if slug == "", do: "recipe-#{recipe.id}", else: slug
    if plain?, do: "#{slug}-no-logo.mp4", else: "#{slug}.mp4"
  end
end
