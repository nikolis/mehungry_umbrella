defmodule Mehungry.Social.Facebook do
  @moduledoc """
  Facebook Graph API client: the person's Pages, posting a recipe to a Page,
  Page insights.

  Posting and the Page connection check go through the HTTP client named by
  `config :mehungry, :facebook_http_client` (default `HTTPoison`;
  `Mehungry.Social.FacebookHttpStub` in tests), so tests never reach Facebook.
  """
  require Logger

  alias Mehungry.Food.Recipe

  @api_base "https://graph.facebook.com/"
  @api_version "v21.0"
  @timeout_ms 15_000
  # The connection check runs while a dialog opens, so it gives up quickly.
  @check_timeout_ms 4_000

  @doc """
  Fetch the user's Facebook page list and store it on the user's tokens.

  Returns `{:ok, user} | {:error, {:http_error, status, body}} |
  {:error, {:transport_error, reason}} | {:error, {:invalid_json, reason}}`.
  """
  def get_user_pages(user, token, facebook_user_id) do
    url = @api_base <> @api_version <> "/" <> facebook_user_id <> "/accounts"

    headers = [
      {"Authorization", "Bearer #{token}"},
      {"Accept", "application/json"}
    ]

    # `instagram_business_account` is the professional Instagram account linked
    # to the Page (present only when the token carries `instagram_basic`).
    params = %{
      "fields" => "id,name,access_token,category,tasks,instagram_business_account{id,username}"
    }

    with {:ok, %HTTPoison.Response{status_code: 200, body: body}} <-
           HTTPoison.get(url, headers, params: params, recv_timeout: @timeout_ms),
         {:ok, decoded} <- Jason.decode(body) do
      pages =
        Enum.reduce(decoded["data"] || [], %{}, fn page, acc ->
          Map.put(acc, page["name"], page)
        end)

      Mehungry.Accounts.update_user_tokens(user, %{"facebook_token" => pages})
    else
      {:ok, %HTTPoison.Response{status_code: status, body: body}} ->
        Logger.warning("[Facebook] page fetch failed with HTTP #{status}: #{inspect(body)}")
        {:error, {:http_error, status, body}}

      {:error, %HTTPoison.Error{reason: reason}} ->
        Logger.warning("[Facebook] page fetch transport error: #{inspect(reason)}")
        {:error, {:transport_error, reason}}

      {:error, reason} ->
        Logger.warning("[Facebook] page fetch returned invalid JSON: #{inspect(reason)}")
        {:error, {:invalid_json, reason}}
    end
  end

  @doc """
  Post the recipe as a photo to the given Facebook page.
  Uses recipe.image_url as the photo and a formatted caption with
  ingredients and key nutrients.

  `opts[:caption]` replaces the generated caption (an author's edited text);
  `opts[:language]` sets the language of the generated one.

  Returns `{:ok, decoded_body} | {:error, {:http_error, status, body}} |
  {:error, {:transport_error, reason}}`.
  """
  def post_recipe_container(_user, recipe, page, opts \\ []) do
    user_id = Map.get(page, "id", "")
    access_token = Map.get(page, "access_token", "")
    caption = opts[:caption] || caption(recipe, Keyword.take(opts, [:language]))

    response =
      http_client().post(
        @api_base <> @api_version <> "/" <> user_id <> "/photos",
        "",
        [{"Accept", "application/json"}],
        params: %{
          url: recipe.image_url,
          caption: caption,
          published: true,
          access_token: access_token
        },
        timeout: @timeout_ms,
        recv_timeout: @timeout_ms
      )

    case response do
      {:ok, %HTTPoison.Response{status_code: status, body: body}} when status in 200..299 ->
        case Jason.decode(body) do
          {:ok, decoded} -> {:ok, decoded}
          {:error, _} -> {:ok, body}
        end

      {:ok, %HTTPoison.Response{status_code: status, body: body}} ->
        {:error, {:http_error, status, body}}

      {:error, %HTTPoison.Error{reason: reason}} ->
        {:error, {:transport_error, reason}}
    end
  end

  @reel_upload_base "https://rupload.facebook.com/video-upload/" <> @api_version <> "/"

  @doc """
  Posts a video to a Page as a **Reel**. `page` is a stored Page (a map from
  `user.facebook_token`, with its own `"access_token"`); Facebook fetches the
  video itself from `video_url`, which must be public.

  Three calls (Meta's Reels publishing flow), then a wait:

    1. `POST /{page}/video_reels upload_phase=start` → a `video_id`
    2. `POST rupload.facebook.com/video-upload/…/{video_id}` with the header
       `file_url` → Facebook downloads the file
    3. `POST /{page}/video_reels upload_phase=finish video_state=PUBLISHED`
       with the description → Facebook publishes once it has processed the video

  After step 3 the Reel is on its way and cannot be taken back, so the wait
  only looks for Facebook rejecting the video (`{:error, {:media_failed,
  reason}}`); a video still processing when the wait ends counts as posted.
  Blocks for up to a few minutes: call it from a background job.

  Returns `{:ok, %{video_id: id, post_id: id | nil}}`, or the errors of
  `post_recipe_container/4`, or `{:error, :no_video_id}`.
  """
  def post_reel(page, video_url, description) do
    page_id = Map.get(page, "id", "")
    token = Map.get(page, "access_token", "")
    reels = @api_base <> @api_version <> "/" <> page_id <> "/video_reels"

    with {:ok, started} <- graph_post(reels, [], %{upload_phase: "start", access_token: token}),
         {:ok, video_id} <- reel_video_id(started),
         {:ok, _uploaded} <-
           graph_post(
             started["upload_url"] || @reel_upload_base <> video_id,
             [{"Authorization", "OAuth " <> token}, {"file_url", video_url}],
             %{}
           ),
         {:ok, finished} <-
           graph_post(reels, [], %{
             upload_phase: "finish",
             video_id: video_id,
             video_state: "PUBLISHED",
             description: description,
             access_token: token
           }),
         :ok <- await_reel(video_id, token, reel_checks()) do
      {:ok, %{video_id: video_id, post_id: is_map(finished) && finished["post_id"]}}
    end
  end

  defp reel_video_id(%{"video_id" => id}) when is_binary(id) and id != "", do: {:ok, id}
  defp reel_video_id(%{"video_id" => id}) when is_integer(id), do: {:ok, Integer.to_string(id)}
  defp reel_video_id(_started), do: {:error, :no_video_id}

  defp await_reel(_video_id, _token, 0), do: :ok

  defp await_reel(video_id, token, checks_left) do
    case reel_status(video_id, token) do
      {:ok, %{"status" => %{"video_status" => "ready"}}} ->
        :ok

      {:ok, %{"status" => %{"video_status" => "error"} = status}} ->
        {:error, {:media_failed, reel_error(status)}}

      # Still processing, or the status read itself failed: ask again.
      _not_yet ->
        Process.sleep(reel_interval())
        await_reel(video_id, token, checks_left - 1)
    end
  end

  # Through `http_client/0` (not `graph_get/3`), so tests never reach Facebook.
  defp reel_status(video_id, token) do
    url = @api_base <> @api_version <> "/" <> video_id

    opts = [
      params: %{"fields" => "status", "access_token" => token},
      timeout: @check_timeout_ms,
      recv_timeout: @check_timeout_ms
    ]

    case http_client().get(url, [{"Accept", "application/json"}], opts) do
      {:ok, %HTTPoison.Response{status_code: 200, body: body}} -> Jason.decode(body)
      other -> {:error, other}
    end
  end

  # The phase that failed says why, e.g. `processing_phase.errors[0].message`.
  defp reel_error(status) do
    Enum.find_value(~w(uploading_phase processing_phase publishing_phase), "error", fn phase ->
      case status[phase] do
        %{"errors" => [%{"message" => message} | _]} -> message
        %{"error" => %{"message" => message}} -> message
        _ -> nil
      end
    end)
  end

  # `config :mehungry, :facebook_reel_wait, interval_ms: …, checks: …`
  defp reel_interval, do: reel_wait()[:interval_ms] || 4_000
  defp reel_checks, do: reel_wait()[:checks] || 45
  defp reel_wait, do: Application.get_env(:mehungry, :facebook_reel_wait, [])

  defp graph_post(url, headers, params) do
    response =
      http_client().post(url, "", [{"Accept", "application/json"} | headers],
        params: params,
        timeout: @timeout_ms,
        recv_timeout: @timeout_ms
      )

    case response do
      {:ok, %HTTPoison.Response{status_code: status, body: body}} when status in 200..299 ->
        case Jason.decode(body) do
          {:ok, decoded} -> {:ok, decoded}
          {:error, _} -> {:ok, body}
        end

      {:ok, %HTTPoison.Response{status_code: status, body: body}} ->
        {:error, {:http_error, status, body}}

      {:error, %HTTPoison.Error{reason: reason}} ->
        {:error, {:transport_error, reason}}
    end
  end

  @doc """
  Asks Facebook to read `url` now (`POST /?id=<url>&scrape=true`), so that a
  comment carrying the link afterwards shows the full preview card. Without it
  the first share of a URL Facebook has never seen often shows a bare link or
  a card without the picture: Facebook reads the page and fetches its
  `og:image` in the background, after the comment is already up.

  Returns `{:ok, %{image?: boolean}}` — whether Facebook's reading of the page
  already includes the picture — or the errors of `post_recipe_container/4`.
  """
  def scrape_url(page, url) do
    params = %{id: url, scrape: true, access_token: Map.get(page, "access_token", "")}

    with {:ok, scraped} <- graph_post(@api_base <> @api_version <> "/", [], params) do
      {:ok, %{image?: is_map(scraped) and match?([_ | _], scraped["image"])}}
    end
  end

  @doc """
  Comments `message` on the Page's own post `post_id` (a photo post's
  `<page>_<post>` id, or a Reel's video id), as the Page. Needs the
  `pages_manage_engagement` permission, which the connect flow asks for.

  Returns `{:ok, comment_id}`, or the errors of `post_recipe_container/4`.
  """
  def comment(page, post_id, message) do
    url = @api_base <> @api_version <> "/" <> to_string(post_id) <> "/comments"
    params = %{message: message, access_token: Map.get(page, "access_token", "")}

    case graph_post(url, [], params) do
      {:ok, %{"id" => id}} -> {:ok, to_string(id)}
      {:ok, _other} -> {:error, :no_comment_id}
      error -> error
    end
  end

  # Graph API error code for an access token that is expired, revoked or
  # otherwise no longer valid.
  @invalid_token_code 190

  @doc """
  Whether a stored Page (a map from `user.facebook_token`, with its own
  `"access_token"`) can still be posted to: `:ok` or `:expired`.

  `:expired` only when Facebook says the token itself is no longer valid (it
  expired, the person changed their password or removed the app). Any other
  answer — a timeout, Facebook being down, an unrelated error — is `:ok`: a
  failed check must not lock anyone out, and posting reports its own errors.
  """
  def page_connection(%{"id" => id, "access_token" => token})
      when is_binary(id) and is_binary(token) and token != "" do
    url = @api_base <> @api_version <> "/" <> id

    opts = [
      params: %{"fields" => "id", "access_token" => token},
      timeout: @check_timeout_ms,
      recv_timeout: @check_timeout_ms
    ]

    case http_client().get(url, [{"Accept", "application/json"}], opts) do
      {:ok, %HTTPoison.Response{status_code: status, body: body}} when status >= 400 ->
        if invalid_token?(body), do: :expired, else: :ok

      _other ->
        :ok
    end
  end

  def page_connection(_page), do: :expired

  @doc """
  Whether a Graph API error body says the access token is no longer valid
  (error code 190) — the person has to connect Facebook again.
  """
  def invalid_token?(body) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, %{"error" => %{"code" => @invalid_token_code}}} -> true
      _ -> false
    end
  end

  def invalid_token?(_body), do: false

  defp http_client, do: Application.get_env(:mehungry, :facebook_http_client, HTTPoison)

  # Each queried on its own: the Graph API rejects the *entire* request (error
  # #100) if any one metric in a comma list is invalid, and Meta deprecates
  # these between versions — so a single stale name must not nuke the rest.
  # `{report key, graph metric name}`.
  @insight_metrics [
    {:reach_28d, "page_impressions_unique"},
    {:impressions_28d, "page_impressions"},
    {:engagements_28d, "page_post_engagements"}
  ]

  @doc """
  Page reach/engagement insights (§7.3 of `docs/implementation/app_status.md`) for every
  Facebook Page stored on the user's `facebook_token`, using each Page's own
  access token. Returns `{:ok, [page_summary]}` with one map per page:

      %{name:, id:, followers:, fans:, reach_28d:, impressions_28d:,
        engagements_28d:, insights_note: (set only when no metric resolved)}

  or `{:error, :not_connected}` when no pages are stored.

  Follower counts come from the Page fields (need `pages_read_engagement`); the
  28-day metrics come from the insights edge (need `read_insights`). Each metric
  is fetched independently and simply omitted (left `nil`) if that name is
  invalid in the current Graph API version, so the report degrades per-metric
  instead of failing wholesale.
  """
  def page_insights(user) do
    pages = Map.values(user.facebook_token || %{})

    case pages do
      [] -> {:error, :not_connected}
      pages -> {:ok, Enum.map(pages, &page_summary/1)}
    end
  end

  defp page_summary(page) do
    id = Map.get(page, "id", "")
    token = Map.get(page, "access_token", "")
    base = %{name: Map.get(page, "name"), id: id}

    base
    |> Map.merge(page_fields(id, token))
    |> Map.merge(page_insight_metrics(id, token))
  end

  defp page_fields(id, token) do
    case graph_get("/#{id}", token, %{"fields" => "followers_count,fan_count"}) do
      {:ok, body} ->
        %{followers: body["followers_count"], fans: body["fan_count"]}

      {:error, reason} ->
        %{followers: nil, fans: nil, error: reason}
    end
  end

  defp page_insight_metrics(id, token) do
    results =
      Enum.map(@insight_metrics, fn {key, metric} -> {key, fetch_metric(id, token, metric)} end)

    values = for {key, {:ok, v}} <- results, into: %{}, do: {key, v}
    last_error = Enum.find_value(results, fn {_k, r} -> match?({:error, _}, r) && elem(r, 1) end)

    @insight_metrics
    |> Enum.map(fn {key, _} -> {key, Map.get(values, key)} end)
    |> Map.new()
    |> maybe_note(map_size(values), last_error)
  end

  # Only surface a note when *nothing* resolved — one deprecated name among
  # several that still work shouldn't look like a failure.
  defp maybe_note(metrics, 0, error) when not is_nil(error),
    do: Map.put(metrics, :insights_note, error)

  defp maybe_note(metrics, _resolved, _error), do: metrics

  defp fetch_metric(id, token, metric) do
    case graph_get("/#{id}/insights", token, %{"metric" => metric, "period" => "days_28"}) do
      {:ok, %{"data" => [%{"values" => values} | _]}} ->
        {:ok, values |> List.last() |> then(&(&1 && &1["value"]))}

      {:ok, _} ->
        {:ok, nil}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp graph_get(path, token, params) do
    url = @api_base <> @api_version <> path

    headers = [{"Accept", "application/json"}]
    opts = [params: Map.put(params, "access_token", token), recv_timeout: @timeout_ms]

    case HTTPoison.get(url, headers, opts) do
      {:ok, %HTTPoison.Response{status_code: 200, body: body}} ->
        Jason.decode(body)

      {:ok, %HTTPoison.Response{status_code: status, body: body}} ->
        {:error, "HTTP #{status}: #{String.slice(body, 0, 300)}"}

      {:error, %HTTPoison.Error{reason: reason}} ->
        {:error, {:transport_error, reason}}
    end
  end

  @doc """
  The text of a recipe post: `Mehungry.Social.RecipeCaption` in its Facebook
  form (ingredients and nutrition per serving), uncut — Facebook has no
  practical length limit. The link to the method is not in the text: it goes
  in the first comment (`Mehungry.ObanWorkers.FacebookLinkCommentWorker`),
  where Facebook shows it as a full preview card, and the text points there. `post_recipe_container/3` sends
  exactly this, and `Mehungry.Social.PostPreview` shows it before posting.
  `opts[:language]` sets the post language (default: the recipe's own).
  """
  def caption(%Recipe{} = recipe, opts \\ []) do
    Mehungry.Social.RecipeCaption.build(recipe, Keyword.put(opts, :network, :facebook))
  end
end
