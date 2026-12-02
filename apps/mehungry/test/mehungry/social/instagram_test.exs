defmodule Mehungry.InstagramTest do
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures

  alias Mehungry.Accounts
  alias Mehungry.Social.Instagram
  alias Mehungry.Social.Instagram.Token

  setup do
    on_exit(fn -> Application.delete_env(:mehungry, :instagram_stub) end)
    %{user: user_fixture()}
  end

  defp stub(overrides), do: Application.put_env(:mehungry, :instagram_stub, overrides)

  defp set_token(user, token) do
    {:ok, user} = Accounts.update_user_tokens(user, %{"instagram_token" => token})
    user
  end

  defp reload_token(user), do: Accounts.get_user!(user.id).instagram_token

  defp connected_token(attrs \\ %{}) do
    Map.merge(
      Token.build(
        %{"access_token" => "existing", "token_type" => "bearer", "expires_in" => 5_184_000},
        "42"
      ),
      attrs
    )
  end

  describe "connect_account/3" do
    test "stores the long-lived token in the new shape", %{user: user} do
      assert {:ok, updated} = Instagram.connect_account(user, "short", 123)

      token = updated.instagram_token
      assert token["access_token"] == "stub-long-lived"
      assert token["user_id"] == "123"
      assert token["status"] == "active"
      assert token["expires_at"]
      assert Token.status(token) == :connected
    end

    test "prefers the professional account id from /me over the OAuth id", %{user: user} do
      stub(
        fetch_account: fn "stub-long-lived" ->
          {:ok, %{"user_id" => "1784", "username" => "bot"}}
        end
      )

      assert {:ok, updated} = Instagram.connect_account(user, "short", 123)
      assert updated.instagram_token["user_id"] == "1784"
      assert updated.instagram_token["app_scoped_user_id"] == "123"
      assert updated.instagram_token["username"] == "bot"
    end

    test "refuses a missing short-lived token or an unknown account id", %{user: user} do
      assert {:error, :missing_access_token} = Instagram.connect_account(user, nil, 123)
      assert {:error, :missing_instagram_user_id} = Instagram.connect_account(user, "short", nil)
      assert reload_token(user) == %{}
    end

    test "saves nothing when the exchange fails", %{user: user} do
      stub(
        exchange_long_lived_token: fn _short ->
          {:error, {:http_error, 400, %{"error_type" => "OAuthException"}}}
        end
      )

      assert {:error, {:http_error, 400, _}} = Instagram.connect_account(user, "short", 123)
      assert reload_token(user) == %{}
    end
  end

  describe "connect_from_facebook_pages/1" do
    test "connects the Instagram account linked to a stored Page", %{user: user} do
      {:ok, user} =
        Accounts.update_user_tokens(user, %{
          "facebook_token" => %{
            "Plain" => %{"id" => "1", "access_token" => "plain-token"},
            "Linked" => %{
              "id" => "2",
              "access_token" => "page-token",
              "instagram_business_account" => %{"id" => "1784", "username" => "m3hungry"}
            }
          }
        })

      assert {:ok, updated} = Instagram.connect_from_facebook_pages(user)
      token = updated.instagram_token

      assert %{
               "access_token" => "page-token",
               "user_id" => "1784",
               "username" => "m3hungry",
               "via" => "facebook",
               "facebook_page_id" => "2"
             } = token

      assert Token.status(token) == :connected
      refute Token.refreshable?(token, DateTime.add(DateTime.utc_now(), 3, :day))
    end

    test "publishes a Facebook-connected account through graph.facebook.com", %{user: user} do
      user = set_token(user, connected_token(%{"via" => "facebook"}))
      test_pid = self()

      stub(
        create_media_container: fn _id, _token, _url, _caption, opts ->
          send(test_pid, {:create_opts, opts})
          {:error, {:http_error, 400, %{}}}
        end
      )

      Instagram.post_recipe(user, recipe())

      assert_received {:create_opts, [api: :facebook]}
    end

    test "picks the requested account and keeps that choice on reconnect", %{user: user} do
      page = fn id, ig, name ->
        %{
          "id" => id,
          "name" => name,
          "access_token" => "token-#{id}",
          "instagram_business_account" => %{"id" => ig, "username" => name}
        }
      end

      {:ok, user} =
        Accounts.update_user_tokens(user, %{
          "facebook_token" => %{
            "Alpha" => page.("1", "111", "Alpha"),
            "Beta" => page.("2", "222", "Beta")
          }
        })

      assert [%{page_id: "1", username: "Alpha"}, %{page_id: "2", instagram_id: "222"}] =
               Instagram.linked_accounts(user)

      # No choice yet: the first account.
      assert {:ok, user} = Instagram.connect_from_facebook_pages(user)
      assert user.instagram_token["user_id"] == "111"

      # Explicit choice.
      assert {:ok, user} = Instagram.connect_from_facebook_pages(user, "2")
      assert user.instagram_token["user_id"] == "222"
      assert user.instagram_token["access_token"] == "token-2"

      # A reconnect (no page given) keeps it.
      assert {:ok, user} = Instagram.connect_from_facebook_pages(user)
      assert user.instagram_token["facebook_page_id"] == "2"

      assert {:error, :no_linked_instagram_account} =
               Instagram.connect_from_facebook_pages(user, "nope")
    end

    test "leaves the token alone when no Page has a linked account", %{user: user} do
      {:ok, user} =
        Accounts.update_user_tokens(user, %{
          "facebook_token" => %{"Plain" => %{"id" => "1", "access_token" => "t"}}
        })

      assert {:error, :no_linked_instagram_account} = Instagram.connect_from_facebook_pages(user)
      assert reload_token(user) == %{}
    end
  end

  describe "refresh_user_token/1" do
    test "updates the token and preserves obtained_at", %{user: user} do
      user = set_token(user, connected_token(%{"obtained_at" => "2026-01-01T00:00:00Z"}))

      assert {:ok, updated} = Instagram.refresh_user_token(user)
      assert updated.instagram_token["access_token"] == "stub-refreshed"
      assert updated.instagram_token["obtained_at"] == "2026-01-01T00:00:00Z"
      assert updated.instagram_token["user_id"] == "42"
    end

    test "marks the token stale on an invalid-token 4xx", %{user: user} do
      user = set_token(user, connected_token())

      stub(
        refresh_long_lived_token: fn _token ->
          {:error,
           {:http_error, 400,
            %{
              "error" => %{
                "type" => "OAuthException",
                "code" => 190,
                "message" => "Session expired"
              }
            }}}
        end
      )

      assert {:error, {:http_error, 400, _}} = Instagram.refresh_user_token(user)
      assert Token.status(reload_token(user)) == :stale
    end

    test "leaves the token untouched on other 4xx errors", %{user: user} do
      user = set_token(user, connected_token())

      stub(
        refresh_long_lived_token: fn _token ->
          {:error, {:http_error, 400, %{"error" => %{"message" => "Try again later"}}}}
        end
      )

      assert {:error, _} = Instagram.refresh_user_token(user)
      assert reload_token(user)["access_token"] == "existing"
      assert Token.status(reload_token(user)) in [:connected, :expiring]
    end

    test "leaves the token untouched on transport errors", %{user: user} do
      user = set_token(user, connected_token())
      stub(refresh_long_lived_token: fn _token -> {:error, {:transport_error, :timeout}} end)

      assert {:error, {:transport_error, :timeout}} = Instagram.refresh_user_token(user)
      assert reload_token(user)["access_token"] == "existing"
    end
  end

  describe "post_recipe/2" do
    defp recipe do
      %{
        title: "T",
        description: "D",
        image_url: "https://example.com/img.jpg",
        recipe_ingredients: [],
        steps: [],
        nutrients: %{}
      }
    end

    test "errors when not connected", %{user: user} do
      assert Instagram.post_recipe(user, recipe()) == {:error, :not_connected}
    end

    test "errors when the token is stale", %{user: user} do
      user = set_token(user, connected_token(%{"status" => "stale"}))
      assert Instagram.post_recipe(user, recipe()) == {:error, :token_stale}
    end

    test "creates and publishes a media container", %{user: user} do
      user = set_token(user, connected_token())

      assert {:ok, %{media_id: "stub-media-id", account_id: "42"}} =
               Instagram.post_recipe(user, recipe())
    end

    test "waits until Instagram has prepared the image before publishing", %{user: user} do
      user = set_token(user, connected_token())
      test_pid = self()
      {:ok, checks} = Agent.start_link(fn -> 0 end)

      stub(
        container_status: fn _token, "stub-container-id" ->
          case Agent.get_and_update(checks, &{&1, &1 + 1}) do
            n when n < 2 -> {:ok, "IN_PROGRESS"}
            _ -> {:ok, "FINISHED"}
          end
        end,
        publish_media_container: fn _user_id, _token, _container ->
          send(test_pid, {:published_after_checks, Agent.get(checks, & &1)})
          {:ok, "media-1"}
        end
      )

      assert {:ok, %{media_id: "media-1"}} = Instagram.post_recipe(user, recipe())
      assert_received {:published_after_checks, 3}
    end

    test "an image Instagram could not prepare is not published", %{user: user} do
      user = set_token(user, connected_token())
      test_pid = self()

      stub(
        container_status: fn _token, _container -> {:ok, "ERROR"} end,
        publish_media_container: fn _user_id, _token, _container ->
          send(test_pid, :published)
          {:ok, "media-1"}
        end
      )

      assert {:error, {:media_failed, "ERROR"}} = Instagram.post_recipe(user, recipe())
      refute_received :published
    end

    test "retries a publish Instagram answers with 'media is not ready'", %{user: user} do
      user = set_token(user, connected_token())
      {:ok, tries} = Agent.start_link(fn -> 0 end)

      not_ready =
        {:error,
         {:http_error, 400,
          %{
            "error" => %{
              "code" => 9007,
              "error_subcode" => 2_207_027,
              "message" => "Media ID is not available"
            }
          }}}

      stub(
        # The status read failing must not stop the post.
        container_status: fn _token, _container -> {:error, {:transport_error, :timeout}} end,
        publish_media_container: fn _user_id, _token, _container ->
          case Agent.get_and_update(tries, &{&1, &1 + 1}) do
            n when n < 2 -> not_ready
            _ -> {:ok, "media-2"}
          end
        end
      )

      assert {:ok, %{media_id: "media-2"}} = Instagram.post_recipe(user, recipe())
      assert Agent.get(tries, & &1) == 3

      # Never ready: a typed error, after the configured number of attempts.
      Agent.update(tries, fn _ -> 0 end)

      stub(
        publish_media_container: fn _user_id, _token, _container ->
          Agent.update(tries, &(&1 + 1))
          not_ready
        end
      )

      assert {:error, :media_not_ready} = Instagram.post_recipe(user, recipe())
      assert Agent.get(tries, & &1) == 5
    end

    test "propagates container-create errors with the response body", %{user: user} do
      user = set_token(user, connected_token())

      stub(
        create_media_container: fn _user_id, _token, _url, _caption ->
          {:error, {:http_error, 400, %{"error" => %{"message" => "caption too long"}}}}
        end
      )

      assert {:error, {:http_error, 400, %{"error" => %{"message" => "caption too long"}}}} =
               Instagram.post_recipe(user, recipe())
    end
  end
end
