defmodule Mehungry.Social.TikTokTest do
  # Sets the TikTok HTTP stub in app config, so not async.
  use Mehungry.DataCase, async: false

  import Mehungry.AccountsFixtures

  alias Mehungry.Accounts
  alias Mehungry.Social.TikTok
  alias Mehungry.Social.TikTok.{PostSettings, Token}

  setup do
    previous = Application.get_env(:ueberauth, Ueberauth.Strategy.TikTok.OAuth)

    Application.put_env(:ueberauth, Ueberauth.Strategy.TikTok.OAuth,
      client_key: "key-1",
      client_secret: "secret-1"
    )

    on_exit(fn ->
      Application.put_env(:ueberauth, Ueberauth.Strategy.TikTok.OAuth, previous)
      Application.delete_env(:mehungry, :tiktok_http_stub)
    end)

    %{user: user_fixture()}
  end

  defp resp(status, body), do: {:ok, %HTTPoison.Response{status_code: status, body: body}}
  defp ok(data), do: Jason.encode!(%{"data" => data, "error" => %{"code" => "ok"}})
  defp stub(funs), do: Application.put_env(:mehungry, :tiktok_http_stub, funs)

  defp token(overrides \\ %{}) do
    Token.build(
      Map.merge(
        %{
          "access_token" => "act-1",
          "refresh_token" => "rft-1",
          "expires_in" => 7200,
          "refresh_expires_in" => 15_552_000,
          "open_id" => "open-1",
          "scope" => "user.info.basic,video.publish"
        },
        overrides
      )
    )
  end

  defp connect(user, token) do
    {:ok, user} = Accounts.update_user_tokens(user, %{"tiktok_token" => token})
    user
  end

  defp stored(user), do: Accounts.get_user!(user.id).tiktok_token

  describe "Token" do
    test "a connection lasts as long as its refresh token, not its access token" do
      now = ~U[2026-12-03 10:00:00Z]

      token =
        Token.build(
          %{
            "access_token" => "a",
            "refresh_token" => "r",
            "expires_in" => 7200,
            "refresh_expires_in" => 86_400
          },
          %{},
          now
        )

      assert token["expires_at"] == "2026-12-03T12:00:00Z"
      assert token["refresh_expires_at"] == "2026-12-04T10:00:00Z"

      assert Token.fresh?(token, now)
      refute Token.fresh?(token, DateTime.add(now, 7000, :second))
      assert Token.connected?(token, DateTime.add(now, 80_000, :second))
      refute Token.connected?(token, DateTime.add(now, 90_000, :second))
      refute Token.connected?(Map.put(token, "status", "stale"), now)
      refute Token.connected?(%{}, now)

      assert Token.refresh_due?(token, 30, now)

      refute Token.refresh_due?(
               Map.put(token, "refresh_expires_at", "2027-06-01T00:00:00Z"),
               30,
               now
             )
    end

    test "a refresh keeps what TikTok did not send again" do
      previous = Map.merge(token(), %{"username" => "m3hungry", "nickname" => "M3hungry"})
      refreshed = Token.build(%{"access_token" => "act-2", "expires_in" => 7200}, previous)

      assert refreshed["access_token"] == "act-2"
      assert refreshed["refresh_token"] == "rft-1"
      assert refreshed["open_id"] == "open-1"
      assert Token.display_name(refreshed) == "@m3hungry"
      assert Token.display_name(%{"nickname" => "M3hungry"}) == "M3hungry"
      assert Token.display_name(%{}) == "TikTok"
    end
  end

  describe "PostSettings" do
    @creator %{
      "privacy_level_options" => ["PUBLIC_TO_EVERYONE", "SELF_ONLY"],
      "comment_disabled" => false,
      "duet_disabled" => false,
      "stitch_disabled" => true,
      "max_video_post_duration_sec" => 60
    }

    test "nothing is chosen for the person" do
      assert {:error, :no_privacy_level} = PostSettings.validate(%{}, @creator)
      assert {:error, :no_privacy_level} = PostSettings.validate(nil, @creator)

      assert {:ok, settings} = PostSettings.validate(%{privacy_level: "SELF_ONLY"}, @creator)
      refute settings["allow_comment"] or settings["allow_duet"] or settings["allow_stitch"]

      assert %{disable_comment: true, disable_duet: true, disable_stitch: true} =
               PostSettings.post_info(settings, "text")
    end

    test "commercial content" do
      base = %{"privacy_level" => "PUBLIC_TO_EVERYONE", "disclose" => "true"}

      assert {:error, :disclosure_incomplete} = PostSettings.validate(base, @creator)

      assert {:ok, settings} =
               PostSettings.validate(Map.put(base, "branded_content", "true"), @creator)

      assert %{brand_content_toggle: true, brand_organic_toggle: false} =
               PostSettings.post_info(settings, "text")

      # The kinds only count while the disclosure itself is on.
      assert {:ok, %{"your_brand" => false}} =
               PostSettings.validate(
                 %{"privacy_level" => "SELF_ONLY", "your_brand" => "true"},
                 @creator
               )
    end

    test "a video longer than the account may post" do
      creator = Map.put(@creator, "max_video_post_duration_sec", 5)

      assert {:error, :video_too_long} =
               PostSettings.validate(%{"privacy_level" => "SELF_ONLY"}, creator)
    end
  end

  describe "connecting" do
    test "the address the person is sent to" do
      url = TikTok.authorize_url("https://www.m3hungry.com/auth/tiktok/callback", "st-1")
      %URI{host: "www.tiktok.com", path: "/v2/auth/authorize/", query: query} = URI.parse(url)

      assert URI.decode_query(query) == %{
               "client_key" => "key-1",
               "scope" => "user.info.basic,video.publish",
               "response_type" => "code",
               "redirect_uri" => "https://www.m3hungry.com/auth/tiktok/callback",
               "state" => "st-1"
             }
    end

    test "the code becomes a token", _ctx do
      test_pid = self()

      stub(
        post: fn url, body, _headers ->
          send(test_pid, {:token_request, url, URI.decode_query(body)})

          resp(
            200,
            Jason.encode!(%{
              "access_token" => "act-1",
              "refresh_token" => "rft-1",
              "expires_in" => 7200,
              "refresh_expires_in" => 15_552_000,
              "open_id" => "open-1",
              "scope" => "user.info.basic,video.publish"
            })
          )
        end
      )

      assert {:ok, %{"access_token" => "act-1", "open_id" => "open-1", "status" => "active"}} =
               TikTok.exchange_code("code-1", "https://www.m3hungry.com/auth/tiktok/callback")

      assert_received {:token_request, "https://open.tiktokapis.com/v2/oauth/token/", sent}

      assert sent == %{
               "client_key" => "key-1",
               "client_secret" => "secret-1",
               "grant_type" => "authorization_code",
               "code" => "code-1",
               "redirect_uri" => "https://www.m3hungry.com/auth/tiktok/callback"
             }
    end

    test "a refused code" do
      stub(
        post: fn _url, _body, _headers ->
          resp(
            400,
            Jason.encode!(%{"error" => "invalid_grant", "error_description" => "Bad code"})
          )
        end
      )

      assert {:error, {:tiktok, "invalid_grant", "Bad code"}} =
               TikTok.exchange_code("x", "https://r")
    end

    test "the token is stored with the account's name", %{user: user} do
      stub(
        post: fn _url, _body, _headers ->
          resp(200, ok(%{"creator_username" => "m3hungry", "creator_nickname" => "M3hungry"}))
        end
      )

      assert {:ok, user} = TikTok.connect_account(user, token())
      assert user.tiktok_token["username"] == "m3hungry"
      assert Token.connected?(user.tiktok_token)
    end

    test "a connection without the permission to post is not kept", %{user: user} do
      assert {:error, :missing_scope} =
               TikTok.connect_account(user, token(%{"scope" => "user.info.basic"}))

      assert stored(user) == %{}
    end

    test "disconnecting revokes the token and removes it", %{user: user} do
      test_pid = self()
      user = connect(user, token())

      stub(
        post: fn url, body, _headers ->
          send(test_pid, {:revoke, url, URI.decode_query(body)})
          resp(200, "{}")
        end
      )

      assert {:ok, _user} = TikTok.disconnect(user)

      assert_received {:revoke, "https://open.tiktokapis.com/v2/oauth/revoke/",
                       %{"token" => "act-1"}}

      assert stored(user) == %{}
    end
  end

  describe "tokens in use" do
    defp refresh_stub(test_pid, answer) do
      stub(
        post: fn url, body, headers ->
          if url =~ "/oauth/token/" do
            send(test_pid, {:refresh, URI.decode_query(body)})
            answer.()
          else
            send(test_pid, {:api, List.keyfind(headers, "Authorization", 0)})
            resp(200, ok(%{"creator_nickname" => "M3hungry"}))
          end
        end
      )
    end

    defp refreshed do
      resp(
        200,
        Jason.encode!(%{
          "access_token" => "act-2",
          "refresh_token" => "rft-2",
          "expires_in" => 7200,
          "refresh_expires_in" => 15_552_000
        })
      )
    end

    test "a token with time left is used as it is", %{user: user} do
      refresh_stub(self(), &refreshed/0)
      user = connect(user, token())

      assert {:ok, %{"creator_nickname" => "M3hungry"}} = TikTok.creator_info(user)
      assert_received {:api, {"Authorization", "Bearer act-1"}}
      refute_received {:refresh, _}
    end

    test "an expired access token is exchanged first, and the new refresh token kept", %{
      user: user
    } do
      refresh_stub(self(), &refreshed/0)
      user = connect(user, token(%{"expires_in" => 60}))

      assert {:ok, _info} = TikTok.creator_info(user)

      assert_received {:refresh,
                       %{
                         "grant_type" => "refresh_token",
                         "refresh_token" => "rft-1",
                         "client_key" => "key-1"
                       }}

      assert_received {:api, {"Authorization", "Bearer act-2"}}

      assert %{"access_token" => "act-2", "refresh_token" => "rft-2", "open_id" => "open-1"} =
               stored(user)

      # The caller's copy of the user is old; the stored token is what counts.
      assert {:ok, _info} = TikTok.creator_info(user)
      refute_received {:refresh, _}
    end

    test "a refused refresh token marks the connection stale", %{user: user} do
      refresh_stub(self(), fn ->
        resp(400, Jason.encode!(%{"error" => "invalid_grant", "error_description" => "expired"}))
      end)

      user = connect(user, token(%{"expires_in" => 60}))

      assert {:error, :not_connected} = TikTok.creator_info(user)
      assert stored(user)["status"] == "stale"
      refute Token.connected?(stored(user))
    end

    test "a refusal is ignored when someone else has refreshed meanwhile", %{user: user} do
      user = connect(user, token(%{"expires_in" => 60}))

      # While this exchange is refused, another process stores a new token.
      refresh_stub(self(), fn ->
        connect(user, token(%{"access_token" => "act-9", "refresh_token" => "rft-9"}))
        resp(400, Jason.encode!(%{"error" => "invalid_grant"}))
      end)

      assert {:ok, refreshed} = TikTok.refresh_user_token(user)
      assert refreshed.tiktok_token["access_token"] == "act-9"
      assert stored(user)["status"] == "active"
    end

    test "TikTok's refusals come back by code, whatever the HTTP status", %{user: user} do
      user = connect(user, token())

      stub(
        post: fn _url, _body, _headers ->
          resp(
            200,
            Jason.encode!(%{
              "data" => %{},
              "error" => %{"code" => "spam_risk_too_many_posts", "message" => "Too many"}
            })
          )
        end
      )

      assert {:error, {:tiktok, "spam_risk_too_many_posts", "Too many"}} =
               TikTok.creator_info(user)

      assert TikTok.error_message("spam_risk_too_many_posts", "Too many") =~ "daily limit"
      assert TikTok.error_message("something_new", "TikTok's words") == "TikTok's words"
      assert TikTok.error_message("something_new", nil) =~ "something_new"
    end

    test "nothing is asked without a connection", %{user: user} do
      assert {:error, :not_connected} = TikTok.creator_info(user)
    end
  end
end
