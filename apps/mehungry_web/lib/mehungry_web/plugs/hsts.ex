defmodule MehungryWeb.Plugs.Hsts do
  @moduledoc """
  Sends `Strict-Transport-Security` so browsers only ever talk to the site over
  HTTPS (and skip the `http://` → `https://` redirect hop on later visits).

  Enabled by `config :mehungry_web, :hsts_max_age` (seconds), which is set
  only in `config/prod.exs` — dev and test run over plain HTTP on localhost.
  We do not use `force_ssl` for this: on Fly, TLS ends at the proxy and the
  internal `/health` check arrives over HTTP, which `Plug.SSL` would redirect.
  Fly's `force_https` already does the http→https redirect at the edge.

  `includeSubDomains` / `preload` are deliberately left off: they pin every
  subdomain to HTTPS for a year, which can't be undone quickly. Add them only
  once every `*.m3hungry.com` host is confirmed HTTPS-only.
  """
  @behaviour Plug

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    case Application.get_env(:mehungry_web, :hsts_max_age) do
      max_age when is_integer(max_age) and max_age > 0 ->
        Plug.Conn.put_resp_header(conn, "strict-transport-security", "max-age=#{max_age}")

      _ ->
        conn
    end
  end
end
