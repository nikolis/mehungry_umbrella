# Object storage (`Mehungry.Storage`)

All image/media storage goes through the **`Mehungry.Storage`** facade — never
raw `ExAws.S3` or inline HTTP. The active backend is a single config flip, which
is what made the AWS S3 → Supabase Storage migration a runtime cutover rather
than a code change.

## Backends

`config :mehungry, :storage, backend:` selects the implementation:

| backend | module | reads/writes | browser upload |
|---|---|---|---|
| `:s3` (legacy) | `Mehungry.Storage.S3` | AWS bucket via `Mehungry.S3`/ExAws | sigv4 POST policy (`MehungryWeb.SimpleS3Upload`) |
| `:supabase` | `Mehungry.Storage.Supabase` | Supabase Storage REST (`service_role`) | signed PUT URL |

Both implement `Mehungry.Storage.Behaviour`. Tests/rollback can hard-pin a
module via `config :mehungry, :storage_impl, MyStub` (same seam style as
`:instagram_client`).

Keys are **bucket-relative paths** (e.g. `recipe_images/<uuid>.jpg`); the bucket
lives in config. The key layout (`recipe_images/`, `profile_photos/`,
`practice_logos/`, `article_images/`, `avatars/`) is identical across backends so a copied object
keeps its key and its URL maps 1:1.

## Two buckets: public + private

Every facade call accepts `bucket: :private` in `opts` (default = the public
media bucket):

- **`media`** (public) — recipe/profile/article images; world-readable
  permanent URLs via the `/storage/v1/object/public/…` path (`public_url/2`).
- **`mehungry-private`** (`SUPABASE_PRIVATE_BUCKET`, `public = false`,
  `allowed_mime_types` = jpeg/png/webp/heic **and `application/pdf`**, 10 MB cap)
  — **sensitive media**: §19 progress (body) photos under `progress_photos/`, and
  documents nutritionists attach to a client file (outside review D-1) under
  `client_files/<professional_id>/<client_user_id>/` (PDF, JPG, PNG, WebP, up to
  10 MB). **`application/pdf` must be in the bucket's allowed MIME types (set in
  the Supabase dashboard, dev and prod) before D-1 is deployed**, or PDF uploads
  are refused by the bucket. No public
  path exists; reads go through **short-lived signed URLs**:
  - `Storage.signed_url(key, expires_in, bucket: :private)` — single key
    (`POST /storage/v1/object/sign/<bucket>/<key>`);
  - `Storage.signed_urls(keys, expires_in, bucket: :private)` — bulk, one
    upstream call, returns `%{key => url}` (used by entry listings / photo
    markers so a list render costs one HTTP round-trip).

  The owner's own reads are signed for ~1 h; a nutritionist reading the photos
  a client shared with them (outside review D-4,
  `Progress.shared_photos_for_professional/2`) gets ~10-minute URLs, re-signed
  on each load or open. A client-file document is signed for 10 minutes only
  when the nutritionist clicks **Open** (`GET /nutritionist/client-documents/:id`
  → `Professionals.client_attachment_url/2`), never while a page renders.
  The private bucket's one longer TTL is **7 days**, used only for the
  documents in the data subject's own "Download a copy" of a file kept about
  them (`ClientAttachments.export_entries/1`; the JSON says when the links end
  and is sent `no-store`).

  Deletion: deleting a client-file document deletes its object; deleting the
  whole client file (`Professionals.delete_client_record/1`) or an account
  (`Accounts.Admin.delete_user/1`, the client's or the nutritionist's) deletes
  the objects of every document on those files, after the database delete
  succeeds (best effort, a failure is logged without the key). Account deletion
  does **not** yet delete the account's progress-photo objects.

  Uploads target it the same way (`signed_upload(key, bucket: :private)`,
  `MehungryWeb.Uploads.meta(entry, key, size, bucket: :private)`); those
  results carry `public_url: nil` — consume on `:key` and store only the
  storage key. URL policy for progress photos lives in `Mehungry.Progress`
  (`photo_url/1` — the single place both LiveView and REST derive photo URLs;
  opt-in revocable share links via `share_photo/2` + `GET /shared/photos/:token`).

  The legacy `:s3` backend has **no** private bucket — `bucket: :private`
  raises in `Mehungry.Storage.S3` (put/get/delete/sign) rather than silently
  storing a sensitive object world-readable. **But** `MehungryWeb.Uploads.meta/4`
  ignores `bucket:` on `:s3` (it builds the legacy POST policy for the public AWS
  bucket), so direct browser uploads of private media must never run on the
  `:s3` backend. Production runs `:supabase`.

