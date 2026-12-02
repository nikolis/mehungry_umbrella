defmodule MehungryWeb.SocialOAuthController do
  @moduledoc """
  Entry point for *connecting* a social account (as opposed to logging in with
  one). It records an explicit `oauth_intent` in the session before redirecting
  into the shared `/auth/:provider` request route, so `AuthController.callback`
  knows this round-trip is a connect — and for whom — instead of inferring it
  from "is someone logged in?".

  The session marker is a single map `%{"action" => "connect", "target" => id}`.
  Writing it fresh on every connect (last-write-wins) is what prevents an
  abandoned bot-connect from later binding a token to the wrong user. The
  callback additionally authorizes the target (you may connect your own account;
  only an admin may connect a managed bot user's account).
  """

  use MehungryWeb, :controller

  # Facebook Page-publishing scopes, requested ONLY on connect — kept out of the
  # login flow (config default scope) so plain login never asks for them.
  @facebook_connect_scope "public_profile,email,pages_manage_engagement,pages_manage_posts,pages_read_engagement,read_insights"

  @doc "Connect the logged-in user's own social account (profile page)."
  def connect(conn, %{"provider" => provider}) do
    start_connect(conn, provider, conn.assigns.current_user.id)
  end

  @doc "Connect a managed bot user's social account (admin AI-bot social page)."
  def set_target(conn, %{"bot_user_id" => bot_user_id, "provider" => provider}) do
    start_connect(conn, provider, bot_user_id)
  end

  defp start_connect(conn, provider, target_id) do
    conn
    |> put_session("oauth_intent", intent(conn, provider, target_id))
    |> redirect(to: request_path(conn, provider))
  end

  defp intent(conn, provider, target_id) do
    base = %{"action" => "connect", "target" => to_string(target_id)}

    # An Instagram connect travels as a Facebook round-trip; the marker lets the
    # callback report on the Instagram account rather than on Facebook.
    if provider == "instagram" and instagram_enabled?(conn),
      do: Map.put(base, "provider", "instagram"),
      else: base
  end

  # Instagram publishing rides on the Facebook connection: the professional
  # Instagram account linked to the Page is reached with these two extra scopes.
  # Only requested while the platform is enabled.
  # `business_management` is needed too: a Page owned by a business portfolio
  # (which is where linking an Instagram account tends to put it) is left out of
  # the `/accounts` Page list without it.
  @instagram_scope "pages_show_list,instagram_basic,instagram_content_publish,instagram_manage_insights,business_management"

  # Instagram has no login of its own here — it connects through Facebook.
  defp request_path(conn, provider) when provider in ["facebook", "instagram"],
    do: "/auth/facebook?scope=#{facebook_connect_scope(conn)}"

  defp request_path(_conn, provider), do: "/auth/#{provider}"

  # Enabled for the person doing the connect (an owner-only rollout applies to
  # the logged-in account, also when it connects a managed bot user).
  defp instagram_enabled?(conn),
    do: Mehungry.Social.platform_enabled?("instagram", conn.assigns[:current_user])

  defp facebook_connect_scope(conn) do
    if instagram_enabled?(conn),
      do: @facebook_connect_scope <> "," <> @instagram_scope,
      else: @facebook_connect_scope
  end
end
