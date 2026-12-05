defmodule Mehungry.Social.RecipePosts do
  @moduledoc """
  The record of where a person's own recipes were posted
  (`Mehungry.Social.RecipePost`) and how those posts are doing.

  Rows are written by `Mehungry.Social.share_recipe/4` for every successful
  post; statistics are filled in by `Mehungry.Social.PostStats`
  (`Mehungry.ObanWorkers.SocialPostStatsWorker`). Changes are announced on
  PubSub `topic/1` as `{:social_posts_updated, user_id}`.
  """

  import Ecto.Query, warn: false

  alias Mehungry.Repo
  alias Mehungry.Social.RecipePost

  # Networks stop moving the numbers of an old post; don't keep asking.
  @refresh_window_days 90

  # `stats` keys (RecipePost.stat_keys/0) → the keys of `totals/1`.
  @stat_atoms %{
    "likes" => :likes,
    "comments" => :comments,
    "shares" => :shares,
    "saves" => :saves,
    "reach" => :reach,
    "views" => :views,
    "clicks" => :clicks
  }

  @doc "PubSub topic carrying `{:social_posts_updated, user_id}`."
  def topic(user_id), do: "social_posts:#{user_id}"

  def subscribe(user_id), do: Phoenix.PubSub.subscribe(Mehungry.PubSub, topic(user_id))

  def broadcast_updated(user_id) do
    Phoenix.PubSub.broadcast(Mehungry.PubSub, topic(user_id), {:social_posts_updated, user_id})
  end

  @doc """
  Records a post. A post already recorded (same network id) is returned as is.
  """
  def record(attrs) do
    attrs = Map.put_new(attrs, :posted_at, DateTime.truncate(DateTime.utc_now(), :second))

    case %RecipePost{} |> RecipePost.changeset(attrs) |> Repo.insert() do
      {:ok, post} ->
        {:ok, post}

      {:error, %Ecto.Changeset{} = changeset} ->
        case Repo.get_by(RecipePost,
               platform: to_string(attrs[:platform]),
               remote_id: to_string(attrs[:remote_id])
             ) do
          nil -> {:error, changeset}
          existing -> {:ok, existing}
        end
    end
  end

  @doc """
  All of a person's posts, newest first. Takes one user id or a list of them
  (a person and their recipe partners, whose Created tab is shared).
  """
  def list_for_user(user_ids) when is_list(user_ids) do
    RecipePost
    |> where([p], p.user_id in ^user_ids)
    |> order_by([p], desc: p.posted_at, desc: p.id)
    |> Repo.all()
  end

  def list_for_user(user_id), do: list_for_user([user_id])

  @doc "A person's posts grouped by recipe: `%{recipe_id => [post]}`, newest first."
  def by_recipe(user_id), do: user_id |> list_for_user() |> Enum.group_by(& &1.recipe_id)

  @doc """
  A person's posting state per recipe, for a client that only shows whether a
  recipe was posted: `%{recipe_id => [%{post: latest, count: n}]}`, one entry
  per network the recipe was posted to (the latest post there and how many
  posts in all), networks in name order.
  """
  def latest_by_recipe(user_id) do
    user_id
    |> by_recipe()
    |> Map.new(fn {recipe_id, posts} ->
      {recipe_id,
       posts
       |> Enum.group_by(& &1.platform)
       |> Enum.sort_by(fn {platform, _posts} -> platform end)
       |> Enum.map(fn {_platform, [latest | _] = all} -> %{post: latest, count: length(all)} end)}
    end)
  end

  @doc """
  Sums over a list of posts: `%{posts:, recipes:, reach:, likes:, comments:,
  shares:, saves:, views:, clicks:, refreshed_at:}`. A statistic no post
  carries is `nil` (unknown), not 0.
  """
  def totals(posts) do
    sums =
      Map.new(Map.keys(@stat_atoms), fn key ->
        values = for %{stats: %{^key => v}} <- posts, is_number(v), do: v
        {@stat_atoms[key], if(values == [], do: nil, else: Enum.sum(values))}
      end)

    refreshed_at =
      posts
      |> Enum.map(& &1.stats_fetched_at)
      |> Enum.reject(&is_nil/1)
      |> Enum.max(DateTime, fn -> nil end)

    Map.merge(sums, %{
      posts: length(posts),
      recipes: posts |> Enum.map(& &1.recipe_id) |> Enum.uniq() |> length(),
      refreshed_at: refreshed_at
    })
  end

  @doc """
  The person's posts whose statistics are due a refresh: posted within the last
  #{@refresh_window_days} days and never read, or last read more than
  `max_age_minutes` ago.
  """
  def stale_for_user(user_id, max_age_minutes, now \\ DateTime.utc_now()) do
    posted_after = DateTime.add(now, -@refresh_window_days * 86_400, :second)
    read_before = DateTime.add(now, -max_age_minutes * 60, :second)

    RecipePost
    |> where([p], p.user_id == ^user_id and p.posted_at >= ^posted_after)
    |> where([p], is_nil(p.stats_fetched_at) or p.stats_fetched_at <= ^read_before)
    |> order_by([p], desc: p.posted_at)
    |> Repo.all()
  end

  @doc "Stores freshly read statistics (and the permalink when the network gave one)."
  def put_stats(%RecipePost{} = post, stats, permalink \\ nil) do
    post
    |> RecipePost.stats_changeset(%{
      stats: stats,
      permalink: permalink || post.permalink,
      stats_fetched_at: DateTime.truncate(DateTime.utc_now(), :second),
      stats_error: nil
    })
    |> Repo.update()
  end

  @doc "Notes why the statistics could not be read; the last good numbers are kept."
  def put_stats_error(%RecipePost{} = post, reason) do
    post
    |> RecipePost.stats_changeset(%{
      stats_fetched_at: DateTime.truncate(DateTime.utc_now(), :second),
      stats_error: reason |> format_reason() |> String.slice(0, 500)
    })
    |> Repo.update()
  end

  defp format_reason(reason) when is_binary(reason), do: reason
  defp format_reason(reason), do: inspect(reason)
end
