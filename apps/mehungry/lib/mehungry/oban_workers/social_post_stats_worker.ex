defmodule Mehungry.ObanWorkers.SocialPostStatsWorker do
  @moduledoc """
  Refreshes the statistics of one person's recorded social posts
  (`Mehungry.Social.RecipePosts.stale_for_user/2` → `Mehungry.Social.PostStats.refresh/2`),
  then announces the change on PubSub so an open profile updates.

  One job per person on `:default`. Enqueued when the person opens their
  Created tab, after each post, and by the tab's Refresh control (`force: true`
  re-reads every recent post rather than only stale ones).
  """
  use Oban.Worker, queue: :default, max_attempts: 2

  alias Mehungry.Accounts
  alias Mehungry.Social.PostStats
  alias Mehungry.Social.RecipePosts

  @stale_after_minutes 30

  @doc """
  Enqueues a refresh for `user_id`. Repeated requests collapse: one job per
  10 minutes normally, per 30 seconds when forced.
  """
  def enqueue(user_id, opts \\ []) do
    force = Keyword.get(opts, :force, false)

    %{"user_id" => user_id, "force" => force}
    |> new(unique: [period: if(force, do: 30, else: 600), keys: [:user_id, :force]])
    |> Oban.insert()
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"user_id" => user_id} = args}) do
    max_age = if args["force"], do: 0, else: @stale_after_minutes

    case RecipePosts.stale_for_user(user_id, max_age) do
      [] ->
        :ok

      posts ->
        user = Accounts.get_user!(user_id)
        Enum.each(posts, &PostStats.refresh(&1, user))
        RecipePosts.broadcast_updated(user_id)
        :ok
    end
  end
end
