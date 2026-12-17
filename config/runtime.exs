import Config

# AWS credentials and bucket are read at runtime so that values exported
# in the shell (e.g. phxserver.sh) are picked up on every startup rather
# than being baked in at compile time.
config :mehungry,
  anthropic_api_key: System.get_env("ANTHROPIC_API_KEY", ""),
  fdc_api_key: System.get_env("FDC_API_KEY", ""),
  # Optional NCBI API key — lifts the rate ceiling from 3 to 10 req/s for both the
  # Entrez crawler and the PubTator3 annotator (same NCBI host); works without it.
  entrez_api_key: System.get_env("NCBI_API_KEY"),
  openai_api_key: System.get_env("OPENAI_API_KEY", ""),
  # Black Forest Labs (FLUX) API key — powers the FLUX recipe-cover image
  # provider. Only consulted when the active provider is :flux; empty = the
  # Flux provider fails fast with a friendly "not configured" error. Reads
  # BFL_KEY (the exported name) first, with BFL_API_KEY as a fallback alias.
  bfl_api_key: System.get_env("BFL_KEY") || System.get_env("BFL_API_KEY", ""),
  # Which backend generates recipe cover images: "openai" (gpt-image-2, default)
  # or "flux" (FLUX 2 pro). Lets us A/B the two on live recipes and flip the
  # default without a deploy once FLUX is validated.
  recipe_image_provider:
    (case System.get_env("RECIPE_IMAGE_PROVIDER") do
       "flux" -> :flux
       _ -> :openai
     end),
  # Optional Expo push access token — only needed if Expo "enhanced security" is
  # enabled for the project; the push send works without it otherwise.
  expo_access_token: System.get_env("EXPO_ACCESS_TOKEN"),
  stripe_secret_key: System.get_env("STRIPE_SECRET_KEY", ""),
  stripe_webhook_secret: System.get_env("STRIPE_WEBHOOK_SECRET", ""),
  # Signing secret of the separate **Connect** webhook endpoint (events on the
  # nutritionists' connected accounts: account.updated, deauthorized). Same URL
  # as the platform endpoint; the handler accepts either secret.
  stripe_connect_webhook_secret: System.get_env("STRIPE_CONNECT_WEBHOOK_SECRET", ""),
  # Currencies subscription prices are shown and charged in. Add `gbp` only
  # after its amounts are on the Stripe prices
  # (`Billing.StripeHandler.ensure_currency_options/0`).
  subscription_currencies:
    System.get_env("SUBSCRIPTION_CURRENCIES", "eur")
    |> String.split(",", trim: true)
    |> Enum.map(&(&1 |> String.trim() |> String.downcase())),
  # Optional pin for the stable v1 Stripe calls ("" = account default).
  stripe_api_version: System.get_env("STRIPE_API_VERSION", ""),
  stripe_pro_price_id: System.get_env("STRIPE_PRO_PRICE_ID", ""),
  stripe_pro_yearly_price_id: System.get_env("STRIPE_PRO_YEARLY_PRICE_ID", ""),
  stripe_nutritionist_price_id: System.get_env("STRIPE_NUTRITIONIST_PRICE_ID", ""),
  stripe_nutritionist_yearly_price_id: System.get_env("STRIPE_NUTRITIONIST_YEARLY_PRICE_ID", ""),
  # Cloudflare Turnstile CAPTCHA on the registration form. When the secret key
  # is unset (dev/test), verification is skipped so local signups still work.
  turnstile_site_key: System.get_env("TURNSTILE_SITE_KEY"),
  turnstile_secret_key: System.get_env("TURNSTILE_SECRET_KEY"),
  # Google Calendar sync's event scope (default calendar.events.owned, see
  # MehungryWeb.GoogleCalendarOAuthController); set to
  # https://www.googleapis.com/auth/calendar.events to widen it again.
  google_calendar_event_scope: System.get_env("GOOGLE_CALENDAR_EVENT_SCOPE"),
  # Accounts that may connect Google Calendar while the sync is owner-only —
  # the test account given to Google's OAuth verification reviewers.
  google_calendar_testers:
    System.get_env("GOOGLE_CALENDAR_TESTERS", "")
    |> String.split(",", trim: true)
    |> Enum.map(&(&1 |> String.trim() |> String.downcase()))

# Online payment for consultations (Stripe Connect) — the production switch.
# Only set when CONSULTATION_PAYMENTS_ENABLED is present, so the compiled
# defaults (false in config.exs, true in dev.exs, per-test overrides) stand
# otherwise. Turn on/off in prod without a code change:
#   fly secrets set CONSULTATION_PAYMENTS_ENABLED=true   (or false to roll back)
case System.get_env("CONSULTATION_PAYMENTS_ENABLED") do
  nil ->
    :ok

  value ->
    config :mehungry,
           :consultation_payments_enabled,
           String.downcase(String.trim(value)) == "true"
