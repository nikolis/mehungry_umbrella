defmodule Mehungry.ObanWorkers.NutritionistWaitlistPurgeWorker do
  @moduledoc """
  Daily retention sweep for the nutritionist waitlist: deletes entries whose
  consent is older than 12 months (`Mehungry.NutritionistWaitlist.purge_expired/0`).
  The entries hold GDPR Art. 9 health data (what someone wants help with), so
  they must not outlive their purpose. Idempotent; scheduled in `config/config.exs`.
  """
  use Oban.Worker, queue: :default, max_attempts: 3

  require Logger

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    count = Mehungry.NutritionistWaitlist.purge_expired()

    if count > 0,
      do: Logger.info("NutritionistWaitlistPurgeWorker: purged #{count} expired entries")

    :ok
  end
end
