defmodule Mehungry.ObanWorkers.ClientAccessLogPurgeWorker do
  @moduledoc """
  Daily retention sweep for the client-file access log (outside review D-8):
  deletes rows older than 24 months (`Mehungry.Professionals.AccessLog.purge_expired/1`).
  Idempotent; scheduled in `config/config.exs`.
  """
  use Oban.Worker, queue: :default, max_attempts: 3

  require Logger

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    count = Mehungry.Professionals.AccessLog.purge_expired()

    if count > 0,
      do: Logger.info("ClientAccessLogPurgeWorker: purged #{count} expired rows")

    :ok
  end
end
