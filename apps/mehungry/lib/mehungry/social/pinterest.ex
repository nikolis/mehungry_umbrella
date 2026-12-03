defmodule Mehungry.Social.Pinterest do
  @moduledoc """
  Pinterest v5 API client.
  Handles board listing, pin creation, and OAuth token refresh for connected
  user accounts.

  Access tokens are short-lived (~30 days). `refresh_user_token/1` exchanges the
  stored refresh token for a fresh access token; the daily
  `Mehungry.ObanWorkers.PinterestTokenRefreshWorker` calls it before expiry, and
  the authed API calls here additionally refresh-and-retry once on a `401` so a
  token that lapsed between cron runs recovers transparently instead of
  surfacing as "reconnect".

  The HTTP layer is resolved via the `:pinterest_http_client` app config key
  (default `HTTPoison`) so tests can stub it.
  """

  import Ecto.Query, warn: false

  require Logger

  alias Mehungry.Accounts
  alias Mehungry.Accounts.User
  alias Mehungry.Food.Recipe
  alias Mehungry.Repo
  alias Mehungry.Social.Pinterest.Token
  alias Mehungry.Social.{RecipeCaption, RecipeFacts}

  @doc """
  Returns `{:ok, boards}` with the user's Pinterest boards, `{:error, :not_connected}`
  when no token is stored, or `{:error, {:http_error, status, body}} |
  {:error, {:transport_error, reason}}` when the API call fails (callers should
  surface a "reconnect" state rather than an empty board list).
  """
  def get_boards(user) do
    url = "#{api_base()}/boards?page_size=25"

    result =
      authed_request(user, fn token ->
        http_client().get(url, [{"Authorization", "Bearer #{token}"}])
      end)

    case result do
      {:error, :not_connected} ->
        Logger.warning("[Pinterest] get_boards: no access token for user #{user.id}")
        {:error, :not_connected}

      {:ok, %HTTPoison.Response{status_code: 200, body: body}} ->
        case Jason.decode(body) do
          {:ok, %{"items" => boards}} ->
            Logger.info("[Pinterest] get_boards: #{length(boards)} boards for user #{user.id}")
            {:ok, boards}

          {:ok, other} ->
            Logger.warning("[Pinterest] get_boards: unexpected response shape: #{inspect(other)}")
            {:error, {:http_error, 200, other}}

          {:error, err} ->
            Logger.warning("[Pinterest] get_boards: JSON decode error: #{inspect(err)}")
            {:error, {:http_error, 200, body}}
        end

      {:ok, %HTTPoison.Response{status_code: status, body: body}} ->
        Logger.warning("[Pinterest] get_boards: HTTP #{status} — #{body}")
        {:error, {:http_error, status, body}}

      {:error, %HTTPoison.Error{reason: reason}} ->
        Logger.warning("[Pinterest] get_boards: request error — #{inspect(reason)}")
        {:error, {:transport_error, reason}}
    end
  end

  @doc """
  Creates a Pinterest pin for the given recipe on the specified board.
  `opts[:description]` replaces the generated description (an author's edited
  text). Returns {:ok, pin_map} or {:error, reason}.
  """
  def create_pin(user, %Recipe{} = recipe, board_id, opts \\ []) do
    with {:ok, body} <-
           build_pin_body(recipe, board_id, opts[:description], Keyword.take(opts, [:language])) do
      result =
        authed_request(user, fn token ->
          http_client().post(
            "#{api_base()}/pins",
            body,
            [
              {"Authorization", "Bearer #{token}"},
              {"Content-Type", "application/json"}
            ],
            # Pinterest fetches the image before it answers; the 5 s default
            # gave up on pins that were being made.
            recv_timeout: 25_000
          )
        end)

      case result do
        {:error, :not_connected} ->
          Logger.warning(
            "[Pinterest] create_pin: no access token for user #{user.id} (recipe #{recipe.id})"
          )

          {:error, "No Pinterest account connected"}

        {:ok, %HTTPoison.Response{status_code: status, body: resp_body}}
        when status in 200..299 ->
          Logger.info(
            "[Pinterest] create_pin: pin created for user #{user.id} on board #{board_id} (recipe #{recipe.id})"
          )

          case Jason.decode(resp_body) do
            {:ok, pin} -> {:ok, pin}
            _ -> {:ok, %{}}
          end

        {:ok, %HTTPoison.Response{status_code: status, body: resp_body}} ->
          Logger.warning(
            "[Pinterest] create_pin: HTTP #{status} for user #{user.id} board #{board_id} (recipe #{recipe.id}) — #{resp_body}"
          )

          {:error, "Pinterest API returned #{status}: #{resp_body}"}

        {:error, %HTTPoison.Error{reason: reason}} ->
          Logger.error(
            "[Pinterest] create_pin: request error for user #{user.id} board #{board_id} (recipe #{recipe.id}) — #{inspect(reason)}"
          )

          {:error, inspect(reason)}
      end
    else
      {:error, reason} ->
        Logger.error(
          "[Pinterest] create_pin: could not build pin body for user #{user.id} (recipe #{recipe.id}) — #{inspect(reason)}"
        )

        {:error, reason}
    end
  end

  # The second of the video its cover is taken from: late, when the whole card
  # is on screen.
  @video_cover_second 8

  @doc """
  Creates a **video pin** for the recipe on `board_id` from the video at
  `video_url`. Unlike Facebook and Instagram, Pinterest does not fetch a video
  by address: the file is downloaded here and uploaded to Pinterest.

    1. `POST /media {"media_type": "video"}` → `media_id`, an `upload_url` and
       the form fields that must go with the file (`upload_parameters`)
    2. multipart `POST upload_url` with those fields and the file
    3. `GET /media/{media_id}` until `status` is `"succeeded"` (a couple of
       minutes for a 9-second video)
    4. `POST /pins` with `media_source: {source_type: "video_id", media_id, …}`

  Nothing is public until step 4, so a video Pinterest has not finished
  processing when the wait ends is `{:error, :media_not_ready}` and no pin is
  made. Blocks for minutes: call it from a background job.

  `opts[:description]` replaces the generated description. Returns
  `{:ok, pin_map}` or `{:error, reason}` — `:not_connected`, `:media_not_ready`,
  `{:media_failed, status}`, `{:http_error, status, body}`,
  `{:transport_error, reason}`.
  """
  def create_video_pin(user, %Recipe{} = recipe, board_id, video_url, opts \\ []) do
    with {:ok, video} <- download(video_url),
         {:ok, %{"media_id" => media_id, "upload_url" => upload_url} = media} <-
           api_post(user, "/media", %{media_type: "video"}),
         media_id = to_string(media_id),
         :ok <- upload_video(upload_url, media["upload_parameters"] || %{}, video),
         :ok <- await_media(user, media_id, media_checks()) do
      create_pin_from_media(
        user,
        recipe,
        board_id,
        media_id,
        opts[:description],
        Keyword.take(opts, [:language])
      )
    else
      {:ok, %{} = unexpected} -> {:error, {:http_error, 200, Jason.encode!(unexpected)}}
      error -> error
    end
  end

  defp download(url) do
    case http_client().get(url, []) do
      {:ok, %HTTPoison.Response{status_code: 200, body: body}} -> {:ok, body}
      {:ok, %HTTPoison.Response{status_code: status}} -> {:error, {:video_download, status}}
      {:error, %HTTPoison.Error{reason: reason}} -> {:error, {:transport_error, reason}}
    end
  end

  # Pinterest's upload address is a storage bucket form: every field it gave
  # us first, the file last.
  defp upload_video(upload_url, parameters, video) do
    fields = for {key, value} <- parameters, do: {to_string(key), to_string(value)}

    file =
      {"file", video, {"form-data", [name: "file", filename: "video.mp4"]},
       [{"Content-Type", "video/mp4"}]}

    case http_client().post(upload_url, {:multipart, fields ++ [file]}, [], recv_timeout: 120_000) do
      {:ok, %HTTPoison.Response{status_code: status}} when status in 200..299 ->
        :ok

      {:ok, %HTTPoison.Response{status_code: status, body: body}} ->
        {:error, {:http_error, status, body}}

      {:error, %HTTPoison.Error{reason: reason}} ->
        {:error, {:transport_error, reason}}
    end
  end

  defp await_media(_user, _media_id, 0), do: {:error, :media_not_ready}

  defp await_media(user, media_id, checks_left) do
    case api_get(user, "/media/#{media_id}") do
      {:ok, %{"status" => "succeeded"}} ->
        :ok

      {:ok, %{"status" => "failed"}} ->
        {:error, {:media_failed, "failed"}}

      # Registered or processing, or the status read itself failed: ask again.
      _not_yet ->
        Process.sleep(media_interval())
        await_media(user, media_id, checks_left - 1)
    end
  end

  # `config :mehungry, :pinterest_video_wait, interval_ms: …, checks: …`
  defp media_interval, do: media_wait()[:interval_ms] || 10_000
  defp media_checks, do: media_wait()[:checks] || 48
  defp media_wait, do: Application.get_env(:mehungry, :pinterest_video_wait, [])

  # The cover is a frame of the video. If Pinterest refuses that form of the
  # request, the recipe's photo is offered as the cover instead (a refused
  # request made no pin, so asking again cannot make two).
  defp create_pin_from_media(user, recipe, board_id, media_id, description, opts) do
    source = %{source_type: "video_id", media_id: media_id}
    frame = Map.put(source, :cover_image_key_frame_time, @video_cover_second)

    case api_post(user, "/pins", pin_map(recipe, board_id, description, frame, opts)) do
      {:error, {:http_error, status, _body}}
      when status in 400..499 and status != 401 and is_binary(recipe.image_url) ->
        photo = Map.put(source, :cover_image_url, recipe.image_url)
        api_post(user, "/pins", pin_map(recipe, board_id, description, photo, opts))

      result ->
        result
    end
  end

  defp api_post(user, path, body) do
    user
    |> authed_request(fn token ->
      http_client().post(
        api_base() <> path,
        Jason.encode!(body),
        [{"Authorization", "Bearer #{token}"}, {"Content-Type", "application/json"}],
        recv_timeout: 25_000
      )
    end)
    |> api_result()
  end

  defp api_get(user, path) do
    user
    |> authed_request(fn token ->
      http_client().get(api_base() <> path, [{"Authorization", "Bearer #{token}"}])
    end)
    |> api_result()
  end

  defp api_result({:ok, %HTTPoison.Response{status_code: status, body: body}})
       when status in 200..299 do
    case Jason.decode(body) do
      {:ok, decoded} -> {:ok, decoded}
      _ -> {:ok, %{}}
    end
  end

  defp api_result({:ok, %HTTPoison.Response{status_code: status, body: body}}),
    do: {:error, {:http_error, status, body}}

  defp api_result({:error, %HTTPoison.Error{reason: reason}}),
    do: {:error, {:transport_error, reason}}

  defp api_result({:error, reason}), do: {:error, reason}

  @pin_period_metrics "IMPRESSION,SAVE,PIN_CLICK,OUTBOUND_CLICK"
  @pin_lifetime_metrics "TOTAL_REACTIONS,TOTAL_COMMENTS"

  @doc """
  Numbers for one pin, as one map with only the metrics Pinterest returned:
  `{:ok, %{"IMPRESSION" => n, "SAVE" => n, "PIN_CLICK" => n, "OUTBOUND_CLICK" => n,
  "TOTAL_REACTIONS" => n, "TOTAL_COMMENTS" => n}}`.

  The first four cover the last 90 days (the API's maximum window); reactions
  and comments are lifetime totals. If Pinterest rejects the request with the
  lifetime metrics in it (HTTP 400), it is asked again for the 90-day ones
  alone. `{:error, :sandbox}` outside the live API (the sandbox has no
  analytics).
  """
  def pin_analytics(user, pin_id) do
    if sandbox?() do
      {:error, :sandbox}
    else
      all_metrics = @pin_period_metrics <> "," <> @pin_lifetime_metrics

      case pin_analytics_request(user, pin_id, all_metrics) do
        {:error, {:http_error, 400, _body}} ->
          pin_analytics_request(user, pin_id, @pin_period_metrics) |> pin_analytics_result()

        result ->
          pin_analytics_result(result)
      end
    end
  end

  defp pin_analytics_request(user, pin_id, metric_types) do
    today = Date.utc_today()

    query =
      URI.encode_query(%{
        "start_date" => Date.to_iso8601(Date.add(today, -89)),
        "end_date" => Date.to_iso8601(today),
        "metric_types" => metric_types
      })

    url = "#{api_base()}/pins/#{pin_id}/analytics?#{query}"

    result =
      authed_request(
        user,
        fn token -> http_client().get(url, [{"Authorization", "Bearer #{token}"}]) end,
        persist: false
      )

    case result do
      {:ok, %HTTPoison.Response{status_code: 200, body: body}} ->
        case Jason.decode(body) do
          {:ok, %{"all" => %{} = all}} ->
            {:ok,
             Map.merge(metric_map(all["summary_metrics"]), metric_map(all["lifetime_metrics"]))}

          {:ok, _other} ->
            {:ok, %{}}

          {:error, _} ->
            {:error, "Pinterest returned an unreadable analytics body"}
        end

      {:ok, %HTTPoison.Response{status_code: status, body: body}} ->
        {:error, {:http_error, status, body}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp metric_map(%{} = metrics), do: metrics
  defp metric_map(_missing), do: %{}

  defp pin_analytics_result({:error, {:http_error, status, body}}),
    do: {:error, "Pinterest HTTP #{status}: #{String.slice(body, 0, 300)}"}

  defp pin_analytics_result(result), do: result

  @doc """
  Creates a Pinterest board for the user.
  Accepts a map with "name" (required), "description" and "privacy" (optional).
  Returns {:ok, board_map} or {:error, reason}.
  """
  def create_board(user, attrs) do
    body =
      %{
        "name" => attrs["name"],
        "privacy" => attrs["privacy"] || "PUBLIC"
      }
      |> maybe_put_description(attrs["description"])
      |> Jason.encode!()

    result =
      authed_request(user, fn token ->
        http_client().post(
          "#{api_base()}/boards",
          body,
          [
            {"Authorization", "Bearer #{token}"},
            {"Content-Type", "application/json"}
          ]
        )
      end)

    case result do
      {:error, :not_connected} ->
        Logger.warning("[Pinterest] create_board: no access token for user #{user.id}")
        {:error, "No Pinterest account connected"}

      {:ok, %HTTPoison.Response{status_code: status, body: resp_body}} when status in 200..299 ->
        Logger.info("[Pinterest] create_board: board created for user #{user.id}")

        case Jason.decode(resp_body) do
          {:ok, board} -> {:ok, board}
          _ -> {:ok, %{}}
        end

      {:ok, %HTTPoison.Response{status_code: status, body: resp_body}} ->
        Logger.warning(
          "[Pinterest] create_board: HTTP #{status} for user #{user.id} — #{resp_body}"
        )

        {:error, "Pinterest API returned #{status}: #{resp_body}"}

      {:error, %HTTPoison.Error{reason: reason}} ->
        Logger.error(
          "[Pinterest] create_board: request error for user #{user.id} — #{inspect(reason)}"
        )

        {:error, inspect(reason)}
    end
  end

  @doc """
  Refreshes the user's access token using the stored refresh token. On success
  the new token (with any rotated refresh token) is persisted and `{:ok, user}`
  returned. On a 4xx the stored token is marked stale (so publishing
  short-circuits and the UI asks for a reconnect); transient errors leave the
  stored token untouched.
  """
  def refresh_user_token(%User{} = user) do
    case exchange_refresh_token(user) do
      {:ok, new_token} ->
        Logger.info("[Pinterest] refresh_user_token: refreshed token for user #{user.id}")
        persist_token(user, new_token)

      {:error, {:http_error, status, resp_body}} when status in 400..499 ->
        Logger.warning(
          "[Pinterest] refresh_user_token: HTTP #{status} for user #{user.id} — marking stale"
        )

        mark_stale(user, {:http_error, status, resp_body})
        {:error, {:http_error, status, resp_body}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Exchanges the stored refresh token for a fresh token map **without
  # persisting** anything. Pure HTTP + decode — the caller decides whether to
  # store it (`refresh_user_token/1`) or use it transiently (the read-only
  # report path, which must not write to the DB). Returns
  # `{:ok, token_map} | {:error, reason}`.
  defp exchange_refresh_token(%User{} = user) do
    token = user.pinterest_token || %{}

    case token["refresh_token"] do
      refresh_token when is_binary(refresh_token) and refresh_token != "" ->
        body =
          URI.encode_query(%{
            "grant_type" => "refresh_token",
            "refresh_token" => refresh_token
          })

        headers = [
          basic_auth_header(),
          {"Content-Type", "application/x-www-form-urlencoded"},
          {"Accept", "application/json"}
        ]

        case http_client().post("#{api_base()}/oauth/token", body, headers) do
          {:ok, %HTTPoison.Response{status_code: status, body: resp_body}}
          when status in 200..299 ->
            case Jason.decode(resp_body) do
              {:ok, %{"access_token" => _} = data} ->
                # Preserve the existing refresh token and scope unless Pinterest
                # rotated them in the response.
                new_token =
                  %{"refresh_token" => refresh_token, "scope" => token["scope"]}
                  |> Map.merge(data)
                  |> Token.build()

                {:ok, new_token}

              _ ->
                {:error, :unexpected_response}
            end

          {:ok, %HTTPoison.Response{status_code: status, body: resp_body}} ->
            {:error, {:http_error, status, resp_body}}

          {:error, %HTTPoison.Error{reason: reason}} ->
            Logger.error(
              "[Pinterest] exchange_refresh_token: request error for user #{user.id} — #{inspect(reason)}"
            )

            {:error, {:transport_error, reason}}
        end

      _ ->
        {:error, :no_refresh_token}
    end
  end

  @doc """
  Marks the stored token stale so publishing short-circuits and the UI shows a
  reconnect prompt.
  """
  def mark_stale(%User{} = user, reason) do
    token =
      (user.pinterest_token || %{})
      |> Map.put("status", "stale")
      |> Map.put("last_refresh_error", format_reason(reason))

    persist_token(user, token)
  end

  @doc """
  Users with a stored Pinterest access token — the refresh worker's candidate
  set. Corrupted error-map tokens lack the key and are excluded.
  """
  def list_users_with_pinterest_tokens do
    User
    |> where([u], fragment("? \\? ?", u.pinterest_token, "access_token"))
    |> Repo.all()
  end

  @analytics_metrics "IMPRESSION,SAVE,PIN_CLICK,OUTBOUND_CLICK,ENGAGEMENT"

  @doc """
  User-account analytics (§7.4 of `docs/implementation/app_status.md`) over `[start_date, end_date]`
  (both `Date`): impressions, saves, pin clicks, outbound clicks (= referral
  traffic Pinterest sends the site) and total engagements.

  Uses the env-aware `api_base/0` and refreshes an expired token **in-memory
  without persisting** (`persist: false`) — this is a read-only report path, so
  it must never write to the DB (the user may have been read from a different,
  read-only database). Refreshing still needs `PINTEREST_CLIENT_ID`/`SECRET` in
  the environment; without them an expired token stays a 401.

  Returns `{:ok, summary_map}`, `{:error, :not_connected}`, `{:error, :sandbox}`
  (when `PINTEREST_ENV` is not `live`, so the API returns no real data), or
  `{:error, {:http_error, status, body}} | {:error, {:transport_error, reason}}`.
  """
  def user_account_analytics(user, %Date{} = start_date, %Date{} = end_date) do
    if sandbox?() do
      {:error, :sandbox}
    else
      query =
        URI.encode_query(%{
          "start_date" => Date.to_iso8601(start_date),
          "end_date" => Date.to_iso8601(end_date),
          "metric_types" => @analytics_metrics
        })

      url = "#{api_base()}/user_account/analytics?#{query}"

      result =
        authed_request(
          user,
          fn token ->
            http_client().get(url, [{"Authorization", "Bearer #{token}"}])
          end,
          persist: false
        )

      case result do
        {:error, :not_connected} ->
          {:error, :not_connected}

        {:error, {:token_refresh_failed, _reason}} = err ->
          err

        {:ok, %HTTPoison.Response{status_code: 200, body: body}} ->
          case Jason.decode(body) do
            {:ok, decoded} -> {:ok, summarize_analytics(decoded)}
            {:error, _} -> {:error, {:http_error, 200, body}}
          end

        {:ok, %HTTPoison.Response{status_code: status, body: body}} ->
          Logger.warning("[Pinterest] user_account_analytics: HTTP #{status} — #{body}")
          {:error, {:http_error, status, body}}

        {:error, %HTTPoison.Error{reason: reason}} ->
          {:error, {:transport_error, reason}}
      end
    end
  end

  # The v5 analytics payload nests daily series under "all" / "DAILY_METRICS";
  # the top-level "summary_metrics" (or "lifetime_metrics") carries the window
  # totals we want. Fall back to summing the daily series when only that exists.
  defp summarize_analytics(%{"all" => all}), do: summarize_analytics(all)

  defp summarize_analytics(%{"summary_metrics" => totals}) when is_map(totals),
    do: normalize_metrics(totals)

  defp summarize_analytics(%{"lifetime_metrics" => totals}) when is_map(totals),
    do: normalize_metrics(totals)

  defp summarize_analytics(%{"daily_metrics" => days}) when is_list(days) do
    days
    |> Enum.map(&Map.get(&1, "metrics", %{}))
    |> Enum.reduce(%{}, fn metrics, acc ->
      Map.merge(acc, metrics, fn _k, a, b -> num(a) + num(b) end)
    end)
    |> normalize_metrics()
  end

  defp summarize_analytics(other) when is_map(other), do: normalize_metrics(other)

  defp normalize_metrics(metrics) do
    %{
      impressions: num(metrics["IMPRESSION"]),
      saves: num(metrics["SAVE"]),
      pin_clicks: num(metrics["PIN_CLICK"]),
      outbound_clicks: num(metrics["OUTBOUND_CLICK"]),
      engagements: num(metrics["ENGAGEMENT"])
    }
  end

  defp num(n) when is_number(n), do: n
  defp num(_), do: 0

  defp sandbox?, do: not String.contains?(api_base(), "://api.pinterest.com")

  # Runs `request_fun.(token)` with the user's access token. On a 401 it
  # refreshes the token once and retries with the fresh one, returning the
  # original 401 result if the refresh itself fails. Returns the raw HTTP
  # result (or {:error, :not_connected}).
  #
  # `persist: true` (default, the publishing path) stores the refreshed token;
  # `persist: false` (the read-only report path) refreshes in-memory only and
  # never writes to the DB.
  defp authed_request(user, request_fun, opts \\ []) do
    case access_token(user) do
      nil ->
        {:error, :not_connected}

      token ->
        persist? = Keyword.get(opts, :persist, true)

        case request_fun.(token) do
          {:ok, %HTTPoison.Response{status_code: 401}} = result ->
            Logger.info("[Pinterest] 401 for user #{user.id} — attempting token refresh")

            case refresh_access_token(user, persist?) do
              {:ok, new_token} ->
                request_fun.(new_token)

              {:error, reason} when persist? == false ->
                # Read-only report path: surface *why* the refresh failed instead
                # of hiding it behind the original 401 (helps distinguish bad
                # client creds vs a dead stored refresh token).
                {:error, {:token_refresh_failed, reason}}

              {:error, _reason} ->
                result
            end

          result ->
            result
        end
    end
  end

  # Refreshes and returns the new access-token string. With `persist?` true it
  # stores the token (publishing); false exchanges it in-memory only (report).
  defp refresh_access_token(user, true) do
    case refresh_user_token(user) do
      {:ok, refreshed_user} -> token_or_error(access_token(refreshed_user))
      {:error, reason} -> {:error, reason}
    end
  end

  defp refresh_access_token(user, false) do
    case exchange_refresh_token(user) do
      {:ok, token_map} ->
        token_or_error(access_token(%User{user | pinterest_token: token_map}))

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp token_or_error(nil), do: {:error, :no_access_token}
  defp token_or_error(token), do: {:ok, token}

  defp persist_token(user, token) do
    Accounts.update_user_tokens(user, %{"pinterest_token" => token})
  end

  defp format_reason(reason) when is_binary(reason), do: reason
  defp format_reason(reason), do: inspect(reason)

  defp maybe_put_description(body, nil), do: body
  defp maybe_put_description(body, ""), do: body
  defp maybe_put_description(body, description), do: Map.put(body, "description", description)

  # Pinterest v5 pin limits: title ≤ 100 chars, description ≤ 800 chars.
  @title_max 100
  @description_max 800

  @doc "Pinterest's pin description limit, in characters."
  def description_max, do: @description_max

  @doc """
  What a pin of this recipe says: `%{title:, description:, link:}`, already cut
  to Pinterest's limits. `create_pin/3` sends exactly this (plus the board and
  the image), and `Mehungry.Social.PostPreview` shows it before posting.

  Pinterest is a search engine, so the words go where it reads them: the title
  carries the dish, its strongest earned attribute and the time; the
  description opens with the same facts as a sentence. No hashtags. The link is
  the recipe's locale-prefixed page, tagged with `utm_source=pinterest`.
  `opts[:language]` sets the pin's language (default: the recipe's own).
  """
  def pin_content(%Recipe{} = recipe, opts \\ []) do
    facts = RecipeFacts.build(recipe, opts)

    %{
      title: pin_title(recipe, facts),
      description: build_description(recipe, facts),
      link: RecipeFacts.url(recipe, :pinterest, facts.language, endpoint_module().url())
    }
  end

  # "Lemon Pasta – Vegan, 20 min"; the bare title when the extras do not fit.
  defp pin_title(%Recipe{} = recipe, facts) do
    title = recipe.title || ""

    extras =
      (Enum.take(RecipeCaption.attributes(facts), 1) ++ [RecipeCaption.time_label(facts)])
      |> Enum.reject(&is_nil/1)
      |> Enum.join(", ")

    full = if extras == "", do: title, else: "#{title} – #{extras}"

    if String.length(full) <= @title_max, do: full, else: String.slice(title, 0, @title_max)
  end

  defp build_pin_body(%Recipe{} = recipe, board_id, description, opts) do
    pin =
      pin_map(
        recipe,
        board_id,
        description,
        %{source_type: "image_url", url: recipe.image_url || ""},
        opts
      )

    case Jason.encode(pin) do
      {:ok, json} -> {:ok, json}
      err -> err
    end
  end

  # A pin as Pinterest takes it: the recipe's title, description and link, the
  # board, and what it shows (`media_source`: an image address or a video id).
  defp pin_map(%Recipe{} = recipe, board_id, description, media_source, opts) do
    content = pin_content(recipe, opts)

    content
    |> Map.put(:description, description || content.description)
    |> Map.merge(%{board_id: board_id, media_source: media_source})
  end

  # The pin description: an opening that reads as search text (the recipe's own
  # description, its earned attributes, time and calories, where the recipe
  # lives), then the ingredients, the method and the nutrition per serving.
  # Pinterest caps it at 800 chars, so whole sections are dropped from the end
  # (nutrition, then the method, then the ingredients) before the opening is
  # hard-truncated — the credit is always kept.
  defp build_description(%Recipe{} = recipe, facts) do
    # The credit (author, or source + licence) rides in the always-kept suffix.
    suffix =
      case Mehungry.Social.RecipeCredit.text(recipe) do
        nil -> ""
        credit -> "\n\n" <> credit
      end

    sections =
      [
        opening(recipe, facts),
        section(RecipeCaption.label(facts, :ingredients), RecipeCaption.ingredient_lines(recipe)),
        section(RecipeCaption.label(facts, :method), RecipeCaption.step_lines(recipe)),
        RecipeCaption.nutrition_line(facts) || ""
      ]
      |> Enum.reject(&(&1 == ""))

    fit(sections, suffix)
  end

  defp opening(%Recipe{} = recipe, facts) do
    keywords =
      (RecipeCaption.attributes(facts) ++
         [RecipeCaption.time_label(facts), RecipeCaption.kcal_label(facts)])
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" · ")

    [
      RecipeCaption.description(recipe) || recipe.title,
      keywords,
      RecipeCaption.pin_onboarding(facts)
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n")
  end

  defp section(_title, []), do: ""
  defp section(title, lines), do: title <> "\n" <> Enum.join(lines, "\n")

  # Drop trailing sections (nutrition, the method, then the ingredients) until
  # the pin fits; never drop the opening before hard-truncating. The credit
  # suffix is always kept.
  defp fit(sections, suffix) do
    body = Enum.join(sections, "\n\n")
    description = body <> suffix

    cond do
      String.length(description) <= @description_max ->
        description

      length(sections) > 1 ->
        fit(List.delete_at(sections, -1), suffix)

      true ->
        budget = max(@description_max - String.length(suffix) - 1, 0)
        String.slice(body, 0, budget) <> "…" <> suffix
    end
  end

  # Pinterest v5 token endpoint requires HTTP Basic auth
  # (base64(client_id:client_secret)). Credentials come from the same ueberauth
  # config the OAuth strategy uses.
  defp basic_auth_header do
    config = Application.get_env(:ueberauth, Ueberauth.Strategy.Pinterest.OAuth, [])
    credentials = Base.encode64("#{config[:client_id]}:#{config[:client_secret]}")
    {"Authorization", "Basic #{credentials}"}
  end

  # Runtime seam: core cannot reference the web endpoint at compile time,
  # but pin links must point at the public site. The module is resolved at
  # runtime, mirroring the :social_media_publisher config-key pattern.
  defp endpoint_module do
    Application.get_env(:mehungry, :endpoint_module, MehungryWeb.Endpoint)
  end

  # :pinterest_api_base is set in runtime.exs from PINTEREST_ENV
  # (sandbox unless PINTEREST_ENV=live). Sandbox and live tokens are not
  # interchangeable — accounts must be reconnected after switching (the
  # ueberauth strategy reads the same key).
  defp api_base do
    Application.get_env(:mehungry, :pinterest_api_base, "https://api.pinterest.com/v5")
  end

  # HTTP seam so tests can stub the Pinterest API (must implement get/2, post/3
  # returning HTTPoison-shaped results).
  defp http_client do
    Application.get_env(:mehungry, :pinterest_http_client, HTTPoison)
  end

  defp access_token(user) do
    case Map.get(user.pinterest_token || %{}, "access_token") do
      nil ->
        nil

      "" ->
        nil

      # OAuth2 library stored the raw JSON body instead of just the token
      # when Accept: application/json was missing. Unwrap it transparently.
      val ->
        case Jason.decode(val) do
          {:ok, %{"access_token" => inner}} -> inner
          _ -> val
        end
    end
  end
end
