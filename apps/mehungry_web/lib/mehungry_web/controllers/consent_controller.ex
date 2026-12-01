defmodule MehungryWeb.ConsentController do
  use MehungryWeb, :controller

  @cookie "cookie_consent"
  @cookie_opts [sign: true, max_age: 31_536_000, same_site: "Lax"]

  def accept(conn, _params) do
    conn
    |> put_resp_cookie(@cookie, "accepted", @cookie_opts)
    |> redirect(to: referer_or_root(conn))
  end

  def decline(conn, _params) do
    conn
    |> put_resp_cookie(@cookie, "declined", @cookie_opts)
    |> redirect(to: referer_or_root(conn))
  end

  # Back to the page the banner was on, query string included: an ad visitor
  # lands on `?utm_…&gclid=…` with consent pending, and the first consented
  # page view must still carry those tags (GA4 campaign, Google Ads click id,
  # Clarity URL filter). Only the path and query are used, never the host.
  defp referer_or_root(conn) do
    with [referer | _] <- get_req_header(conn, "referer"),
         %URI{path: "/" <> rest = path, query: query} <- URI.parse(referer),
         false <- String.starts_with?(rest, ["/", "\\"]) do
      if query in [nil, ""], do: path, else: path <> "?" <> query
    else
      _ -> "/"
    end
  end
end
