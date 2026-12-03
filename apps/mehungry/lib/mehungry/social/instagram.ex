defmodule Mehungry.Social.Instagram do
  @moduledoc """
  Instagram integration context: OAuth token lifecycle (exchange, refresh,
  staleness) and media publishing for both bot and regular users.

  The HTTP layer is behind `Mehungry.Social.Instagram.ClientBehaviour`, resolved via
  the `:instagram_client` app config key so tests can stub it.
  """

  import Ecto.Query, warn: false

  alias Mehungry.Accounts
  alias Mehungry.Accounts.User
  alias Mehungry.Social.Instagram.{Caption, Token}
  alias Mehungry.Repo

  @doc """
  Exchanges a short-lived OAuth token for a long-lived one, looks up the
  professional account id, and stores the token on the user. On failure nothing is saved and the error is returned, so a broken
  exchange can never masquerade as a connected account.
  """
  def connect_account(%User{} = user, short_lived_token, oauth_user_id) do
    with {:ok, short_lived_token} <- require_token(short_lived_token),
         {:ok, %{"access_token" => long_lived} = response} <-
           exchange(short_lived_token),
         account = fetch_account(long_lived),
         {:ok, instagram_user_id} <- resolve_user_id(account, oauth_user_id) do
      token =
        response
        |> Token.build(instagram_user_id)
        |> Map.put("app_scoped_user_id", oauth_user_id && to_string(oauth_user_id))
        |> Map.put("username", account["username"])

      Accounts.update_user_tokens(user, %{"instagram_token" => token})
    end
  end

  @doc """
  The Instagram professional accounts reachable through the user's stored
  Facebook Pages (`users.facebook_token`, written by
  `Mehungry.Social.Facebook.get_user_pages/3`), ordered by Page name:

      [%{page_id: "2", page_name: "M3hungry", instagram_id: "1784", username: "m3hungry"}]
  """
  def linked_accounts(%User{} = user) do
    (user.facebook_token || %{})
    |> Map.values()
    |> Enum.filter(&is_binary(get_in(&1, ["instagram_business_account", "id"])))
    |> Enum.map(fn %{"instagram_business_account" => account} = page ->
      %{
        page_id: page["id"],
        page_name: page["name"],
        instagram_id: account["id"],
        username: account["username"]
      }
    end)
    |> Enum.sort_by(&to_string(&1.page_name))
  end

  @doc """
  Connects one of the user's `linked_accounts/1`; publishing then goes through
  `graph.facebook.com` with that Page's token.

  `page_id` picks the account explicitly (the account picker). Without it the
  account already in use is kept when its Page is still linked — so a reconnect
  does not undo the user's choice — else the first one is taken.

  Returns `{:error, :no_linked_instagram_account}` — leaving any stored token
  untouched — when there is no such account.
  """
  def connect_from_facebook_pages(%User{} = user, page_id \\ nil) do
    accounts = linked_accounts(user)
    current_page_id = (user.instagram_token || %{})["facebook_page_id"]

    account =
      case page_id do
        nil -> Enum.find(accounts, &(&1.page_id == current_page_id)) || List.first(accounts)
        page_id -> Enum.find(accounts, &(&1.page_id == page_id))
      end

    case account do
      nil ->
        {:error, :no_linked_instagram_account}

      account ->
        page =
          user.facebook_token |> Map.values() |> Enum.find(&(&1["id"] == account.page_id))

        token =
          %{"access_token" => page["access_token"], "token_type" => "bearer"}
          |> Token.build(account.instagram_id)
          |> Map.merge(%{
            "via" => "facebook",
            "facebook_page_id" => account.page_id,
            "username" => account.username
          })

        Accounts.update_user_tokens(user, %{"instagram_token" => token})
    end
  end

  defp api_opts(%{"via" => "facebook"}), do: [api: :facebook]
  defp api_opts(_token), do: []

  defp require_token(token) when is_binary(token) and token != "", do: {:ok, token}
  defp require_token(_token), do: {:error, :missing_access_token}

  defp exchange(short_lived_token) do
    case client().exchange_long_lived_token(short_lived_token) do
      {:ok, %{"access_token" => _} = response} -> {:ok, response}
      {:ok, response} -> {:error, {:unexpected_response, response}}
      {:error, reason} -> {:error, reason}
    end
  end

  # The publishing endpoints take the professional account id (`user_id` on
  # `/me`), which is not the app-scoped id the OAuth token exchange returns.
  # A failed lookup is not fatal: fall back to the OAuth id.
  defp fetch_account(access_token) do
    case client().fetch_account(access_token) do
      {:ok, %{} = account} -> account
      _ -> %{}
    end
  end

  defp resolve_user_id(account, oauth_user_id) do
    case account["user_id"] || oauth_user_id do
      nil -> {:error, :missing_instagram_user_id}
      "" -> {:error, :missing_instagram_user_id}
      id -> {:ok, id}
    end
  end

  @doc """
  Refreshes the user's long-lived token. On a 4xx that indicates an
  expired/invalid token the stored token is marked stale (so publishing
  short-circuits and the admin UI asks for a reconnect); transient errors leave
  the stored token untouched.
  """
  def refresh_user_token(%User{} = user) do
    token = user.instagram_token || %{}

    case client().refresh_long_lived_token(token["access_token"]) do
      {:ok, %{"access_token" => _} = response} ->
        refreshed =
          response
          |> Token.build(token["user_id"])
          |> Map.put(
            "obtained_at",
            token["obtained_at"] || DateTime.to_iso8601(DateTime.utc_now())
          )

        Accounts.update_user_tokens(user, %{"instagram_token" => refreshed})

      {:ok, response} ->
        {:error, {:unexpected_response, response}}

      {:error, {:http_error, status, body} = reason} when status in 400..499 ->
        if invalid_token_error?(body) do
          mark_stale(user, reason)
        end

        {:error, reason}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Posts a recipe image + caption to the user's Instagram account.
  `post_opts[:caption]` replaces the generated caption (an author's edited text).
  Returns `{:ok, %{media_id: id, account_id: ig_id, username: name}}` (the
  account it went to) or a typed error.

  Posting is two calls: hand Instagram the image and caption (a "container"),
  then publish it. Instagram fetches and prepares the image in between, and
  refuses a publish that arrives before it is done, so this waits for the
  container to be ready (`await_container/4`) and publishes then. Errors of its
  own: `{:error, {:media_failed, status}}` when Instagram could not prepare the
  image, `{:error, :media_not_ready}` when it was still not ready after the wait.
  """
  def post_recipe(%User{} = user, recipe, post_opts \\ []) do
    token = user.instagram_token || %{}

    case Token.status(token) do
      :not_connected ->
        {:error, :not_connected}

      status when status in [:stale, :error] ->
        {:error, :token_stale}

      _connected ->
        user_id = to_string(token["user_id"] || "")
        access_token = token["access_token"]

        caption =
          post_opts[:caption] || Caption.build(recipe, Keyword.take(post_opts, [:language]))

        opts = api_opts(token)

        with {:ok, container_id} <-
               client().create_media_container(
                 user_id,
                 access_token,
                 recipe.image_url,
                 caption,
                 opts
               ),
             :ok <- await_container(access_token, container_id, opts, ready_checks()),
             {:ok, media_id} <-
               publish_container(user_id, access_token, container_id, opts, publish_tries()) do
          {:ok, %{media_id: media_id, account_id: user_id, username: token["username"]}}
        end
    end
  end

  @doc """
  Posts a video as a Reel (also shown in the feed) to the user's Instagram
  account, with the recipe's caption or `post_opts[:caption]`. Same return as
  `post_recipe/3`.

  Instagram has to fetch and process the video before it can be published,
  which takes from seconds to a few minutes, so this blocks for that long: call
  it from a background job, never from a request. Unlike an image, a video that
  is still not ready after the wait is not published blind:
  `{:error, :media_not_ready}`.
  """
  def post_reel(%User{} = user, recipe, video_url, post_opts \\ []) do
    token = user.instagram_token || %{}

    case Token.status(token) do
      :not_connected ->
        {:error, :not_connected}

      status when status in [:stale, :error] ->
        {:error, :token_stale}

      _connected ->
        user_id = to_string(token["user_id"] || "")
        access_token = token["access_token"]

        caption =
          post_opts[:caption] || Caption.build(recipe, Keyword.take(post_opts, [:language]))

        opts = api_opts(token)

        with {:ok, container_id} <-
               client().create_reel_container(user_id, access_token, video_url, caption, opts),
             :ok <- await_reel(access_token, container_id, opts, reel_checks()),
             {:ok, media_id} <-
               publish_container(user_id, access_token, container_id, opts, publish_tries()) do
          {:ok, %{media_id: media_id, account_id: user_id, username: token["username"]}}
        end
    end
  end

  # Meta's guidance for video: ask about once a minute for up to five minutes.
  # We ask more often (videos here are 9 seconds and are usually ready in
  # under half a minute) over the same five minutes.
  defp await_reel(_access_token, _container_id, _opts, 0), do: {:error, :media_not_ready}

  defp await_reel(access_token, container_id, opts, checks_left) do
    case client().container_status(access_token, container_id, opts) do
      {:ok, "FINISHED"} ->
        :ok

      {:ok, status} when status in ["ERROR", "EXPIRED"] ->
        {:error, {:media_failed, status}}

      # Still in progress, or the status read itself failed: ask again.
      _not_yet ->
        Process.sleep(reel_interval())
        await_reel(access_token, container_id, opts, checks_left - 1)
    end
  end

  # `config :mehungry, :instagram_reel_wait, interval_ms: …, checks: …`
  defp reel_interval, do: reel_wait()[:interval_ms] || 5_000
  defp reel_checks, do: reel_wait()[:checks] || 60
  defp reel_wait, do: Application.get_env(:mehungry, :instagram_reel_wait, [])

  # Asks Instagram where it is with the image until it says FINISHED. A failed
  # status read is not a reason to give up — the publish below retries on
  # Instagram's own "not ready" answer — so anything unexpected moves on.
  defp await_container(_access_token, _container_id, _opts, 0), do: :ok

  defp await_container(access_token, container_id, opts, checks_left) do
    case client().container_status(access_token, container_id, opts) do
      {:ok, "IN_PROGRESS"} ->
        Process.sleep(ready_interval())
        await_container(access_token, container_id, opts, checks_left - 1)

      {:ok, status} when status in ["ERROR", "EXPIRED"] ->
        {:error, {:media_failed, status}}

      _finished_or_unknown ->
        :ok
    end
  end

  defp publish_container(user_id, access_token, container_id, opts, tries_left) do
    case client().publish_media_container(user_id, access_token, container_id, opts) do
      {:error, {:http_error, _status, body}} = error ->
        cond do
          not media_not_ready?(body) ->
            error

          tries_left > 1 ->
            Process.sleep(ready_interval())
            publish_container(user_id, access_token, container_id, opts, tries_left - 1)

          true ->
            {:error, :media_not_ready}
        end

      other ->
        other
    end
  end

  # Instagram's "The media is not ready for publishing" (code 9007, subcode 2207027).
  defp media_not_ready?(%{"error" => %{"error_subcode" => 2_207_027}}), do: true
  defp media_not_ready?(%{"error" => %{"code" => 9007}}), do: true
  defp media_not_ready?(_body), do: false

  # Up to ~30s of status checks, then up to 5 publish attempts 2s apart.
  # `config :mehungry, :instagram_publish_wait, interval_ms: …, checks: …, tries: …`
  defp ready_interval, do: publish_wait()[:interval_ms] || 2_000
  defp ready_checks, do: publish_wait()[:checks] || 15
  defp publish_tries, do: publish_wait()[:tries] || 5
  defp publish_wait, do: Application.get_env(:mehungry, :instagram_publish_wait, [])

  @doc """
  Token status for a user or raw token map — see `Mehungry.Social.Instagram.Token.status/1`.
  """
  def token_status(%User{instagram_token: token}), do: Token.status(token)
  def token_status(token), do: Token.status(token)

  @doc """
  Users with a stored Instagram access token (legacy or current shape).
  Corrupted error-map tokens lack the key and are excluded.
  """
  def list_users_with_tokens do
    User
    |> where([u], fragment("? \\? ?", u.instagram_token, "access_token"))
    |> Repo.all()
  end

  @doc """
  Marks the stored token stale so publishing short-circuits and the admin UI
  shows a reconnect prompt.
  """
  def mark_stale(%User{} = user, reason) do
    token =
      (user.instagram_token || %{})
      |> Map.put("status", "stale")
      |> Map.put("last_refresh_error", format_reason(reason))

    Accounts.update_user_tokens(user, %{"instagram_token" => token})
  end

  defp invalid_token_error?(body) when is_map(body) do
    error = body["error"] || %{}
    message = String.downcase(to_string(error["message"] || ""))

    error["code"] == 190 or error["type"] == "OAuthException" or
      String.contains?(message, ["expired", "invalid"])
  end

  defp invalid_token_error?(_body), do: false

  defp format_reason(reason) when is_binary(reason), do: reason
  defp format_reason(reason), do: inspect(reason)

  defp client do
    Application.get_env(:mehungry, :instagram_client, Mehungry.Social.Instagram.Client)
  end
end
