defmodule Mehungry.ObanWorkers.SocialVideoPostWorker do
  @moduledoc """
  Posts one recipe insight video to one social-network destination
  (`Mehungry.Social.VideoPosts.run/1`), waiting while the network processes the
  video.

  **Never retried** (`max_attempts: 1`): a job that dies after the network
  accepted the post would post it a second time. The outcome is on the
  `VideoPostAttempt` row either way; an attempt whose job died is reported as
  "unknown" (`VideoPosts.state/1`).
  """

  use Oban.Worker, queue: :default, max_attempts: 1

  alias Mehungry.Social.VideoPosts

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"attempt_id" => attempt_id}}) do
    VideoPosts.run(attempt_id)
    :ok
  end

  # Longer than the slowest network's wait (Pinterest: download, upload, then up
  # to eight minutes of processing).
  @impl Oban.Worker
  def timeout(_job), do: :timer.minutes(15)
end
