defmodule MehungryWeb.Endpoint do
  use Phoenix.Endpoint, otp_app: :mehungry_web

  if Application.compile_env(:mehungry, :sql_sandbox) do
    plug Phoenix.Ecto.SQL.Sandbox
  end

  use Phoenix.VerifiedRoutes,
    endpoint: MehungryWeb.Endpoint,
    router: MehungryWeb.Router

  # The session will be stored in the cookie and signed,
  # this means its contents can be read but not tampered with.
  # Set :encryption_salt if you would also like to encrypt it.
  #
  # `same_site: "Lax"` keeps the cookie off cross-site POST/DELETE requests, and
  # `secure` (prod only, set in config/prod.exs) keeps it off plain http —
  # security worklist S1-03.
  @session_options [
    store: :cookie,
    key: "_mehungry_web_key",
    signing_salt: "xbmhVuLm",
    same_site: "Lax",
    secure: Application.compile_env(:mehungry_web, :secure_session_cookie, false)
  ]

  socket "/socket", MehungryWeb.UserSocket,
    websocket: true,
    longpoll: false

  socket "/live", Phoenix.LiveView.Socket,
    websocket: [
      connect_info: [
        :peer_data,
        :trace_context_headers,
        :user_agent,
        :x_headers,
        :uri,
        session: @session_options
      ]
    ]

  # Serve at "/" the static files from "priv/static" directory.
  #
  # You should set gzip to true if you are running phx.digest
  # when deploying your static files in production.
  plug Plug.Static,
    at: "/",
    from: :mehungry_web,
    gzip: true,
    only: MehungryWeb.static_paths(),
    # Undigested requests: plain "public" in dev/test, one day in prod (prod.exs).
    cache_control_for_etags:
      Application.compile_env(:mehungry_web, :static_etag_cache_control, "public")

  plug Plug.Static, at: "/static/images", from: "media/"

  # Code reloading can be explicitly enabled under the
  # :code_reloader configuration of your endpoint.
  if code_reloading? do
    socket "/phoenix/live_reload/socket", Phoenix.LiveReloader.Socket
    plug Phoenix.LiveReloader
    plug Phoenix.CodeReloader
    plug Phoenix.Ecto.CheckRepoStatus, otp_app: :mehungry_web
  end

  plug Phoenix.LiveDashboard.RequestLogger,
    param_key: "request_logger",
    cookie_key: "request_logger"

  plug Plug.RequestId
  # Strict-Transport-Security (prod only, see the plug moduledoc).
  plug MehungryWeb.Plugs.Hsts
  # plug MehungryWeb.PathPlug

  # 301 the bare apex m3hungry.com → www.m3hungry.com before any session/router
  # work. Runs after RequestId so the redirect is still logged with a request id.
  plug MehungryWeb.Plugs.CanonicalHost

  plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint]

  plug Plug.Parsers,
    parsers: [:urlencoded, :multipart, :json],
    pass: ["*/*"],
    body_reader: {MehungryWeb.Plugs.CacheRawBody, :read_body, []},
    json_decoder: Phoenix.json_library()

  plug Plug.MethodOverride
  plug Plug.Head
  plug Plug.Session, @session_options

  plug MehungryWeb.Router
end
