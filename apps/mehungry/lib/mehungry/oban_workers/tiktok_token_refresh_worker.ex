defmodule Mehungry.ObanWorkers.TikTokTokenRefreshWorker do
  @moduledoc """
  Daily cron (01:15 UTC) that keeps connected TikTok accounts from lapsing.

  A TikTok access token lives two hours and is refreshed whenever it is needed
  (`Mehungry.Social.TikTok`), so this job is not about access tokens. It is
  about the **refresh** token, which runs out after some months: an account
  nobody posted from in that time would silently disconnect. A token whose
  refresh token ends within the window is exchanged, which gives it a new one.

  Per-user failures are logged but never fail the job: one bad account must not
  re-run the refresh for the healthy ones via Oban retries.
  """

  use Oban.Worker, queue: :default, max_attempts: 3, unique: [period: 3600]

  require Logger

  alias Mehungry.Social.TikTok
  alias Mehungry.Social.TikTok.Token

  @refresh_window_days 30

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    TikTok.list_users_with_tokens()
    |> Enum.filter(fn user ->
      token = user.tiktok_token || %{}
      Token.refreshable?(token) and Token.refresh_due?(token, @refresh_window_days)
    end)
    |> Enum.each(fn user ->
      case TikTok.refresh_user_token(user) do
        {:ok, _user} ->
          Logger.info("[TikTok] refreshed token for user #{user.id}")

        {:error, reason} ->
          Logger.error("[TikTok] token refresh failed for user #{user.id}: #{inspect(reason)}")
      end
    end)

    :ok
  end
end
