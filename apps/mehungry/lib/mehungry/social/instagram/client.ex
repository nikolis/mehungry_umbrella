defmodule Mehungry.Social.Instagram.Client do
  @moduledoc """
  HTTP client for the Instagram Graph API. Publishing takes `api: :facebook`
  for an account connected through Facebook Login (Page token, served by
  `graph.facebook.com`); the default is `graph.instagram.com` (Instagram Login
  tokens).
  All calls return `{:ok, decoded_body}` (or the extracted id for media calls)
  or `{:error, {:http_error, status, body} | {:transport_error, reason}}`.
  """

  @behaviour Mehungry.Social.Instagram.ClientBehaviour

  require Logger

  @api_base "https://graph.instagram.com"
  @facebook_api_base "https://graph.facebook.com"
  @api_version "v21.0"

  # HTTPoison gives up on a silent connection after 5 s by default. Instagram
  # fetches the image from our storage before it answers a new container, and
  # takes its time to publish one, so those two calls regularly run longer —
  # which surfaced as "the network did not answer" on posts that were fine.
  @write_timeout_ms 25_000
  @read_timeout_ms 10_000

  @impl true
  def exchange_long_lived_token(short_lived_token) do
    get("/access_token", "exchange_long_lived_token", %{
      grant_type: "ig_exchange_token",
      client_secret: client_secret(),
      access_token: short_lived_token
    })
  end

  @impl true
  def refresh_long_lived_token(access_token) do
    get("/refresh_access_token", "refresh_long_lived_token", %{
      grant_type: "ig_refresh_token",
      access_token: access_token
    })
  end

  @impl true
  def fetch_account(access_token) do
    get("/#{@api_version}/me", "fetch_account", %{
      fields: "user_id,username",
      access_token: access_token
    })
  end

  @impl true
  def create_media_container(user_id, access_token, image_url, caption, opts \\ []) do
    # No `media_type`: a single image is the default, and "IMAGE" is not one of
    # the documented values.
    with {:ok, body} <-
           post(
             base(opts),
             "/#{@api_version}/#{user_id}/media",
             "create_media_container",
             access_token,
             %{image_url: image_url, caption: caption}
           ) do
      {:ok, body["id"]}
    end
  end

  # The moment of the video (ms) Instagram takes the cover from: late in the
  # clip, when the whole card is on screen.
  @reel_cover_offset_ms 8_000

  @impl true
  def create_reel_container(user_id, access_token, video_url, caption, opts \\ []) do
    with {:ok, body} <-
           post(
             base(opts),
             "/#{@api_version}/#{user_id}/media",
             "create_reel_container",
             access_token,
             %{
               media_type: "REELS",
               video_url: video_url,
               caption: caption,
               share_to_feed: true,
               thumb_offset: @reel_cover_offset_ms
             }
           ) do
      {:ok, body["id"]}
    end
  end

  @impl true
  def container_status(access_token, container_id, opts \\ []) do
    result =
      (base(opts) <> "/#{@api_version}/#{container_id}")
      |> HTTPoison.get([Authorization: "Bearer #{access_token}"],
        params: %{fields: "status_code"},
        recv_timeout: @read_timeout_ms
      )
      |> handle_response("container_status")

    with {:ok, body} <- result do
      {:ok, body["status_code"]}
    end
  end

  @impl true
  def publish_media_container(user_id, access_token, container_id, opts \\ []) do
    with {:ok, body} <-
           post(
             base(opts),
             "/#{@api_version}/#{user_id}/media_publish",
             "publish_media_container",
             access_token,
             %{creation_id: container_id}
           ) do
      {:ok, body["id"]}
    end
  end

  defp get(path, op, params) do
    (@api_base <> path)
    |> HTTPoison.get([], params: params, recv_timeout: @read_timeout_ms)
    |> handle_response(op)
  end

  defp base(opts) do
    case opts[:api] do
      :facebook -> @facebook_api_base
      _ -> @api_base
    end
  end

  defp post(base, path, op, access_token, params) do
    headers = [
      Authorization: "Bearer #{access_token}",
      Accept: "application/json; charset=utf-8"
    ]

    (base <> path)
    |> HTTPoison.post("", headers, params: params, recv_timeout: @write_timeout_ms)
    |> handle_response(op)
  end

  defp handle_response({:ok, %HTTPoison.Response{status_code: status, body: body}}, op)
       when status in 200..299 do
    case Jason.decode(body) do
      {:ok, decoded} ->
        {:ok, decoded}

      {:error, _} ->
        Logger.error("[Instagram] #{op}: HTTP #{status} with undecodable body — #{inspect(body)}")
        {:error, {:http_error, status, body}}
    end
  end

  defp handle_response({:ok, %HTTPoison.Response{status_code: status, body: body}}, op) do
    decoded =
      case Jason.decode(body) do
        {:ok, map} -> map
        {:error, _} -> body
      end

    Logger.error("[Instagram] #{op}: HTTP #{status} — #{inspect(decoded)}")
    {:error, {:http_error, status, decoded}}
  end

  defp handle_response({:error, %HTTPoison.Error{reason: reason}}, op) do
    Logger.error("[Instagram] #{op}: transport error — #{inspect(reason)}")
    {:error, {:transport_error, reason}}
  end

  defp client_secret do
    Application.get_env(:ueberauth, Ueberauth.Strategy.Instagram.OAuth)[:client_secret]
  end
end
