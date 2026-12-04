defmodule Mehungry.AppLinks do
  @moduledoc """
  Store links for the native mobile app — the single builder behind every
  "get the app" link, on the web (`MehungryWeb.AppLinks`) and in emails
  (`Mehungry.Accounts.UserNotifier`).

  The listing is `config :mehungry, :android_app_url`. Each link carries the
  Play Store language (`hl`) and an install `referrer` naming where it was
  shown, so Play Console's acquisition report tells the placements apart. See
  `docs/growth/android_app_links.md`.
  """

  @doc """
  An absolute link into the web app for emails sent from the core app, which
  has no router. `path` starts with `/`. The host is `config :mehungry,
  :site_url` (the canonical host by default).
  """
  def site_url(path \\ "") when is_binary(path) do
    Application.get_env(:mehungry, :site_url, "https://www.m3hungry.com") <> path
  end

  @doc "The bare Google Play listing URL."
  def android_base_url, do: Application.fetch_env!(:mehungry, :android_app_url)

  @doc """
  The Google Play listing URL as shown at `placement` (e.g. `"landing"`) on
  `source` (`"web"` or `"email"`), in `locale` (`"el"` → Greek, else English).
  """
  def android_url(source, placement, locale) when is_binary(source) and is_binary(placement) do
    lang = if locale == "el", do: "el", else: "en"
    referrer = URI.encode_www_form("utm_source=#{source}&utm_medium=#{placement}")

    android_base_url() <> "&hl=#{lang}&referrer=#{referrer}"
  end
end
