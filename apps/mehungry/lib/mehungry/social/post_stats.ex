defmodule Mehungry.Social.PostStats do
  @moduledoc """
  Reads how a recorded post (`Mehungry.Social.RecipePost`) is doing on its
  network and stores the numbers on the row.

  The network calls sit behind `Mehungry.Social.PostStats.Fetcher` (config key
  `:social_post_stats_fetcher`, default `Mehungry.Social.PostStats.Http`) so
  tests never hit the network.
  """

  alias Mehungry.Accounts.User
  alias Mehungry.Social.RecipePost
  alias Mehungry.Social.RecipePosts

  defmodule Fetcher do
    @moduledoc """
    Contract for reading one post's statistics.

    `stats` carries only the numbers the network returned, under the keys of
    `Mehungry.Social.RecipePost.stat_keys/0`; a number the network refuses
    (missing permission, retired metric) is simply absent.
    """
    @callback fetch(Mehungry.Social.RecipePost.t(), Mehungry.Accounts.User.t()) ::
                {:ok, %{stats: map(), permalink: String.t() | nil}} | {:error, term()}
  end

  @doc """
  Refreshes one post's statistics. A failure is noted on the row
  (`stats_error`) and the last good numbers are kept.
  """
  def refresh(%RecipePost{} = post, %User{} = user) do
    case fetcher().fetch(post, user) do
      {:ok, %{stats: stats} = result} ->
        # Keep a number the network stopped returning rather than blanking it.
        RecipePosts.put_stats(post, Map.merge(post.stats || %{}, stats), result[:permalink])

      {:error, reason} ->
        RecipePosts.put_stats_error(post, reason)
    end
  end

  defp fetcher do
    Application.get_env(:mehungry, :social_post_stats_fetcher, Mehungry.Social.PostStats.Http)
  end
end