end

# Shared-secret bearer token for the local-AI REST API (/api/local_ai/*) that the
# non-deployed mehungry_local_ai service posts full text + candidates to. Only override
# the compile-time config when the env var is actually set, so dev/test keep their
# values instead of being nilled out (this file runs in every environment).
if token = System.get_env("LOCAL_AI_API_TOKEN") do
  # Server side: the value the guard plug compares against.
  config :mehungry, :local_ai_api_token, token

  config :mehungry_web, :local_ai_api_token, token

  # Client side (only read on the GPU box; the deployed release never starts this app).
  config :mehungry_local_ai, api_token: token
end

# Shared-secret bearer token for the Prometheus scrape endpoint (GET /metrics), guarded
# by RequireMetricsToken. Only override when the env var is set, so dev/test keep their
# compile-time values (this file runs in every environment).
if metrics_token = System.get_env("METRICS_API_TOKEN") do
  config :mehungry, :metrics_api_token, metrics_token
end

# Shared-secret bearer token for the public system-integration REST API
# (e.g. GET /api/foundemental_foods), guarded by RequirePublicApiToken. Only
# override when the env var is set, so dev/test keep their compile-time values
# (this file runs in every environment).
if public_api_token = System.get_env("PUBLIC_API_TOKEN") do
  config :mehungry, :public_api_token, public_api_token
end

config :mehungry_local_ai,
  server_base_url: System.get_env("LOCAL_AI_SERVER_URL", "http://localhost:4000")

# Base URL of the mehungry_extractor batch-PMID analysis service (POST /analyze).
# A saved UI setting (Extractor.Settings) overrides this at runtime; this is the
# fallback used until one is saved.
config :mehungry,
       :extractor_base_url,
       System.get_env("EXTRACTOR_BASE_URL", "http://127.0.0.1:8000")

# Optional bearer token for /analyze (fallback until a UI setting is saved).
if token = System.get_env("EXTRACTOR_AUTH_TOKEN") do
  config :mehungry, :extractor_auth_token, token
end

# HTTP receive/connect timeout (ms) for /analyze — a large uncached batch fetches
# every PMID from PubMed/PMC and can take many minutes.
if ms = System.get_env("EXTRACTOR_TIMEOUT_MS") do
  config :mehungry, :extractor_timeout_ms, String.to_integer(ms)
end

# Base URL of the external biomed-fact-miner (POST /mine) — the source of the
# nutritionist condition research (Mehungry.FactMining). Distinct service/port
# from the extractor; falls back to the built-in default when unset.
if url = System.get_env("FACT_MINER_BASE_URL") do
  config :mehungry, :fact_miner_base_url, url
end

# Optional JWT/bearer token for the fact-miner, sent as `Authorization: Bearer …`.
# Overridden by a UI-saved Settings row; falls back to this when none exists.
if token = System.get_env("FACT_MINER_AUTH_TOKEN") do
  config :mehungry, :fact_miner_auth_token, token
end

# HTTP receive/connect timeout (ms) for /mine — one mine runs scope → gather →
# extract → verify end to end (LLM + PubMed/PMC) and can take many seconds.
if ms = System.get_env("FACT_MINER_TIMEOUT_MS") do
  config :mehungry, :fact_miner_timeout_ms, String.to_integer(ms)
end

# The insight-video render service (scripts/insight_video/server.mjs) behind the
# admin "Make video" action (Mehungry.InsightVideo). A URL/token saved on
# /professional/recipes overrides these; unset, the URL defaults to :8822.
if url = System.get_env("INSIGHT_VIDEO_BASE_URL") do
  config :mehungry, :insight_video_base_url, url
end

if token = System.get_env("INSIGHT_VIDEO_AUTH_TOKEN") do
  config :mehungry, :insight_video_auth_token, token
end

# The research browser extension: extra extension ids allowed to connect (the
# Chrome Web Store id, comma-separated) on top of the built-in one, and the
# store page shown on /nutritionist/research/extension.
if ids = System.get_env("BROWSER_EXTENSION_IDS") do
  extra = ids |> String.split(",", trim: true) |> Enum.map(&String.trim/1)

  config :mehungry_web,
         :browser_extension_ids,
         Enum.uniq(Application.get_env(:mehungry_web, :browser_extension_ids, []) ++ extra)
end

if url = System.get_env("BROWSER_EXTENSION_STORE_URL") do
  config :mehungry_web, :browser_extension_store_url, url
end

# Optional shared secret that unlocks the /test-accounts routes outside of
# dev/test. When unset, those routes 404 in staging/prod.
if token = System.get_env("TEST_ACCOUNTS_TOKEN") do
  config :mehungry_web, :test_accounts_token, token
