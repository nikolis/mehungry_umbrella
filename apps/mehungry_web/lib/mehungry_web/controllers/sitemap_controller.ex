defmodule MehungryWeb.SitemapController do
  use MehungryWeb, :controller

  import Ecto.Query
  alias Mehungry.Repo
  alias Mehungry.Food.Recipe
  alias Mehungry.Food.FoundementalFoodSpecies
  alias Mehungry.Professionals.Article
  alias Mehungry.PublishedPlans

  @base_url "https://www.m3hungry.com"

  def index(conn, _params) do
    recipes =
      Repo.all(
        from(r in Recipe,
          where: is_nil(r.private) or r.private == false,
          # A recipe with no ingredients renders noindex (RecipeSeo) — keep
          # the sitemap in agreement with the page.
          where:
            r.id not in subquery(Mehungry.Food.Recipes.recipe_ids_without_ingredients_query()),
          select: %{id: r.id, updated_at: r.updated_at},
          order_by: [desc: r.updated_at]
        )
      )

    # Hashtag search-result pages are intentionally NOT sitemapped: they're thin,
    # near-duplicate internal search views (and now noindex,follow). They stay
    # crawlable via in-page links; see RecipeBrowserLive hashtag apply_action.
    species =
      Repo.all(
        from(s in FoundementalFoodSpecies,
          where: not is_nil(s.name) and s.name != "" and s.private == false,
          distinct: s.name,
          select: %{id: s.id, name: s.name, updated_at: s.updated_at},
          order_by: [asc: s.name, desc: s.updated_at]
        )
      )

    nutritionists =
      Repo.all(
        # Only profiles still public (published and on Pro — see
        # Professionals.listable_profiles_query/0).
        from(p in Mehungry.Professionals.listable_profiles_query(),
          where: not is_nil(p.slug),
          select: %{slug: p.slug, updated_at: p.updated_at},
          order_by: [asc: p.slug]
        )
      )

    articles =
      Repo.all(
        from(a in Article,
          join: p in subquery(Mehungry.Professionals.listable_profiles_query()),
          on: p.id == a.professional_profile_id,
          where: a.status == "published" and not is_nil(p.slug),
          select: %{slug: a.slug, profile_slug: p.slug, updated_at: a.updated_at},
          order_by: [desc: a.published_at]
        )
      )

    published_plans = PublishedPlans.list_public_plans()

    # The Greek food page canonicalizes to its Greek-name slug
    # (SpeciesDetailLive), so the sitemap must list that URL, not the English
    # slug under /el/ — otherwise every el food <loc> is a non-canonical URL.
    el_names = Mehungry.Food.species_translation_names("el", Enum.map(species, & &1.id))
    species = Enum.map(species, &Map.put(&1, :el_name, Map.get(el_names, &1.id)))

    xml = build_xml(recipes, species, nutritionists, articles, published_plans)

    conn
    |> put_resp_content_type("application/xml")
    |> send_resp(200, xml)
  end

  # Emit one <url> per supported locale for a bare (locale-less) content path,
  # each carrying reciprocal <xhtml:link rel="alternate" hreflang> entries + an
  # x-default, per the sitemap i18n spec. Pass a `%{locale => bare_path}` map
  # when the path differs per locale (food pages use a translated slug).
  defp localized_entries(bare_path, opts) when is_binary(bare_path) do
    MehungryWeb.Locale.supported()
    |> Map.new(&{&1, bare_path})
    |> localized_entries(opts)
  end

  defp localized_entries(paths, opts) when is_map(paths) do
    locales = MehungryWeb.Locale.supported()
    default = MehungryWeb.Locale.default()

    alternates =
      Enum.map(locales, fn loc -> {loc, alt_url(paths[loc], loc)} end) ++
        [{"x-default", alt_url(paths[default], default)}]

    links =
      Enum.map_join(alternates, "", fn {hreflang, href} ->
        "\n  <xhtml:link rel=\"alternate\" hreflang=\"#{hreflang}\" href=\"#{href}\" />"
      end)

    Enum.map_join(locales, "\n", fn loc -> url_entry(alt_url(paths[loc], loc), links, opts) end)
  end

  # Percent-encoded (Greek slugs) — the sitemap protocol wants escaped URLs,
  # and it's the form crawlers request anyway.
  defp alt_url(bare_path, locale),
    do: @base_url <> URI.encode(MehungryWeb.Locale.swap_path(bare_path, locale))

  defp url_entry(loc, alt_links, opts) do
    lastmod = if v = opts[:lastmod], do: "\n  <lastmod>#{v}</lastmod>", else: ""
    changefreq = opts[:changefreq] || "weekly"
    priority = opts[:priority] || "0.8"

    "<url>" <>
      "\n  <loc>#{loc}</loc>" <>
      lastmod <>
      alt_links <>
      "\n  <changefreq>#{changefreq}</changefreq>" <>
      "\n  <priority>#{priority}</priority>" <>
      "\n</url>"
  end

  defp build_xml(recipes, species, nutritionists, articles, published_plans) do
    today = Date.utc_today() |> to_string()

    static_urls = [
      # The nutritionist-led landing page `/` redirects to.
      localized_entries("/welcome", changefreq: "weekly", priority: "1.0"),
      # The audience pages: nutritionists (Google ads) and self-guided (Facebook ads).
      localized_entries("/for-nutritionists", changefreq: "weekly", priority: "0.9"),
      localized_entries("/eat-well", changefreq: "monthly", priority: "0.8"),
      localized_entries("/home", changefreq: "daily", priority: "1.0"),
      localized_entries("/browse", changefreq: "hourly", priority: "0.9"),
      localized_entries("/foods", changefreq: "daily", priority: "0.7"),
      localized_entries("/nutritionists", changefreq: "daily", priority: "0.7"),
      localized_entries("/meal-plans", changefreq: "daily", priority: "0.7"),
      localized_entries("/about", changefreq: "monthly", priority: "0.4"),
      localized_entries("/methodology", changefreq: "monthly", priority: "0.4"),
      localized_entries("/features", changefreq: "monthly", priority: "0.8")
    ]

    nutritionist_urls =
      Enum.map(nutritionists, fn n ->
        date = n.updated_at |> NaiveDateTime.to_date() |> to_string()

        localized_entries("/nutritionists/#{n.slug}",
          lastmod: date,
          changefreq: "weekly",
          priority: "0.6"
        )
      end)

    recipe_urls =
      Enum.map(recipes, fn r ->
        date = r.updated_at |> NaiveDateTime.to_date() |> to_string()

        localized_entries("/browse/#{r.id}",
          lastmod: date,
          changefreq: "weekly",
          priority: "0.8"
        )
      end)

    food_urls =
      species
      |> Enum.map(fn s ->
        en_slug = Mehungry.Food.species_slug(s.name)
        el_slug = if s.el_name, do: Mehungry.Food.species_slug(s.el_name), else: en_slug
        Map.merge(s, %{en_slug: en_slug, el_slug: el_slug})
      end)
      # Distinct names can still collapse onto one slug ("Cabbage" / "Cabbage "),
      # which listed the same URL several times. One entry per URL, per locale.
      |> Enum.reject(&(&1.en_slug == ""))
      |> Enum.uniq_by(& &1.en_slug)
      |> Enum.uniq_by(& &1.el_slug)
      |> Enum.map(fn s ->
        date = s.updated_at |> NaiveDateTime.to_date() |> to_string()

        paths =
          Map.new(MehungryWeb.Locale.supported(), fn loc ->
            {loc, "/foods/" <> if(loc == "el", do: s.el_slug, else: s.en_slug)}
          end)

        localized_entries(paths,
          lastmod: date,
          changefreq: "monthly",
          priority: "0.5"
        )
      end)

    article_urls =
      Enum.map(articles, fn a ->
        date = a.updated_at |> NaiveDateTime.to_date() |> to_string()

        localized_entries("/nutritionists/#{a.profile_slug}/articles/#{a.slug}",
          lastmod: date,
          changefreq: "monthly",
          priority: "0.6"
        )
      end)

    plan_urls =
      Enum.map(published_plans, fn p ->
        date = p.updated_at |> NaiveDateTime.to_date() |> to_string()

        localized_entries("/meal-plans/#{p.slug}",
          lastmod: date,
          changefreq: "monthly",
          priority: "0.7"
        )
      end)

    # Nutrient-claim filter pages ("foods high in iron", …). Only the curated chip
    # shortlist is listed — the other NRV nutrients stay reachable via
    # /search/nutrient/:slug but aren't sitemapped, to avoid thin pages.
    nutrient_urls =
      Enum.map(MehungryWeb.RecipeBrowserLive.Index.chip_nutrients(), fn label ->
        localized_entries("/search/nutrient/#{Mehungry.Food.claim_slug(label)}",
          lastmod: today,
          changefreq: "weekly",
          priority: "0.6"
        )
      end)

    all_urls =
      Enum.join(
        static_urls ++
          recipe_urls ++
          food_urls ++ nutritionist_urls ++ article_urls ++ plan_urls ++ nutrient_urls,
        "\n"
      )

    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" <>
      "<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\" xmlns:xhtml=\"http://www.w3.org/1999/xhtml\">\n" <>
      all_urls <>
      "\n</urlset>"
  end
end
