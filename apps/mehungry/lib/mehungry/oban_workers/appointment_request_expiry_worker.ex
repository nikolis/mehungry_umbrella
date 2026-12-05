defmodule Mehungry.ObanWorkers.AppointmentRequestExpiryWorker do
  @moduledoc """
  Hourly sweep: booking requests a nutritionist never answered expire after 48
  hours, or as soon as their time has passed — declined, any card hold
  released, and the client told it lapsed with a link to pick another time
  (`Professionals.expire_unanswered_requests/1`, worklist P1-11). Idempotent:
  an expired request is no longer `requested`, so it is never picked up twice.
  """
  use Oban.Worker, queue: :default, max_attempts: 3

  require Logger

  alias Mehungry.Professionals

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    case Professionals.expire_unanswered_requests() do
      [] ->
        :ok

      expired ->
        Logger.info("AppointmentRequestExpiryWorker: expired #{length(expired)} request(s)")
    end

    :ok
  end
end
