import Config
config :mehungry, Oban, testing: :manual

# Capture emails in-process so tests can assert on them (Swoosh.TestAssertions).
config :mehungry, Mehungry.Mailer, adapter: Swoosh.Adapters.Test

# Only in tests, remove the complexity from the password hashing algorithm
config :bcrypt_elixir, :log_rounds, 1

# Each checkout tests against its own database and endpoint port (6-L): two
# sessions running `mix test` at once — the main tree and a worktree, or two
# worktrees — shared one database and port 4002 and starved each other (60–230
# "connection not available" failures per full run, or :eaddrinuse). The suffix
# is MIX_TEST_SUFFIX when set, else the part of the checkout's folder name after
# "mehungry_umbrella" ("mehungry_umbrella-p6" → "p6"); the main tree keeps the
# plain name and port 4002. `mix test` creates and migrates the database itself.
test_suffix =
  case System.get_env("MIX_TEST_SUFFIX") do
    suffix when is_binary(suffix) and suffix != "" ->
      suffix

    _ ->
      case __DIR__ |> Path.join("..") |> Path.expand() |> Path.basename() do
        "mehungry_umbrella" <> rest -> rest
        _ -> ""
      end
  end
  |> String.downcase()
  |> String.replace(~r/[^a-z0-9]+/, "_")
  |> String.trim("_")

test_db_suffix = if test_suffix == "", do: "", else: "_" <> test_suffix
test_port = if test_suffix == "", do: 4002, else: 4100 + :erlang.phash2(test_suffix, 800)

# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :mehungry, Mehungry.Repo,
  username: "postgres",
  password: "postgres",
  database: "mehungry_server_test#{test_db_suffix}#{System.get_env("MIX_TEST_PARTITION")}",
  hostname: "localhost",
  pool: Ecto.Adapters.SQL.Sandbox,
  # Up to 32 async test modules share the pool; at Ecto's default 10 the web
  # suite dropped ~100 requests after a 100 ms wait. 20 stays well inside
  # Postgres' 100 connections next to a dev server and another checkout's run;
  # a queued request waits up to 5 s instead of failing (6-L).
  pool_size: 20,
  queue_target: 5_000,
  queue_interval: 10_000,
  types: Mehungry.PostgrexTypes

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :mehungry_web, MehungryWeb.Endpoint,
  http: [port: test_port],
  server: true,
  secret_key_base: String.duplicate("a", 64)

config :mehungry, :sql_sandbox, true

# No backoff between HTTP retries (FDC, Entrez, PubTator, PubChem): a test
# exercising a retry otherwise sleeps 1 s + 2 s holding a sandbox connection
# (6-L). The clients read it at compile time.
config :mehungry, :http_retry_base_ms, 0
# …and no pacing between USDA calls in the reconciliation sweep (6 s per test).
config :mehungry, :fdc_pace_ms, 0

# Keep PromEx enabled in tests so GET /metrics exercises its real scrape path,
# but skip the polled BEAM/Application startup delay for a deterministic scrape.
config :mehungry_web, MehungryWeb.PromEx, manual_metrics_start_delay: :no_delay

# Open Food Facts client is stubbed in tests — no network calls
config :mehungry, :off_client, Mehungry.FoodData.OpenFoodFacts.ClientStub

# Embedding client stubbed in tests (no OpenAI key) so RecipeVectorSearch runs
# its real vector-search path deterministically instead of degrading to FTS.
config :mehungry, :embedding_client, Mehungry.AI.EmbeddingClientStub

# PubChem PUG REST is stubbed per-test via the `:pubchem_http_adapter` seam; pin a
# deterministic base URL so no test can accidentally reach the real API.
config :mehungry, :pubchem_base_url, "http://pubchem.test/rest/pug"
# Lift the local 5 req/s throttle so the shared rate-limit window never trips
# across fast async tests (retry/throttle is exercised via stubbed HTTP 503s).
config :mehungry, :pubchem_rate_limit, 1_000_000

# NCBI Entrez E-utilities is stubbed per-test via the `:entrez_http_adapter` seam;
# pin a deterministic base URL and lift the local rate throttle for fast tests.
config :mehungry, :entrez_base_url, "http://entrez.test/entrez/eutils"
config :mehungry, :entrez_rate_limit, 1_000_000

# NCBI PubTator3 is stubbed per-test via the `:pubtator_http_adapter` seam; pin a
# deterministic base URL and lift the local rate throttle for fast tests.
config :mehungry, :pubtator_base_url, "http://pubtator.test/research/pubtator3-api"
config :mehungry, :pubtator_rate_limit, 1_000_000

# Instagram Graph API client + social media publisher are stubbed in tests
config :mehungry, :instagram_client, Mehungry.Social.Instagram.ClientStub
# No real waiting between Instagram's "is the image ready?" checks in tests.
config :mehungry, :instagram_publish_wait, interval_ms: 0
config :mehungry, :instagram_reel_wait, interval_ms: 0, checks: 3
config :mehungry, :facebook_reel_wait, interval_ms: 0, checks: 3
config :mehungry, :pinterest_video_wait, interval_ms: 0, checks: 3
config :mehungry, :tiktok_video_wait, interval_ms: 0, checks: 3
config :mehungry, :social_media_publisher, Mehungry.Social.PublisherStub
config :mehungry, :social_post_stats_fetcher, Mehungry.Social.PostStats.FetcherStub

# Google Calendar API client is stubbed in tests — no network calls.
config :mehungry, :google_calendar_client, Mehungry.Professionals.GoogleCalendar.ClientStub

