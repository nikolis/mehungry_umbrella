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

  @doc """
  Identity fields merged into the sitewide Organization node: the alternate
  brand spellings, the support contact, and `sameAs` — one entry per configured
  public social profile, omitted while none is configured.
  """
  def organization_identity do
    %{"alternateName" => ["Mehungry", "m3hungry"]}
    |> put_contact(Application.get_env(:mehungry_web, :contact_email))
    |> put_same_as(social_profiles())
  end

  @doc "Configured public social profiles, as `%{name: _, url: _}` maps."
  def social_profiles, do: Application.get_env(:mehungry_web, :social_profiles, [])

  defp put_contact(node, email) when is_binary(email) and email != "" do
    Map.put(node, "contactPoint", %{
      "@type" => "ContactPoint",
      "contactType" => "customer support",
      "email" => email,
      "availableLanguage" => ["en", "el"]
    })
  end

  defp put_contact(node, _), do: node

  defp put_same_as(node, []), do: node
  defp put_same_as(node, profiles), do: Map.put(node, "sameAs", Enum.map(profiles, & &1.url))

  @doc "The sitewide Organization node's `@id`, for `publisher` / `author` references."
  def organization_ref, do: %{"@id" => @base_url <> "/#organization"}
end
