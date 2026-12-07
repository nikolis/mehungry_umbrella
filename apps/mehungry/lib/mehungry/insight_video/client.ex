defmodule Mehungry.InsightVideo.Client do
  @moduledoc """
  HTTP client for the insight-video render service (`POST /render`, see
  `scripts/insight_video/server.mjs`). The URL and optional bearer token come
  from `Mehungry.InsightVideo.connection/0`.

  A render is synchronous and takes a few minutes (longer for a recipe with many
  steps), so the timeout is long.
  It must stay above the service's real render time: giving up early does not
  stop the render, it only frees the job to ask again while the service is still
  busy (which the service answers with 429).
  """

  @behaviour Mehungry.InsightVideo.ClientBehaviour

  @default_timeout_ms 600_000
  # The service runs on a home line: even when up, a fresh connection can take
  # several seconds, so the up-front check waits longer than a LAN service would.
  @reachability_timeout_ms 15_000
  @default_retry_after_s 60
  @min_retry_after_s 5

  @impl true
  def render(card) when is_map(card) do
    {base_url, auth_token} = Mehungry.InsightVideo.connection()
    http_opts = [recv_timeout: timeout_ms(), timeout: timeout_ms()]
    headers = [{"content-type", "application/json"} | auth(auth_token)]

    case HTTPoison.post(base_url <> "/render", Jason.encode!(card), headers, http_opts) do
      {:ok, %{status_code: 200, body: video}} when byte_size(video) > 0 ->
        {:ok, video}

      {:ok, %{status_code: 422, body: body}} ->
        {:error, {:invalid, body}}

      {:ok, %{status_code: 429, headers: resp_headers}} ->
        {:error, {:rate_limited, retry_after_seconds(resp_headers)}}

      {:ok, %{status_code: code, body: body}} ->
        {:error, {:http, code, String.slice(to_string(body), 0, 300)}}

      {:error, %HTTPoison.Error{reason: reason}} ->
        {:error, {:network, reason}}
    end
  end

  @impl true
  def reachable? do
    {base_url, auth_token} = Mehungry.InsightVideo.connection()
    opts = [recv_timeout: @reachability_timeout_ms, timeout: @reachability_timeout_ms]

    case HTTPoison.get(base_url <> "/health", auth(auth_token), opts) do
      {:ok, %HTTPoison.Response{status_code: 200}} -> :ok
      {:ok, %HTTPoison.Response{status_code: code}} -> {:error, {:http, code}}
      {:error, %HTTPoison.Error{reason: reason}} -> {:error, {:network, reason}}
    end
  end

  defp auth(token) when is_binary(token) and token != "",
    do: [{"authorization", "Bearer " <> token}]

  defp auth(_token), do: []

  defp retry_after_seconds(headers) do
    seconds =
      Enum.find_value(headers, @default_retry_after_s, fn {name, value} ->
        with "retry-after" <- String.downcase(name),
             {secs, _} when secs >= 0 <- Integer.parse(String.trim(value)) do
          secs
        else
          _ -> nil
        end
      end)

    max(seconds, @min_retry_after_s)
  end

  defp timeout_ms,
    do: Application.get_env(:mehungry, :insight_video_timeout_ms, @default_timeout_ms)
end
