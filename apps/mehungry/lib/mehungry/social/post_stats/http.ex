defmodule Mehungry.Social.PostStats.Http do
  @moduledoc """
  The real `Mehungry.Social.PostStats.Fetcher`: Graph API for Facebook Page
  posts and Instagram media, Pinterest v5 for pins.

  Every number is asked for on its own and left out when refused, so a missing
  permission (`instagram_manage_insights`, `read_insights`), a retired metric or
  a Page too small for insights degrades to the counts that are available
  instead of failing the whole read.

  | Network   | Counts (always)             | Insights (when granted)            |
  |-----------|-----------------------------|------------------------------------|
  | Facebook  | reactions, comments, shares | reach, views                       |
  | Instagram | likes, comments             | reach, saves, shares, views        |
  | Pinterest | reactions, comments         | impressions (views), saves, clicks |
  """

  @behaviour Mehungry.Social.PostStats.Fetcher

  alias Mehungry.Social.Pinterest

  @graph "https://graph.facebook.com/v21.0"
  @instagram_graph "https://graph.instagram.com/v21.0"
  @timeout_ms 15_000

  # {our key, Graph metric names tried in order — the first that answers wins}
  @facebook_insights [
    {"reach", ["post_impressions_unique", "post_total_media_view_unique"]},
    {"views", ["post_media_view", "post_impressions"]}
  ]
  # A Reel's views are its plays, where Facebook reports them.
  @facebook_video_insights [
    {"reach", ["post_impressions_unique", "post_total_media_view_unique"]},
    {"views", ["post_video_views", "post_media_view", "post_impressions"]}
  ]
  @instagram_insights [
    {"reach", ["reach"]},
    {"saves", ["saved"]},
    {"shares", ["shares"]},
    {"views", ["views"]}
  ]

  @impl true
  def fetch(%{platform: "facebook"} = post, user) do
    fields =
      "permalink_url,shares,reactions.summary(total_count).limit(0),comments.summary(total_count).limit(0)"

    with {:ok, token} <- facebook_page_token(user, post.target_id),
         {:ok, node} <- get("#{@graph}/#{post.remote_id}", token, %{"fields" => fields}) do
      counts =
        compact(%{
          "likes" => get_in(node, ["reactions", "summary", "total_count"]),
          "comments" => get_in(node, ["comments", "summary", "total_count"]),
          "shares" => get_in(node, ["shares", "count"]) || 0
        })

      spec =
        if Map.get(post, :media_type) == "video",
          do: @facebook_video_insights,
          else: @facebook_insights

      insights = insights("#{@graph}/#{post.remote_id}/insights", token, spec)
      {:ok, %{stats: Map.merge(counts, insights), permalink: node["permalink_url"]}}
    end
  end

  def fetch(%{platform: "instagram"} = post, user) do
    token = user.instagram_token || %{}
    base = if token["via"] == "facebook", do: @graph, else: @instagram_graph

    with {:ok, access_token} <- present(token["access_token"]),
         {:ok, node} <-
           get("#{base}/#{post.remote_id}", access_token, %{
             "fields" => "like_count,comments_count,permalink"
           }) do
      counts = compact(%{"likes" => node["like_count"], "comments" => node["comments_count"]})
      insights = insights("#{base}/#{post.remote_id}/insights", access_token, @instagram_insights)
      {:ok, %{stats: Map.merge(counts, insights), permalink: node["permalink"]}}
    end
  end

  def fetch(%{platform: "pinterest"} = post, user) do
    with {:ok, metrics} <- Pinterest.pin_analytics(user, post.remote_id) do
      stats =
        compact(%{
          "likes" => metrics["TOTAL_REACTIONS"],
          "comments" => metrics["TOTAL_COMMENTS"],
          "views" => metrics["IMPRESSION"],
          "saves" => metrics["SAVE"],
          "clicks" => sum([metrics["PIN_CLICK"], metrics["OUTBOUND_CLICK"]])
        })

      {:ok, %{stats: stats, permalink: "https://www.pinterest.com/pin/#{post.remote_id}/"}}
    end
  end

  # No numbers are read for TikTok: that needs a further permission
  # (`video.list`) the app does not ask for.
  def fetch(%{platform: "tiktok"} = post, _user),
    do: {:ok, %{stats: %{}, permalink: post.permalink}}

  def fetch(_post, _user), do: {:error, :unknown_platform}

  # The Page token the post was made with; any stored Page as a fallback.
  defp facebook_page_token(user, page_id) do
    pages = for %{} = page <- Map.values(user.facebook_token || %{}), do: page
    page = Enum.find(pages, &(&1["id"] == page_id)) || List.first(pages)

    case page do
      %{"access_token" => token} when is_binary(token) -> {:ok, token}
      _ -> {:error, :not_connected}
    end
  end

  defp present(token) when is_binary(token) and token != "", do: {:ok, token}
  defp present(_token), do: {:error, :not_connected}

  defp insights(url, token, spec) do
    for {key, metrics} <- spec, value = first_metric(url, token, metrics), into: %{} do
      {key, value}
    end
  end

  defp first_metric(url, token, metrics) do
    Enum.find_value(metrics, fn metric ->
      case get(url, token, %{"metric" => metric}) do
        {:ok, %{"data" => [entry | _]}} -> metric_value(entry)
        _ -> nil
      end
    end)
  end

  # Insights come back as `values: [%{value: n}]` (lifetime) or `total_value`.
  defp metric_value(%{"total_value" => %{"value" => value}}) when is_number(value), do: value

  defp metric_value(%{"values" => values}) when is_list(values) do
    case List.last(values) do
      %{"value" => value} when is_number(value) -> value
      _ -> nil
    end
  end

  defp metric_value(_entry), do: nil

  defp get(url, token, params) do
    opts = [params: Map.put(params, "access_token", token), recv_timeout: @timeout_ms]

    case HTTPoison.get(url, [{"Accept", "application/json"}], opts) do
      {:ok, %HTTPoison.Response{status_code: 200, body: body}} ->
        Jason.decode(body)

      {:ok, %HTTPoison.Response{status_code: status, body: body}} ->
        {:error, "HTTP #{status}: #{String.slice(body, 0, 300)}"}

      {:error, %HTTPoison.Error{reason: reason}} ->
        {:error, "transport error: #{inspect(reason)}"}
    end
  end

  defp compact(map), do: for({k, v} <- map, is_number(v), into: %{}, do: {k, v})

  defp sum(values) do
    case Enum.filter(values, &is_number/1) do
      [] -> nil
      numbers -> Enum.sum(numbers)
    end
  end
end
