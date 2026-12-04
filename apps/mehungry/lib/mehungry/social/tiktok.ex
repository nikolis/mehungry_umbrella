defmodule Mehungry.Social.TikTok do
  @moduledoc """
  TikTok: connecting a person's account (OAuth v2) and posting a video to it
  with the Content Posting API ("Direct Post").

  ## Connecting

  `authorize_url/2` is where the person is sent; TikTok sends them back with a
  code, `exchange_code/2` turns it into a token and `connect_account/2` stores
  it on the user (`users.tiktok_token`, see `Mehungry.Social.TikTok.Token`).
  The app asks for `user.info.basic` and `video.publish`.

  ## Tokens

  An access token lives about two hours, so every call here first makes sure
  there is a usable one: the stored token is read again from the database, and
  exchanged with the refresh token when it has little time left
  (`refresh_user_token/1`). TikTok may answer an exchange with a new refresh
  token; the one it returns is stored. When TikTok refuses the refresh token
  the stored token is marked stale and the person has to connect again.

  ## Posting a video

  `post_video/3`:

    1. the MP4 is downloaded from storage (TikTok would only fetch it itself
       from an address whose ownership we had proven to it)
    2. `POST /v2/post/publish/video/init/` with the post's settings → a
       `publish_id` and an upload address
    3. `PUT` the bytes there, as one piece
    4. `POST /v2/post/publish/status/fetch/` until TikTok says
       `PUBLISH_COMPLETE` or `FAILED`

  Until TikTok has audited the app, it accepts posts only as "Only me"
  (`SELF_ONLY`) and only for accounts that are themselves private.

  TikTok reports most refusals in the body (`error.code`), sometimes with HTTP
  200. They come back as `{:error, {:tiktok, code, message}}`.

  The HTTP client is a seam (`config :mehungry, :tiktok_http_client`) so tests
  never reach the network.
  """

  import Ecto.Query, warn: false

  require Logger

  alias Mehungry.Accounts
  alias Mehungry.Accounts.User
  alias Mehungry.Repo
  alias Mehungry.Social.RecipeCaption
  alias Mehungry.Social.TikTok.Token

  @authorize_url "https://www.tiktok.com/v2/auth/authorize/"
  @scope "user.info.basic,video.publish"
  @caption_max 2200
  # One piece is allowed up to this size; the insight video is a few MB.
  @single_upload_max 64 * 1024 * 1024

  @doc "The scopes the app asks for."
  def scope, do: @scope

  @doc "TikTok's limit on a post's text, in characters."
  def caption_max, do: @caption_max

  @doc """
  The text a recipe's video is posted with: the shared recipe caption in its
  no-link form, without the lines that promote m3hungry (the invitation to the
  site, the brand hashtag). TikTok does not allow an app to put its own brand
  name, link or promotional text on what it posts.
  """
  def caption(recipe),
    do: RecipeCaption.build(recipe, network: :tiktok, brand: false, max_length: @caption_max)

  @doc "Whether the app's TikTok credentials are set."
  def configured?, do: credentials()[:client_key] not in [nil, ""]

  @reconnect "The connection to this TikTok account has expired. Reconnect it in your profile settings, then post again."
  @bad_video "TikTok could not use this video. Make a new video and post again."

  @doc """
  One of TikTok's refusals (`{:tiktok, code, message}`) in words a person can
  read. An unknown code falls back to TikTok's own message.
  """
  def error_message("unaudited_client_can_only_post_to_private_accounts", _message),
    do:
      "TikTok has not yet approved this app for public posts. Until it does, set your TikTok account to private and post as \"Only me\"."

  def error_message("spam_risk_too_many_posts", _message),
    do: "This TikTok account has reached its daily limit of posts. Try again tomorrow."

  def error_message("spam_risk_user_banned_from_posting", _message),
    do: "TikTok has stopped this account from posting."

  def error_message("reached_active_user_cap", _message),
    do:
      "TikTok's daily limit of accounts posting through this app has been reached. Try again tomorrow."

  def error_message("privacy_level_option_mismatch", _message),
    do:
      "This account cannot post with that privacy setting. Open the dialog again and choose who can see the post."

  def error_message(code, _message)
      when code in ["access_token_invalid", "scope_not_authorized", "auth_removed"],
      do: @reconnect

  def error_message("rate_limit_exceeded", _message),
    do: "TikTok is receiving too many requests right now. Wait a minute and post again."

  def error_message(code, _message)
      when code in [
             "file_format_check_failed",
             "duration_check_failed",
             "frame_rate_check_failed",
             "picture_size_check_failed"
           ],
      do: @bad_video

  def error_message(code, _message) when code in ["spam_risk_text", "spam_risk"],
    do: "TikTok refused this post as possible spam. Change the text and post again."

  def error_message("publish_cancelled", _message), do: "The post was cancelled in TikTok."

  def error_message("internal", _message),
    do: "TikTok had a problem on its side. Post it again."

  def error_message(_code, message) when is_binary(message) and message != "", do: message
  def error_message(code, _message), do: "TikTok refused the post (#{code})."

  # ── Connecting ───────────────────────────────────────────────────────────

  @doc """
  Where to send a person to connect their account. `redirect_uri` must be one
  registered for the app at TikTok (https, no query string); `state` comes back
  unchanged.
  """
  def authorize_url(redirect_uri, state, scope \\ @scope) do
    query =
      URI.encode_query(%{
        "client_key" => credentials()[:client_key] || "",
        "scope" => scope,
        "response_type" => "code",
        "redirect_uri" => redirect_uri,
        "state" => state || ""
      })

    @authorize_url <> "?" <> query
  end

  @doc """
  Exchanges the `code` TikTok sent the person back with for a token map
  (`Token.build/1`). `redirect_uri` is the one the code was requested with.
  """
  def exchange_code(code, redirect_uri) do
    with {:ok, data} <-
           token_request(%{
             "grant_type" => "authorization_code",
             "code" => code,
             "redirect_uri" => redirect_uri
           }) do
      {:ok, Token.build(data)}
    end
  end

  @doc """
  Stores a freshly exchanged `token` on `user`, with the account's name read
  from TikTok. `{:error, :missing_scope}` when the person did not allow
  posting — the connection would be of no use.
  """
  def connect_account(%User{} = user, %{"access_token" => access} = token) do
    if "video.publish" in String.split(token["scope"] || "", ",", trim: true) do
      names =
        case request_creator_info(access) do
          {:ok, info} ->
            %{"username" => info["creator_username"], "nickname" => info["creator_nickname"]}

          {:error, reason} ->
            Logger.warning("[TikTok] could not read the account's name: #{inspect(reason)}")
            %{}
        end

      persist(user, Map.merge(token, names))
    else
      {:error, :missing_scope}
    end
  end

  @doc """
  Disconnects: the token is taken off the user, and TikTok is told to revoke it
  (best effort — the person can also remove the app inside TikTok).
  """
  def disconnect(%User{} = user) do
    token = user.tiktok_token || %{}

    if is_binary(token["access_token"]) do
      body = form(%{"token" => token["access_token"]})

      case http_client().post(api_base() <> "/v2/oauth/revoke/", body, form_headers()) do
        {:ok, %HTTPoison.Response{status_code: status}} when status in 200..299 -> :ok
        other -> Logger.warning("[TikTok] revoke failed for user #{user.id}: #{inspect(other)}")
      end
    end

    persist(user, %{})
  end

  # ── Tokens ───────────────────────────────────────────────────────────────

  @doc """
  Exchanges the stored refresh token for a new access token and stores the
  result. `{:ok, user}`; `{:error, :not_connected}` when there is nothing to
  exchange. When TikTok refuses the refresh token (`invalid_grant`) the stored
  token is marked stale — unless another process has refreshed it meanwhile,
  in which case that newer token is the answer.
  """
  def refresh_user_token(%User{id: id}) do
    user = Repo.get!(User, id)
    token = user.tiktok_token || %{}

    if Token.refreshable?(token) do
      params = %{"grant_type" => "refresh_token", "refresh_token" => token["refresh_token"]}

      case token_request(params) do
        {:ok, data} ->
          persist(user, Token.build(data, token))

        {:error, {:tiktok, "invalid_grant", _message} = reason} ->
          refresh_refused(user, token, reason)

        {:error, reason} ->
          {:error, reason}
      end
    else
      {:error, :not_connected}
    end
  end

  defp refresh_refused(user, used, reason) do
    current = Repo.get!(User, user.id)
    stored = current.tiktok_token || %{}

    if stored["refresh_token"] != used["refresh_token"] and Token.connected?(stored) do
      {:ok, current}
    else
      Logger.warning("[TikTok] refresh token refused for user #{user.id} — marking stale")

      persist(
        current,
        stored |> Map.put("status", "stale") |> Map.put("last_refresh_error", inspect(reason))
      )

      {:error, reason}
    end
  end

  @doc "Users with a stored TikTok token — the refresh worker's candidates."
  def list_users_with_tokens do
    User
    |> where([u], fragment("? \\? ?", u.tiktok_token, "access_token"))
    |> Repo.all()
  end

  # ── The account ──────────────────────────────────────────────────────────

  @doc """
  What TikTok allows this account right now — asked before every post, and
  shown on the posting screen:

      {:ok, %{"creator_nickname" => "M3hungry", "creator_username" => "m3hungry",
              "creator_avatar_url" => "https://…",
              "privacy_level_options" => ["PUBLIC_TO_EVERYONE", "MUTUAL_FOLLOW_FRIENDS", "SELF_ONLY"],
              "comment_disabled" => false, "duet_disabled" => false, "stitch_disabled" => false,
              "max_video_post_duration_sec" => 600}}

  `{:error, :not_connected}`, or `{:error, {:tiktok, code, message}}` — e.g.
  `spam_risk_too_many_posts` when the account cannot post any more today.
  """
  def creator_info(%User{} = user) do
    with_access_token(user, &request_creator_info/1)
  end

  defp request_creator_info(access_token) do
    access_token |> api_post("/v2/post/publish/creator_info/query/", %{}) |> api_result()
  end

  # ── Posting ──────────────────────────────────────────────────────────────

  @doc """
  Posts the MP4 at `video_url` to `user`'s TikTok account. `post_info` is
  TikTok's own map (`title`, `privacy_level`, `disable_comment`,
  `disable_duet`, `disable_stitch`, `brand_organic_toggle`,
  `brand_content_toggle`, …). Blocks for as long as TikTok takes to process the
  video — minutes: call it from a background job.

  `{:ok, %{publish_id: "…", post_id: "…" | nil}}` — `post_id` is the public
  video's id, which TikTok gives only for a post others can see, and only once
  it has been through moderation.

  Errors: `:not_connected`, `{:video_download, status}`, `:video_too_large`,
  `{:tiktok, code_or_fail_reason, message}`, `:tiktok_still_processing` (the
  upload went through and TikTok had not finished when the wait ended — the
  post may still appear), `{:http_error, status, body}`,
  `{:transport_error, reason}`.
  """
  def post_video(%User{} = user, video_url, post_info) when is_map(post_info) do
    with {:ok, video} <- download(video_url),
         size = byte_size(video),
         :ok <- if(size <= @single_upload_max, do: :ok, else: {:error, :video_too_large}),
         {:ok, %{"publish_id" => publish_id, "upload_url" => upload_url}} <-
           init_post(user, post_info, size),
         :ok <- upload(upload_url, video),
         {:ok, post_id} <- await_publish(user, publish_id, checks()) do
      {:ok, %{publish_id: publish_id, post_id: post_id}}
    else
      {:ok, %{} = unexpected} -> {:error, {:http_error, 200, Jason.encode!(unexpected)}}
      error -> error
    end
  end

  defp init_post(user, post_info, size) do
    body = %{
      post_info: post_info,
      source_info: %{
        source: "FILE_UPLOAD",
        video_size: size,
        chunk_size: size,
        total_chunk_count: 1
      }
    }

    with_access_token(user, fn access_token ->
      access_token |> api_post("/v2/post/publish/video/init/", body) |> api_result()
    end)
  end

  defp download(url) do
    case http_client().get(url, []) do
      {:ok, %HTTPoison.Response{status_code: 200, body: body}} -> {:ok, body}
      {:ok, %HTTPoison.Response{status_code: status}} -> {:error, {:video_download, status}}
      {:error, %HTTPoison.Error{reason: reason}} -> {:error, {:transport_error, reason}}
    end
  end

  defp upload(upload_url, video) do
    size = byte_size(video)

    headers = [
      {"Content-Type", "video/mp4"},
      {"Content-Range", "bytes 0-#{size - 1}/#{size}"}
    ]

    case http_client().put(upload_url, video, headers, recv_timeout: 120_000) do
      {:ok, %HTTPoison.Response{status_code: status}} when status in 200..299 ->
        :ok

      {:ok, %HTTPoison.Response{status_code: status, body: body}} ->
        {:error, {:http_error, status, body}}

      {:error, %HTTPoison.Error{reason: reason}} ->
        {:error, {:transport_error, reason}}
    end
  end

  defp await_publish(_user, _publish_id, 0), do: {:error, :tiktok_still_processing}

  defp await_publish(user, publish_id, checks_left) do
    status =
      with_access_token(user, fn access_token ->
        access_token
        |> api_post("/v2/post/publish/status/fetch/", %{publish_id: publish_id})
        |> api_result()
      end)

    case status do
      {:ok, %{"status" => "PUBLISH_COMPLETE"} = data} ->
        {:ok, data |> post_ids() |> List.first()}

      {:ok, %{"status" => "FAILED"} = data} ->
        {:error, {:tiktok, data["fail_reason"] || "failed", nil}}

      {:error, :not_connected} ->
        {:error, :not_connected}

      # Still uploading or processing, or the status read itself failed: ask again.
      _not_yet ->
        Process.sleep(interval())
        await_publish(user, publish_id, checks_left - 1)
    end
  end

  # TikTok's field name carries a typo; read the corrected spelling too.
  defp post_ids(data) do
    (data["publicaly_available_post_id"] || data["publicly_available_post_id"] || [])
    |> List.wrap()
    |> Enum.map(&to_string/1)
  end

  # `config :mehungry, :tiktok_video_wait, interval_ms: …, checks: …`
  defp interval, do: wait()[:interval_ms] || 10_000
  defp checks, do: wait()[:checks] || 48
  defp wait, do: Application.get_env(:mehungry, :tiktok_video_wait, [])

  # ── Requests ─────────────────────────────────────────────────────────────

  # Runs `fun.(access_token)` with a token that has time left. The stored token
  # is read again each time, so a refresh made elsewhere (this job a minute
  # ago, the nightly worker on another machine) is seen. When TikTok still
  # says the token is no good, it is refreshed once and `fun` runs again.
  defp with_access_token(%User{id: id} = user, fun) do
    token = (Repo.get(User, id) || user).tiktok_token || %{}

    cond do
      not Token.connected?(token) ->
        {:error, :not_connected}

      Token.fresh?(token) ->
        case fun.(token["access_token"]) do
          {:error, {:tiktok, "access_token_invalid", _message}} -> refresh_and_run(user, fun)
          result -> result
        end

      true ->
        refresh_and_run(user, fun)
    end
  end

  defp refresh_and_run(user, fun) do
    case refresh_user_token(user) do
      {:ok, refreshed} -> fun.(refreshed.tiktok_token["access_token"])
      {:error, {:tiktok, "invalid_grant", _message}} -> {:error, :not_connected}
      {:error, reason} -> {:error, reason}
    end
  end

  defp api_post(access_token, path, body) do
    http_client().post(
      api_base() <> path,
      Jason.encode!(body),
      [
        {"Authorization", "Bearer #{access_token}"},
        {"Content-Type", "application/json; charset=UTF-8"}
      ],
      recv_timeout: 25_000
    )
  end

  # `{"data": {…}, "error": {"code": "ok", …}}` is success, whatever else the
  # status says; any other code is TikTok's refusal.
  defp api_result({:ok, %HTTPoison.Response{status_code: status, body: body}}) do
    case Jason.decode(body) do
      {:ok, %{"error" => %{"code" => "ok"}} = decoded} when status in 200..299 ->
        {:ok, decoded["data"] || %{}}

      {:ok, %{"error" => %{"code" => code} = error}} when code != "ok" ->
        {:error, {:tiktok, code, error["message"]}}

      {:ok, %{"data" => %{} = data}} when status in 200..299 ->
        {:ok, data}

      _ ->
        {:error, {:http_error, status, body}}
    end
  end

  defp api_result({:error, %HTTPoison.Error{reason: reason}}),
    do: {:error, {:transport_error, reason}}

  # The token endpoint answers flat: the token fields, or `error` (a string)
  # with `error_description`.
  defp token_request(params) do
    body = form(params)

    case http_client().post(api_base() <> "/v2/oauth/token/", body, form_headers()) do
      {:ok, %HTTPoison.Response{status_code: status, body: resp_body}} ->
        case Jason.decode(resp_body) do
          {:ok, %{"access_token" => access} = data} when is_binary(access) and access != "" ->
            {:ok, data}

          {:ok, %{"error" => code} = data} when is_binary(code) ->
            {:error, {:tiktok, code, data["error_description"]}}

          _ ->
            {:error, {:http_error, status, resp_body}}
        end

      {:error, %HTTPoison.Error{reason: reason}} ->
        {:error, {:transport_error, reason}}
    end
  end

  defp form(params) do
    credentials = credentials()

    params
    |> Map.merge(%{
      "client_key" => credentials[:client_key] || "",
      "client_secret" => credentials[:client_secret] || ""
    })
    |> URI.encode_query()
  end

  defp form_headers,
    do: [{"Content-Type", "application/x-www-form-urlencoded"}, {"Cache-Control", "no-cache"}]

  defp persist(user, token), do: Accounts.update_user_tokens(user, %{"tiktok_token" => token})

  # Set in runtime.exs from TIKTOK_CLIENT_KEY / TIKTOK_CLIENT_SECRET (the web
  # app's Ueberauth strategy reads the same key).
  defp credentials, do: Application.get_env(:ueberauth, Ueberauth.Strategy.TikTok.OAuth, [])

  defp api_base,
    do: Application.get_env(:mehungry, :tiktok_api_base, "https://open.tiktokapis.com")

  # Must implement `get/2`, `post/3,4` and `put/4`, returning HTTPoison-shaped
  # results.
  defp http_client, do: Application.get_env(:mehungry, :tiktok_http_client, HTTPoison)
end
