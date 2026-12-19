defmodule MehungryWeb.RobotsController do
  @moduledoc """
  Serves `/robots.txt` from code.

  It used to be a static file in `priv/static/`, but that directory is
  gitignored (it's the digest output), so the file never reached a clean build
  and production answered `/robots.txt` with a 404 — no `Sitemap:` hint and no
  `Disallow` rules for private areas. Keeping it here makes it versioned and
  always present.

  Private, per-user areas are disallowed in both their unprefixed and
  locale-prefixed (`/en/…`, `/el/…`) forms. Public, indexable surfaces
  (`/foods`, `/browse`, `/search`, `/meal-plans`, `/nutritionists`, `/welcome`)
  stay crawlable; the sitemap lists the canonical ones.

  The file ends with a comment that names `/llms.txt` (the product facts as
  plain text). It is a comment because robots.txt has no directive for it.
  """
  use MehungryWeb, :controller

  @private_paths ~w(
    /profile
    /basket
    /calendar
    /create_recipe
    /upgrade
    /users/
    /professional/
    /nutritionist/
    /admin-dashboard
    /dashboard
    /oban
    /beam_scope
    /api/
    /auth/
  )

  @locale_prefixed ~w(/profile /basket /calendar /create_recipe /upgrade)

  @body (["User-agent: *"] ++
           Enum.map(@private_paths, &"Disallow: #{&1}") ++
           Enum.map(@locale_prefixed, &"Disallow: /*#{&1}") ++
           [
             "",
             "Sitemap: https://www.m3hungry.com/sitemap.xml",
             "",
             "# What M3Hungry is and does, as plain text for AI assistants:",
             "# https://www.m3hungry.com/llms.txt",
             ""
           ])
        |> Enum.join("\n")

  def index(conn, _params) do
    conn
    |> put_resp_content_type("text/plain")
    |> put_resp_header("cache-control", "public, max-age=3600")
    |> send_resp(200, @body)
  end
end
