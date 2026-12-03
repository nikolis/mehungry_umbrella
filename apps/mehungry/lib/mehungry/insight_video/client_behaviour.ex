defmodule Mehungry.InsightVideo.ClientBehaviour do
  @moduledoc """
  Contract for the external insight-video render service
  (`scripts/insight_video/server.mjs`), so tests can swap in a stub through the
  `:insight_video_client` app config key.
  """

  @doc """
  Render `card` to a video. Returns `{:ok, mp4_binary}` on a 200,
  `{:error, {:invalid, body}}` on a 422 (the service refused the card),
  `{:error, {:rate_limited, seconds}}` on a 429 (it is already rendering; the
  worker snoozes `seconds`), or `{:error, reason}` on any other HTTP or network
  failure.
  """
  @callback render(card :: map()) :: {:ok, binary()} | {:error, term()}

  @doc "Liveness probe: `:ok` when the service answers `GET /health`."
  @callback reachable?() :: :ok | {:error, term()}
end