# Expo push client is stubbed in tests — no network calls.
config :mehungry, :expo_push_client, Mehungry.Notifications.ExpoPushClientStub

# Pinterest v5 HTTP client is stubbed in tests — no network calls. Tests control
# responses per request via the `:pinterest_http_stub` app config key.
config :mehungry, :pinterest_http_client, Mehungry.Social.PinterestHttpStub

# TikTok's HTTP client likewise (`:tiktok_http_stub`).
config :mehungry, :tiktok_http_client, Mehungry.Social.TikTokHttpStub

# Facebook Graph HTTP client (posting to a Page, the Page connection check) is
# stubbed in tests — no network calls. Tests control responses per request via
# the `:facebook_http_stub` app config key.
config :mehungry, :facebook_http_client, Mehungry.Social.FacebookHttpStub

# Taxonomy classifier is stubbed in tests — no AI/API calls
config :mehungry, :taxonomy_classifier, Mehungry.AI.TaxonomyClassifierStub

# Recipe meal-role classifier is stubbed in tests — no AI/API calls
config :mehungry, :meal_role_classifier, Mehungry.AI.RecipeMealRoleClassifierStub

# Recipe prep/cook time estimator is stubbed in tests — no AI/API calls
config :mehungry, :recipe_time_estimator, Mehungry.AI.RecipeTimeEstimatorStub

# Recipe filter (Food.RecipeQuality): the AI judge is stubbed, and the on-save
# check is off by default — the shared fixtures save one-ingredient recipes, which
# the filter would (rightly) keep private. Its own tests switch it on.
config :mehungry, :recipe_quality_judge, Mehungry.AI.RecipeQualityJudgeStub
config :mehungry, :recipe_quality_on_save, false

# The client-plan rules of a nutritionist's AI draft (no dish twice in a day,
# both snacks every planned day — P2-05) are off here: the worker and flow tests
# script deliberately minimal plans. Their own tests switch them on.
config :mehungry, :client_plan_rules, []

# Mined-fact relevance classifier is stubbed in tests — no AI/API calls
config :mehungry, :fact_relevance_classifier, Mehungry.AI.FactRelevanceClassifierStub

# S3 seed-file fetcher is stubbed in tests — no S3/network calls
config :mehungry, :seed_file_fetcher, Mehungry.FoodData.Usda.SeedFileFetcherStub

# MyPlate recipe API client is stubbed in tests — no network calls. Tests control
# responses via the `:myplate_client_slugs` / `:myplate_client_recipes` app config keys.
config :mehungry, :myplate_client, Mehungry.FoodData.MyPlate.ClientStub

# Project Gutenberg book-download client is stubbed in tests — no network calls.
# Tests control per-book text via the `:gutenberg_client_books` app config key.
config :mehungry, :gutenberg_client, Mehungry.FoodData.Gutenberg.ClientStub

# UniTools dataset loader is stubbed in tests — no bundled-file reads. Tests
# control the per-dataset wrapper map via the `:unitools_client_datasets` key.
config :mehungry, :unitools_client, Mehungry.FoodData.UniTools.ClientStub

# Batch-PMID analysis extractor is stubbed in tests — no network calls
config :mehungry, :extractor_client, Mehungry.Extractor.ClientStub

# Biomed-fact-miner client is stubbed in tests — no network calls. Tests control
# the returned FactSheet + reachability via the `:fact_miner_stub_*` app config keys.
config :mehungry, :fact_miner_client, Mehungry.FactMining.ClientStub

# Insight-video render service is stubbed in tests — no network calls.
config :mehungry, :insight_video_client, Mehungry.InsightVideo.ClientStub

# Chrome
# default
config :wallaby,
  opt_app: :mehungry_web,
  chromedriver: [headless: System.get_env("CI") == "true"],
  driver: Wallaby.Chrome

# Selenium
# config :wallaby, driver: Wallaby.Selenium

config :libcluster, topologies: []

# Print only warnings and errors during test
config :logger, level: :warning

# A dummy token so the local-AI REST API guard is exercisable in tests.
config :mehungry, :local_ai_api_token, "test-local-ai-token"

# A dummy token so the Prometheus /metrics guard is exercisable in tests.
config :mehungry, :metrics_api_token, "test-metrics-token"

# A dummy token so the public system-integration API guard is exercisable in tests.
config :mehungry, :public_api_token, "test-public-api-token"

# Never load the Bumblebee QA model in the test suite — extraction falls back to the
# rule-based path (MehungryLocalAi.QA.available? is false).
config :mehungry_local_ai, start_qa: false

# Don't run the pipeline run-reconciler at boot in tests — it would query the DB
# outside the Ecto sandbox before any test checks out a connection.
config :mehungry, reconcile_runs_on_boot: false

# The anonymous-session aggregator is a global GenServer that writes a daily
# counter row when a tracked LiveView process dies. In the suite, LiveView tests
# run in Ecto's `{:shared, self()}` sandbox mode, so a late `:DOWN` would write a
# stray row into whichever unrelated test currently owns the shared connection —
# flaky pollution of the Meta tests. Default the aggregator's write OFF here; the
# two tests that assert the end-to-end path flip it back on for themselves.
config :mehungry, session_metrics_recording: false

# Give the storage facade a base URL so `Storage.public_url/1` can resolve an
# object key into a real public URL (the recipe-image upload path needs this).
# `service_role_key` is deliberately left unset so `Storage.configured?/0` stays
# false — the upload-not-configured endpoint behavior is still exercised.
config :mehungry, :storage,
  backend: :supabase,
  supabase_url: "https://test.supabase.co",
  bucket: "media",
  private_bucket: "mehungry-private"
