defmodule MehungryWeb.SocialOAuthControllerTest do
  @moduledoc """
  The social-connect entry point must carry an *explicit* intent so a connect
  can never be confused with (or leak into) a login. These lock the separation:

    * self-connect targets the logged-in user — not a stale/forged bot id;
    * Facebook connect requests the `pages_*` publishing scopes per-request,
      while plain login (bare `/auth/facebook`) does not;
    * connecting a managed bot user's account is admin-only.
  """
  # The TikTok test sets app config (credentials, the HTTP stub), so not async.
  use MehungryWeb.ConnCase, async: false

  import Mehungry.AccountsFixtures

  @admin_email Application.compile_env(:mehungry, :admin_email)

  describe "GET /auth/connect/:provider (self-connect)" do
    setup :register_and_log_in_user

    test "sets a connect intent targeting the logged-in user", %{conn: conn, user: user} do
      conn = get(conn, "/auth/connect/pinterest")

      assert redirected_to(conn) == "/auth/pinterest"

      assert get_session(conn, "oauth_intent") == %{
               "action" => "connect",
               "target" => to_string(user.id)
             }
    end

    test "TikTok: connect sends the person to TikTok and stores the token they come back with",
         %{conn: conn, user: user} do
      previous = Application.get_env(:ueberauth, Ueberauth.Strategy.TikTok.OAuth)
      Application.put_env(:ueberauth, Ueberauth.Strategy.TikTok.OAuth, client_key: "key-1")

      on_exit(fn ->
        Application.put_env(:ueberauth, Ueberauth.Strategy.TikTok.OAuth, previous)
        Application.delete_env(:mehungry, :tiktok_http_stub)
      end)

      Application.put_env(:mehungry, :tiktok_http_stub,
        post: fn url, _body, _headers ->
          body =
            if url =~ "/oauth/token/" do
              %{
                "access_token" => "act-1",
                "refresh_token" => "rft-1",
                "expires_in" => 7200,
                "refresh_expires_in" => 15_552_000,
                "open_id" => "open-1",
                "scope" => "user.info.basic,video.publish"
              }
            else
              %{
                "data" => %{"creator_username" => "m3hungry", "creator_nickname" => "M3hungry"},
                "error" => %{"code" => "ok"}
              }
            end

          {:ok, %HTTPoison.Response{status_code: 200, body: Jason.encode!(body)}}
        end
      )

      conn = get(conn, "/auth/connect/tiktok")
      assert redirected_to(conn) == "/auth/tiktok"

      conn = get(conn, "/auth/tiktok")
      %URI{host: "www.tiktok.com", query: query} = conn |> redirected_to() |> URI.parse()

      assert %{
               "client_key" => "key-1",
               "scope" => "user.info.basic,video.publish",
               "response_type" => "code",
               "state" => state
             } = sent = URI.decode_query(query)

      assert sent["redirect_uri"] =~ "/auth/tiktok/callback"

      conn = get(conn, "/auth/tiktok/callback", %{"code" => "code-1", "state" => state})

      assert redirected_to(conn) == "/profile"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "TikTok account connected"
      refute get_session(conn, "oauth_intent")

      token = Mehungry.Accounts.get_user!(user.id).tiktok_token
      assert %{"access_token" => "act-1", "open_id" => "open-1", "username" => "m3hungry"} = token
    end

    test "TikTok: coming back without having started a connect is not a login", %{conn: conn} do
      conn = get(conn, "/auth/tiktok")

      %{"state" => state} =
        conn |> redirected_to() |> URI.parse() |> Map.get(:query) |> URI.decode_query()

      conn = get(conn, "/auth/tiktok/callback", %{"code" => "code-1", "state" => state})

      # No token came back from the (unstubbed) exchange, and there was no
      # connect intent: nothing is stored either way.
      assert redirected_to(conn) in ["/", "/users/log_in"]
    end

    test "Facebook connect requests the Page publishing scopes per-request", %{conn: conn} do
      conn = get(conn, "/auth/connect/facebook")

      redirect = redirected_to(conn)
      assert redirect =~ "/auth/facebook?scope="
      assert redirect =~ "pages_manage_posts"
    end

    test "requires authentication" do
      conn = build_conn() |> get("/auth/connect/facebook")
      assert redirected_to(conn) =~ "/login"
      refute get_session(conn, "oauth_intent")
    end
  end

  describe "GET /auth/bot/target/:bot_user_id/:provider (bot-connect)" do
    test "a non-admin cannot connect a bot user's account", %{conn: conn} do
      user = user_fixture()
      bot = user_fixture()
      conn = log_in_user(conn, user)

      conn = get(conn, "/auth/bot/target/#{bot.id}/facebook")

      assert conn.status == 404
      refute get_session(conn, "oauth_intent")
    end

    test "an admin connects the bot user's account via an explicit target intent", %{conn: conn} do
      admin = user_fixture(%{email: @admin_email})
      bot = user_fixture()
      conn = log_in_user(conn, admin)

      conn = get(conn, "/auth/bot/target/#{bot.id}/instagram")

      # Instagram connects through Facebook Login (no login of its own).
      assert "/auth/facebook?scope=" <> scope = redirected_to(conn)
      assert scope =~ "pages_manage_posts"

      assert get_session(conn, "oauth_intent") == %{
               "action" => "connect",
               "target" => to_string(bot.id),
               "provider" => "instagram"
             }
    end
  end
end