end

# Pinterest environment switch: PINTEREST_ENV=live hits the real API,
# anything else (including unset) stays on the sandbox. Sandbox and live
# tokens are not interchangeable — accounts must be reconnected after
# switching. The OAuth token exchange and user_account lookup derive their
# host from this same key.
pinterest_api_base =
  case System.get_env("PINTEREST_ENV", "sandbox") do
    "live" -> "https://api.pinterest.com/v5"
    _ -> "https://api-sandbox.pinterest.com/v5"
  end

config :mehungry, pinterest_api_base: pinterest_api_base

# GA4 read-only pull for the weekly app-status snapshot (see docs/app_status.md
# §7.2 and Mehungry.Report.GA4). Both are optional — when unset, `mix
# report.snapshot` skips GA4 and you paste its figures by hand.
#   GA4_SA_KEY      — service-account JSON key, inline or a path to the .json file
#   GA4_PROPERTY_ID — numeric GA4 property id
config :mehungry,
  ga4_sa_key: System.get_env("GA4_SA_KEY"),
  ga4_property_id: System.get_env("GA4_PROPERTY_ID"),
  # Google Search Console pull (same service account as GA4; see
  # Mehungry.Report.SearchConsole). The organic-search leading indicator —
  # /foods impressions. Set to the exact property id: a domain property is
  # "sc-domain:m3hungry.com", a URL-prefix property is "https://www.m3hungry.com/".
  gsc_site_url: System.get_env("GSC_SITE_URL")

# Optional runtime kill switch for social publishing (see config.exs /
# Mehungry.Social). SOCIAL_PLATFORMS_DISABLED is a comma-separated list of
# platforms to force off, e.g. "instagram,pinterest". It only ever turns
# platforms off — the others keep their config.exs setting.
case System.get_env("SOCIAL_PLATFORMS_DISABLED") do
  nil ->
    :ok

  csv ->
    disabled =
      csv
      |> String.split(",", trim: true)
      |> Enum.map(&(&1 |> String.trim() |> String.downcase()))

    config :mehungry,
           :social_platforms_disabled,
           for(
             {name, key} <- [
               {"facebook", :facebook},
               {"instagram", :instagram},
               {"pinterest", :pinterest},
               {"tiktok", :tiktok}
             ],
             name in disabled,
             do: key
           )
end

# Open Food Facts (no API key; OFF requires an identifying User-Agent contact)
config :mehungry,
  off_base_url: System.get_env("OFF_BASE_URL", "https://world.openfoodfacts.org"),
  off_static_url: System.get_env("OFF_STATIC_URL", "https://static.openfoodfacts.org"),
  off_dump_dir: System.get_env("OFF_DUMP_DIR"),
  off_contact_email: System.get_env("OFF_CONTACT_EMAIL", "nikolisgal@gmail.com")

config :mehungry_web,
  aws_key_id: System.get_env("AWS_ACCESS_KEY_ID"),
  aws_secret: System.get_env("AWS_SECRET_ACCESS_KEY"),
  aws_bucket: System.get_env("AWS_ASSETS_BUCKET_NAME"),
  ga_measurement_id: System.get_env("GA_MEASUREMENT_ID", "G-JPGJG6GCSK"),
  # Optional: Google Ads tag id (AW-…) and Microsoft Clarity project id. Unset →
  # the tag is not emitted. Clarity loads only for visitors who accepted cookies.
  google_ads_id: System.get_env("GOOGLE_ADS_ID"),
  clarity_project_id: System.get_env("CLARITY_PROJECT_ID")

config :ex_aws,
  access_key_id: System.get_env("AWS_ACCESS_KEY_ID"),
  secret_access_key: System.get_env("AWS_SECRET_ACCESS_KEY"),
  region: "eu-central-1"

# Object storage backend. Supabase Storage is the default (and the only backend
# used in production); STORAGE_BACKEND=s3 selects the legacy AWS S3 path. The
# Supabase service_role key is a server-only secret — never exposed to clients.
# Skipped in :test so the deterministic config/test.exs storage values stand
# (this file would otherwise clobber them with nil env vars at boot).
if config_env() != :test do
  config :mehungry, :storage,
    backend: String.to_atom(System.get_env("STORAGE_BACKEND", "supabase")),
    supabase_url: System.get_env("SUPABASE_URL"),
    service_role_key: System.get_env("SUPABASE_SERVICE_ROLE_KEY"),
    bucket: System.get_env("SUPABASE_STORAGE_BUCKET", "media"),
    # Private bucket (public = false) for sensitive media — progress photos.
    # Objects are only readable via short-lived signed URLs (Storage.signed_url/3).
    private_bucket: System.get_env("SUPABASE_PRIVATE_BUCKET", "mehungry-private")
