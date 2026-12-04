defmodule Mehungry.ObanWorkers.TikTokTokenRefreshWorkerTest do
  use Mehungry.DataCase, async: false
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.AccountsFixtures

  alias Mehungry.Accounts
  alias Mehungry.ObanWorkers.TikTokTokenRefreshWorker
  alias Mehungry.Social.TikTok.Token

  setup do
    test_pid = self()

    Application.put_env(:mehungry, :tiktok_http_stub,
      post: fn _url, body, _headers ->
        send(test_pid, {:refresh_called, URI.decode_query(body)["refresh_token"]})

        {:ok,
         %HTTPoison.Response{
           status_code: 200,
           body:
             Jason.encode!(%{
               "access_token" => "new",
               "refresh_token" => "new-refresh",
               "expires_in" => 7200,
               "refresh_expires_in" => 15_552_000
             })
         }}
      end
    )

    on_exit(fn -> Application.delete_env(:mehungry, :tiktok_http_stub) end)
    :ok
  end

  defp connected(refresh_token, refresh_expires_in) do
    token =
      Token.build(%{
        "access_token" => "old",
        "refresh_token" => refresh_token,
        "expires_in" => 7200,
        "refresh_expires_in" => refresh_expires_in,
        "open_id" => "o"
      })

    {:ok, user} = Accounts.update_user_tokens(user_fixture(), %{"tiktok_token" => token})
    user
  end

  test "renews a connection whose refresh token is running out, and only that one" do
    ending = connected("ending", 10 * 86_400)
    lasting = connected("lasting", 150 * 86_400)

    {:ok, _stale} =
      Accounts.update_user_tokens(connected("stale", 86_400), %{
        "tiktok_token" => %{
          "access_token" => "x",
          "refresh_token" => "stale",
          "status" => "stale"
        }
      })

    assert :ok = perform_job(TikTokTokenRefreshWorker, %{})

    assert_received {:refresh_called, "ending"}
    refute_received {:refresh_called, _other}

    assert %{"access_token" => "new", "refresh_token" => "new-refresh"} =
             Accounts.get_user!(ending.id).tiktok_token

    assert Accounts.get_user!(lasting.id).tiktok_token["access_token"] == "old"
  end
end
