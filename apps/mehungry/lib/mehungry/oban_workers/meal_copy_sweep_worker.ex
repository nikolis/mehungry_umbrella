defmodule Mehungry.ObanWorkers.MealCopySweepWorker do
  @moduledoc """
  Daily: deletes macro-adapted `meal_only` recipe copies that no calendar meal
  or pending draft uses any more (`Food.sweep_unused_meal_copies/1`), so hidden
  copies never pile up in a client's account. Cron in `config/config.exs`.
  """
  use Oban.Worker, queue: :default, max_attempts: 3

  require Logger

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    deleted = Mehungry.Food.sweep_unused_meal_copies()
    if deleted > 0, do: Logger.info("MealCopySweepWorker: deleted #{deleted} unused meal copies")
    :ok
  end
end
