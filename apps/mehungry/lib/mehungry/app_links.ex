defmodule Mehungry.AppLinks do
  @moduledoc """
  Store links for the native mobile app — the single builder behind every
  "get the app" link, on the web (`MehungryWeb.AppLinks`) and in emails
  (`Mehungry.Accounts.UserNotifier`).

  The listings are `config :mehungry, :android_app_url` (Google Play) and
  `config :mehungry, :ios_app_url` (App Store). A Play link carries the Play
  Store language (`hl`) and an install `referrer` naming where it was shown, so
  Play Console's acquisition report tells the placements apart; an App Store
  link carries the placement as its campaign token (`ct`). See
  `docs/growth/app_links.md`.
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

  @doc "The bare App Store listing URL."
  def ios_base_url, do: Application.fetch_env!(:mehungry, :ios_app_url)

  @doc """
  The App Store listing URL as shown at `placement` on `source`. The placement
  goes in the campaign token `ct` (`<source>-<placement>`), which App Store
  Connect → App Analytics → Sources reports once the provider token
  (`config :mehungry, :ios_app_provider_token`, App Store Connect's provider
  ID) is set; without it the link still opens the listing. The App Store
  picks the page language from the visitor's own storefront, so `locale` is
  accepted only to mirror `android_url/3`.
  """
  def ios_url(source, placement, _locale) when is_binary(source) and is_binary(placement) do
    query =
      [
        {"pt", Application.get_env(:mehungry, :ios_app_provider_token)},
        {"ct", "#{source}-#{placement}"}
      ]
      |> Enum.reject(fn {_k, v} -> v in [nil, ""] end)
      |> URI.encode_query()

    ios_base_url() <> "?" <> query
  end
end
