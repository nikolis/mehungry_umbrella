# Operations

## Deploy pipeline

**Fly.io** (`fly.toml`, app `m3hungry`, region `lhr`): `fly deploy` builds the
`Dockerfile` into a Phoenix release and does a **rolling** deploy across 2
`shared-cpu-1x`/1GB machines, gated on the `GET /health` liveness probe.
Migrations run in a one-off machine via `[deploy] release_command`
(`/app/bin/mehungry_umbrella eval MehungryWeb.Release.migrate`) **before** the
new release goes live. The machines are an Erlang cluster (libcluster; see
`architecture.md` → *Clustering*), so old and new releases exchange PubSub
messages mid-deploy — keep message shapes backward compatible. PostgreSQL is **Supabase** (session pooler, see `CLAUDE.md`
→ *Deployment Notes*).

> **History:** previously AWS ECS/ECR + RDS. The leftover `task-definition.json`
> / `migrator/` artifacts are from that era; `fly.toml` is the live config.

## Environment variables

See the canonical list in `CLAUDE.md` (Environment Variables section):
database, `SECRET_KEY_BASE`, `ANTHROPIC_API_KEY`, Stripe keys/price IDs, AWS
credentials + assets bucket, Facebook/Google/Instagram OAuth, optional
`FDC_API_KEY` / `OPENAI_API_KEY`, optional Turnstile keys.

## Secrets hygiene

- Never keep secrets in repo-root scratch files. `.gitignore` now blocks
  `secret_*.txt`, `*.log`, `output*.txt`.
- **2026-07-18**: a `secret_anthropic.txt` containing an Anthropic API key
  sat unignored in the repo root (never committed). The file was deleted;
  the key should be rotated.
- The legacy hardcoded FDC API key fallback was removed from the USDA clients
  (2026-07-19); `FDC_API_KEY` must be set and the leaked key rotated at USDA.

## Local testing

- `mix test` from the umbrella root. Wallaby feature tests
  (`apps/mehungry_web/test/features/`, `test/mehungry_web/features/`) need
  `chromedriver` on `PATH` — the repo no longer vendors
  `chromedriver-linux64/`. Install a chromedriver matching your Chrome and
  ensure it is on `PATH`; without it the feature tests fail with
  "invalid session id" (a known pre-existing local condition).
- Wallaby config: `config/test.exs`.
- **Each checkout has its own test database and port (6-L).**
  - The main tree uses `mehungry_server_test` on port 4002.
  - A worktree named `mehungry_umbrella-<x>` uses `mehungry_server_test_<x>` on a port
    between 4100 and 4899 derived from `<x>`. `MIX_TEST_SUFFIX` overrides the suffix.
  - Two sessions can therefore run `mix test` at the same time without the
    "connection not available" floods or `:eaddrinuse` they used to cause.
  - `mix test` creates and migrates the database on its first run.
  - `mix ecto.drop` removes a worktree's database once the worktree is gone
    (`MIX_ENV=test MIX_TEST_SUFFIX=<x> mix ecto.drop`).
- **No retry backoff in tests.** `config :mehungry, :http_retry_base_ms, 0`
  (compile-time) removes the 1 s / 2 s waits between retries in the FDC, Entrez,
  PubTator and PubChem clients. A test exercising a retry used to sleep 3 s while
  holding its sandbox connection.
- `config :mehungry, :fdc_pace_ms, 0` removes the 250 ms pause between USDA calls
  in the ingredient reconciliation sweep, which cost 6 s per test.
- The test pool is 20 connections, and a queued request waits up to 5 s
  (`queue_target`). At Ecto's default of 10, the web suite's async tests dropped
  about 100 requests after a 100 ms wait.
- `BasketChannelTest` waits up to 1 s for each channel push (`assert_push`
  defaults to 100 ms).
- Result (2026-12-10): a full `mix test` passes in one run, with no re-runs, in
  about 2 minutes instead of about 3.
- The test helpers seed the base languages (`En`, `Gr`). Some tests assumed them,
  and they existed only because an earlier test happened to commit them, so a
  fresh database failed those tests depending on run order.

## Admin maintenance tooling

- `/professional/maintenance` (admin-gated) triggers the one-off backfills in
  `apps/mehungry/lib/mehungry/maintenance_utils/` (mass/volume unit
  backfills). They are kept because the admin UI reaches them; retire them
  via a product decision, not a dead-code sweep.
- `/professional/files` (`S3BrowserLive`) browses the assets bucket via
  `Mehungry.S3` and can enqueue bulk imports through
  `SeedsGenWorkerServer`.
- Mix tasks: `dedupe_aliases`, `import_off_products`, `knowledge.schemas`,
  `translate_ingredients`.