end

# Recipe partners: accounts that share their created recipes (Created tab, edit
# access) — see Mehungry.Accounts.RecipePartners. Format:
# "a@x.com,b@y.com;c@z.com,d@w.com". Unset = no partners.
config :mehungry,
  recipe_partner_groups:
    System.get_env("RECIPE_PARTNER_GROUPS", "")
    |> String.split(";", trim: true)
    |> Enum.map(fn group ->
      group
      |> String.split(",", trim: true)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
    end)
    |> Enum.filter(&(length(&1) >= 2))

# Android closed-testing opt-in invite (admin panel). Falls back to the
# config.exs defaults when the env vars are unset.
config :mehungry, :android_beta,
  opt_in_url:
    System.get_env(
      "ANDROID_BETA_OPT_IN_URL",
      "https://play.google.com/apps/testing/com.mehungry.app"
    ),
  group_email:
    System.get_env(
      "ANDROID_BETA_GROUP_EMAIL",
      "mehungry-android-testers@googlegroups.com"
    ),
  current_version: System.get_env("ANDROID_BETA_CURRENT_VERSION", "1.0.0")

# Cluster the Fly machines so PubSub / Presence / Oban signals reach every node
# (a shared shopping list edited on one machine updates viewers on the other).
# Each machine is named mehungry_umbrella@<FLY_PRIVATE_IP> (rel/env.sh.eex) and
# `<app>.internal` resolves to every machine's private IPv6 address.
if config_env() == :prod do
  if fly_app = System.get_env("FLY_APP_NAME") do
    config :libcluster,
      topologies: [
        fly6pn: [
          strategy: Cluster.Strategy.DNSPoll,
          config: [
            polling_interval: 5_000,
            query: "#{fly_app}.internal",
            node_basename: "mehungry_umbrella"
          ]
        ]
      ]
  end
end

if config_env() == :prod do
  config :mehungry, Mehungry.Mailer,
    adapter: Swoosh.Adapters.Mailgun,
    api_key: System.fetch_env!("MAILGUN_API_KEY"),
    # The Mailgun sending domain (the one verified in the dashboard). Defaults to
    # the app's canonical domain so the hardcoded noreply@m3hungry.com sender works.
    domain: System.get_env("MAILGUN_DOMAIN", "m3hungry.com"),
    # Region endpoint — EU is the default here (the Mailgun domain is in the EU
    # region). Set MAILGUN_BASE_URL=https://api.mailgun.net/v3 if it's a US domain.
    base_url: System.get_env("MAILGUN_BASE_URL", "https://api.eu.mailgun.net/v3")

  config :swoosh, :api_client, Swoosh.ApiClient.Hackney
end

if config_env() == :prod do
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise "SECRET_KEY_BASE environment variable is missing"

  config :mehungry_web, MehungryWeb.Endpoint,
    secret_key_base: secret_key_base,
    url: [scheme: "https", host: "www.m3hungry.com", port: 443]

  config :ueberauth, Ueberauth.Strategy.Facebook.OAuth,
    client_id: System.get_env("FACEBOOK_CLIENT_ID"),
    client_secret: System.get_env("FACEBOOK_CLIENT_SECRET")

  config :ueberauth, Ueberauth.Strategy.Google.OAuth,
    client_id: System.get_env("GOOGLE_CLIENT_ID"),
    client_secret: System.get_env("GOOGLE_CLIENT_SECRET")

  config :ueberauth, Ueberauth.Strategy.Instagram.OAuth,
    client_id: System.get_env("INSTAGRAM_CLIENT_ID"),
    client_secret: System.get_env("INSTAGRAM_CLIENT_SECRET")

  config :ueberauth, Ueberauth.Strategy.Pinterest.OAuth,
    client_id: System.get_env("PINTEREST_CLIENT_ID"),
    client_secret: System.get_env("PINTEREST_CLIENT_SECRET")

  config :ueberauth, Ueberauth.Strategy.TikTok.OAuth,
    client_key: System.get_env("TIKTOK_CLIENT_KEY"),
    client_secret: System.get_env("TIKTOK_CLIENT_SECRET")
end

if config_env() == :prod do
  database_url =
    case System.get_env("DATABASE_URL") do
      nil ->
        raise "DATABASE_URL environment variable is missing"

      value ->
        value
    end

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []
  query_args = ["SET pg_trgm.similarity_threshold = 0.3", []]

  config :mehungry, Mehungry.Repo,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "18"),
    socket_options: maybe_ipv6,
    after_connect: {Postgrex, :query!, query_args},
    types: Mehungry.PostgrexTypes
end
