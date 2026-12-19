defmodule MehungryWeb.RobotsControllerTest do
  use MehungryWeb.ConnCase, async: true

  test "GET /robots.txt serves the crawl rules and the sitemap", %{conn: conn} do
    conn = get(conn, "/robots.txt")
    body = response(conn, 200)

    assert ["text/plain" <> _] = get_resp_header(conn, "content-type")
    assert body =~ "User-agent: *"
    assert body =~ "Sitemap: https://www.m3hungry.com/sitemap.xml"
    # Private areas, both unprefixed and locale-prefixed.
    assert body =~ "Disallow: /professional/"
    assert body =~ "Disallow: /calendar"
    assert body =~ "Disallow: /*/calendar"
    # Public, indexable surfaces stay open.
    refute body =~ ~r{Disallow: /(\*/)?foods}
    refute body =~ ~r{Disallow: /(\*/)?nutritionists}
    refute body =~ ~r{Disallow: /(\*/)?welcome}
    # The product facts for AI assistants are named and not blocked.
    assert body =~ "https://www.m3hungry.com/llms.txt"
    refute body =~ ~r{Disallow: /(\*/)?llms}
  end
end
