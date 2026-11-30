defmodule MehungryWeb.SeoUrls do
  @moduledoc """
  Absolute, locale-prefixed URLs for structured data (JSON-LD).

  Every public page canonicalizes to `https://www.m3hungry.com/<locale>/…`, so
  any URL we publish in schema.org markup must use that same form. An
  unprefixed URL (`/browse/12`) is a non-canonical duplicate that costs
  crawlers a redirect hop and splits signals.
  """

  @base_url "https://www.m3hungry.com"

  @doc "The canonical origin, without a trailing slash."
  def base_url, do: @base_url

  @doc """
  The absolute canonical URL for `path` (which must start with `/`) under
  `locale`. An unsupported or missing locale falls back to the default.

      iex> MehungryWeb.SeoUrls.url("el", "/browse/12")
      "https://www.m3hungry.com/el/browse/12"
  """
  def url(locale, path) when is_binary(path) do
    locale =
      if MehungryWeb.Locale.supported?(locale), do: locale, else: MehungryWeb.Locale.default()

    @base_url <> "/" <> locale <> path
  end

  @doc "The sitewide Organization node's `@id`, for `publisher` / `author` references."
  def organization_ref, do: %{"@id" => @base_url <> "/#organization"}
end
