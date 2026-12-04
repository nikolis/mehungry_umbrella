defmodule Mehungry.ObanWorkers.RecipeInsightVideoWorker do
  @moduledoc """
  Makes one recipe's animated insight video (`Mehungry.InsightVideo.generate/1`):
  the external render service does the work — two renders, with and without the
  m3hungry mark — and this job waits for it (a few minutes), stores the result and broadcasts it on `InsightVideo.topic/1` as
  `{:recipe_insight_video, recipe_id, {:ok, video} | {:error, reason}}`.

  The service renders one video at a time and answers 429 when busy; the job then
  snoozes for the time it was told, without using up an attempt or reporting a
  failure. One job per recipe at a time (`unique` on `recipe_id`).
  """

  use Oban.Worker,
    queue: :default,
    max_attempts: 2,
    unique: [
      keys: [:recipe_id],
      states: [:available, :scheduled, :executing, :retryable],
      period: :infinity
    ]

  require Logger

  alias Mehungry.InsightVideo

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"recipe_id" => recipe_id}}) do
    case InsightVideo.generate(recipe_id) do
      {:ok, video} ->
        broadcast(recipe_id, {:ok, video})
        :ok

      {:error, {:rate_limited, seconds}} ->
        {:snooze, seconds}

      # Nothing a retry can change: no cover photo, or the service refused the card.
      {:error, :no_image} ->
        broadcast(recipe_id, {:error, :no_image})
        {:cancel, :no_image}

      {:error, {:invalid, _body} = reason} ->
        broadcast(recipe_id, {:error, reason})
        {:cancel, reason}

      {:error, reason} ->
        Logger.warning("[InsightVideo] recipe ##{recipe_id} failed: #{inspect(reason)}")
        broadcast(recipe_id, {:error, reason})
        {:error, reason}
    end
  end

  # Longer than the client's own 10-minute wait for the service, twice (the
  # video is rendered with and without the mark); under Lifeline's 30 minutes.
  @impl Oban.Worker
  def timeout(_job), do: :timer.minutes(22)

  defp broadcast(recipe_id, result) do
    Phoenix.PubSub.broadcast(
      Mehungry.PubSub,
      InsightVideo.topic(recipe_id),
      {:recipe_insight_video, recipe_id, result}
    )
  end
end
