defmodule Ueberauth.Strategy.TikTok do
  @moduledoc """
  TikTok OAuth v2 strategy for Ueberauth.

  Connect-account only (never a login): the token is stored on the user and
  used later to post videos (`Mehungry.Social.TikTok`).

  TikTok's flow is OAuth2 with its own parameter names (`client_key` where the
  standard says `client_id`, also in the token request's body), so the two
  requests are made by `Mehungry.Social.TikTok` rather than the `oauth2`
  library: `authorize_url/3` and `exchange_code/2`. Credentials:
  `config :ueberauth, Ueberauth.Strategy.TikTok.OAuth, client_key:, client_secret:`.

  The callback address (`/auth/tiktok/callback` on the canonical host) must be
  registered for the app at TikTok, which accepts https addresses only.
  """

  use Ueberauth.Strategy,
    default_scope: "user.info.basic,video.publish",
    uid_field: :open_id

  alias Mehungry.Social.TikTok
  alias Ueberauth.Auth.{Credentials, Extra, Info}

  def handle_request!(conn) do
    state = Keyword.get(with_state_param([], conn), :state)
    url = TikTok.authorize_url(callback_url(conn), state, option(conn, :default_scope))
    redirect!(conn, url)
  end

  def handle_callback!(%Plug.Conn{params: %{"code" => code}} = conn) do
    case TikTok.exchange_code(code, callback_url(conn)) do
      {:ok, token} ->
        put_private(conn, :tiktok_token, token)

      {:error, {:tiktok, code, description}} ->
        set_errors!(conn, [error(code, description || code)])

      {:error, reason} ->
        set_errors!(conn, [error("token_exchange_failed", inspect(reason))])
    end
  end

  # The person said no on TikTok's screen.
  def handle_callback!(%Plug.Conn{params: %{"error" => code} = params} = conn) do
    set_errors!(conn, [error(code, params["error_description"] || code)])
  end

  def handle_callback!(conn) do
    set_errors!(conn, [error("missing_code", "No code received")])
  end

  def handle_cleanup!(conn), do: put_private(conn, :tiktok_token, nil)

  def uid(conn), do: token(conn)["open_id"] || ""

  def credentials(conn) do
    token = token(conn)

    %Credentials{
      token: token["access_token"],
      refresh_token: token["refresh_token"],
      scopes: String.split(token["scope"] || "", ",", trim: true)
    }
  end

  def info(_conn), do: %Info{}

  # `raw_info.token` is the map `Mehungry.Social.TikTok.connect_account/2` stores.
  def extra(conn), do: %Extra{raw_info: %{token: token(conn)}}

  defp token(conn), do: conn.private[:tiktok_token] || %{}

  defp option(conn, key), do: Keyword.get(options(conn), key, Keyword.get(default_options(), key))
end
