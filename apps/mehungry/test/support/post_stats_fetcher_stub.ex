defmodule Mehungry.Social.PostStats.FetcherStub do
  @moduledoc """
  Test stand-in for `Mehungry.Social.PostStats.Http` (wired via
  `:social_post_stats_fetcher` in `config/test.exs`). Override per test:

      Application.put_env(:mehungry, :post_stats_stub, fn post, _user -> {:error, "boom"} end)
  """
  @behaviour Mehungry.Social.PostStats.Fetcher

  @impl true
  def fetch(post, user) do
    case Application.get_env(:mehungry, :post_stats_stub) do
      nil -> {:ok, %{stats: %{"likes" => 3, "comments" => 1}, permalink: "https://example.com/p"}}
      fun -> fun.(post, user)
    end
  end
end