No RLS policies exist on `storage.objects`: all server access uses the
`service_role` key, and clients only ever hold key-scoped signed upload/read
URLs, so anonymous requests to the private bucket 400/404.

One-off migration of the pre-private-bucket progress photos:
`mix progress.migrate_photos` (prod:
`fly ssh console -C '/app/bin/mehungry_umbrella eval "Mehungry.Progress.PhotoMigration.run()"'`) —
copies each object public → private, deletes the public original, clears the
row's `url`. Idempotent; old public URLs may linger briefly in the CDN cache.

> The USDA **seed-file** import tooling (`S3BrowserLive`, `SeedFileImportWorker`,
> `FoodData.Usda.SeedFiles`) is a *separate* S3 concern — it browses the USDA
> data bucket and is intentionally **not** part of this facade or the migration.

## Resized images for display (`MehungryWeb.ImageUrls`)

Photos are stored at their uploaded size (phone originals up to ~3000px, 0.2–3 MB) and
are never resized on upload. For display, `MehungryWeb.ImageUrls.resized/2` and
`srcset/2` rewrite our own public URLs
(`…/storage/v1/object/public/<bucket>/<key>`) to Supabase's image-transformation
endpoint (`…/storage/v1/render/image/public/<bucket>/<key>?width=W&resize=contain&quality=75`).
`resize=contain` keeps the aspect ratio and never upscales (width alone defaults to
`cover`, which **crops** to the original height — don't drop it). Browsers that send
`Accept: image/webp` get WebP: e.g. 935 KB → 38 KB at 640px.

- Only `https://*.supabase.co/storage/v1/object/public/…` URLs without a query are
  rewritten; OAuth avatars, `/images/*`, signed/private URLs and remote origins pass through.
- Used by the feed cards, recipe cards + recipe hero (`fetchpriority="high"`, the LCP
  element), food pages + `/foods` gallery, meal-plan cards/hero, blueprint recipe lines.
- Requires a paid Supabase plan (transformations). Billing is per distinct origin image
  transformed per month beyond the included quota, not per request; variants are CDN-cached.
- Kill switch: `config :mehungry_web, :image_transforms, false` → original URLs everywhere.

## Config / env

```
STORAGE_BACKEND=supabase            # s3 (default) | supabase
SUPABASE_URL=https://<ref>.supabase.co
SUPABASE_SERVICE_ROLE_KEY=...       # server-only secret, never sent to clients
SUPABASE_STORAGE_BUCKET=media       # public bucket
SUPABASE_PRIVATE_BUCKET=mehungry-private  # private bucket (signed-URL reads only)
```

Legacy AWS vars (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`,
`AWS_ASSETS_BUCKET_NAME`) stay set through the migration grace period so old URLs
still resolve and rollback is a flag flip.

## Browser direct uploads

LiveView `allow_upload(..., external: &presign/2)` callbacks call
`MehungryWeb.Uploads.meta/3`, which returns backend-appropriate metadata always
carrying `:public_url`. Consume callbacks are therefore backend-agnostic:

```elixir
consume_uploaded_entries(socket, :image, fn %{public_url: url}, _ -> {:ok, url} end)
```

JS uploaders live in `assets/js/uploaders.js` (`Uploaders.S3`, `Uploaders.Supabase`).

## Migration (one-off, Phase 4)

1. **Copy bytes** S3 → Supabase, same keys: `mix storage.copy_to_supabase`
   (idempotent `x-upsert`; `--dry-run` first). rclone is the faster alternative
   for large buckets.
2. **Rewrite DB URLs**: `mix storage.rewrite_urls` (dry run) → `--commit`.
   Rewrites only AWS-owned URLs to the Supabase public URL for the same key,
   across `recipes`, `professional_profiles`, `articles`, `article_paragraphs`,
   `posts`. Idempotent; writes a reversible `table,column,id,old,new` CSV.

### Cutover order
Deploy (backend still `:s3`) → copy bytes → rewrite URLs (dry-run, review,
commit) → flip `STORAGE_BACKEND=supabase` → keep S3 readable for a grace period →
decommission S3 once no `amazonaws.com` URLs remain.
