defmodule Mehungry.Social.TikTok.Token do
  @moduledoc """
  Pure helpers for the `tiktok_token` map stored on the user.

  Token map shape (string keys, the `users.tiktok_token` jsonb column):

      %{
        "access_token" => "act.…",
        "refresh_token" => "rft.…",
        "open_id" => "…",                # the TikTok account, as this app sees it
        "scope" => "user.info.basic,video.publish",
        "username" => "m3hungry",        # for display; may be nil
        "nickname" => "M3hungry",
        "obtained_at" => "2026-12-03T10:00:00Z",
        "expires_at" => "2026-12-03T12:00:00Z",
        "refresh_expires_at" => "2027-06-01T10:00:00Z",
        "status" => "active",
        "last_refresh_error" => nil
      }

  A TikTok access token lives about two hours, so it is almost always expired
  when a person comes to post: what says "connected" is the **refresh** token
  (months). `Mehungry.Social.TikTok` exchanges it for a new access token before
  every use. TikTok may hand back a new refresh token with each exchange; the
  one returned is always the one stored.
  """

  # An access token with less than this left is refreshed before it is used: a
  # video post keeps asking TikTok for its status for several minutes.
  @fresh_margin_seconds 20 * 60

  @doc """
  Builds the stored map from a token-endpoint response (string keys:
  `access_token`, `refresh_token`, `expires_in`, `refresh_expires_in`,
  `open_id`, `scope`). `previous` is the map being replaced: what TikTok did not
  send again (the account's name, a refresh token it did not rotate) is kept.
  """
  def build(attrs, previous \\ %{}, now \\ DateTime.utc_now()) when is_map(attrs) do
    now = DateTime.truncate(now, :second)
    previous = previous || %{}

    %{
      "access_token" => attrs["access_token"],
      "refresh_token" => attrs["refresh_token"] || previous["refresh_token"],
      "open_id" => attrs["open_id"] || previous["open_id"],
      "scope" => attrs["scope"] || previous["scope"] || "",
      "username" => attrs["username"] || previous["username"],
      "nickname" => attrs["nickname"] || previous["nickname"],
      "obtained_at" => DateTime.to_iso8601(now),
      "expires_at" => after_seconds(now, attrs["expires_in"]),
      "refresh_expires_at" =>
        after_seconds(now, attrs["refresh_expires_in"]) || previous["refresh_expires_at"],
      "status" => "active",
      "last_refresh_error" => nil
    }
  end

  @doc """
  Whether an account is connected and can still be used: there is a token, it
  was not marked stale (TikTok refused it), and its refresh token has not run
  out.
  """
  def connected?(token, now \\ DateTime.utc_now())

  def connected?(%{"access_token" => access} = token, now) when is_binary(access) do
    access != "" and token["status"] != "stale" and
      not past?(parse(token["refresh_expires_at"]), now)
  end

  def connected?(_token, _now), do: false

  @doc "Whether the access token can be used as it is, with time to spare."
  def fresh?(token, now \\ DateTime.utc_now())

  def fresh?(%{"access_token" => access} = token, now) when is_binary(access) and access != "" do
    case parse(token["expires_at"]) do
      nil -> false
      expires_at -> DateTime.diff(expires_at, now, :second) > @fresh_margin_seconds
    end
  end

  def fresh?(_token, _now), do: false

  @doc "Whether there is a refresh token to exchange (and TikTok has not refused it)."
  def refreshable?(%{"refresh_token" => refresh} = token) when is_binary(refresh),
    do: refresh != "" and token["status"] != "stale"

  def refreshable?(_token), do: false

  @doc """
  Whether the refresh token runs out within `days` (or its end is not known):
  the refresh worker's rule for keeping a seldom-used connection alive.
  """
  def refresh_due?(token, days, now \\ DateTime.utc_now()) do
    case parse(token["refresh_expires_at"]) do
      nil -> true
      expires_at -> DateTime.diff(expires_at, now, :day) < days
    end
  end

  @doc "What to call the account: `@username`, else the nickname, else \"TikTok\"."
  def display_name(%{"username" => username}) when is_binary(username) and username != "",
    do: "@" <> username

  def display_name(%{"nickname" => nickname}) when is_binary(nickname) and nickname != "",
    do: nickname

  def display_name(_token), do: "TikTok"

  defp after_seconds(now, seconds) when is_integer(seconds),
    do: now |> DateTime.add(seconds, :second) |> DateTime.to_iso8601()

  defp after_seconds(_now, _seconds), do: nil

  defp past?(nil, _now), do: false
  defp past?(at, now), do: DateTime.compare(at, now) != :gt

  defp parse(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, at, _offset} -> at
      _ -> nil
    end
  end

  defp parse(_value), do: nil
end
