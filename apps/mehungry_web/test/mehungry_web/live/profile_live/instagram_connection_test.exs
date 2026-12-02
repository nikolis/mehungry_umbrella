defmodule MehungryWeb.ProfileLive.InstagramConnectionTest do
  @moduledoc """
  The Connections panel shows an Instagram row (only while the platform is
  enabled) that connects through Facebook and can be disconnected.
  """
  # Flips the global :social_platforms flag, so not async.
  use MehungryWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Mehungry.Accounts
  alias Mehungry.Social.Instagram.Token

  setup do
    previous = Application.get_env(:mehungry, :social_platforms)
    on_exit(fn -> Application.put_env(:mehungry, :social_platforms, previous) end)
    %{user: Mehungry.AccountsFixtures.user_fixture()}
  end

  defp enable_instagram(enabled) do
    Application.put_env(:mehungry, :social_platforms,
      facebook: true,
      instagram: enabled,
      pinterest: true
    )
  end

  defp open_connections(conn, user),
    do: live(log_in_user(conn, user), ~p"/profile?#{[tab: "connected_accounts"]}")

  test "is hidden while Instagram is disabled", %{conn: conn, user: user} do
    enable_instagram(false)
    {:ok, view, _html} = open_connections(conn, user)

    refute has_element?(view, "#instagram-connection")
  end

  test "asks for Facebook first when Facebook is not connected", %{conn: conn, user: user} do
    enable_instagram(true)
    {:ok, view, _html} = open_connections(conn, user)

    assert has_element?(view, "#instagram-needs-facebook", "Connect Facebook first")
    refute has_element?(view, ~s|#instagram-connection a[href="/auth/connect/instagram"]|)
  end

  test "offers a connect link once Facebook is connected", %{conn: conn, user: user} do
    enable_instagram(true)

    {:ok, user} =
      Accounts.update_user_tokens(user, %{
        "facebook_token" => %{"Plain" => %{"id" => "1", "name" => "Plain", "access_token" => "t"}}
      })

    {:ok, view, _html} = open_connections(conn, user)

    assert has_element?(
             view,
             ~s|#instagram-connection a[href="/auth/connect/instagram"]|,
             "Connect"
           )
  end

  test "lets the user choose between several linked accounts", %{conn: conn, user: user} do
    enable_instagram(true)

    page = fn id, ig, name ->
      %{
        "id" => id,
        "name" => name,
        "access_token" => "token-#{id}",
        "instagram_business_account" => %{"id" => ig, "username" => String.downcase(name)}
      }
    end

    {:ok, user} =
      Accounts.update_user_tokens(user, %{
        "facebook_token" => %{
          "Alpha" => page.("1", "111", "Alpha"),
          "Beta" => page.("2", "222", "Beta")
        }
      })

    {:ok, user} = Mehungry.Social.Instagram.connect_from_facebook_pages(user)
    {:ok, view, _html} = open_connections(conn, user)

    assert has_element?(view, ~s|#instagram-account-picker option[value="1"][selected]|)

    view |> element("#instagram-account-picker") |> render_change(%{"page_id" => "2"})

    assert has_element?(view, ~s|#instagram-account-picker option[value="2"][selected]|)
    assert view |> element("#instagram-connection") |> render() =~ "@beta"
    assert Accounts.get_user!(user.id).instagram_token["user_id"] == "222"
  end

  test "shows the connected account and disconnects it", %{conn: conn, user: user} do
    enable_instagram(true)

    token =
      %{"access_token" => "page-token", "token_type" => "bearer"}
      |> Token.build("1784")
      |> Map.merge(%{"via" => "facebook", "username" => "m3hungry"})

    {:ok, user} = Accounts.update_user_tokens(user, %{"instagram_token" => token})
    {:ok, view, _html} = open_connections(conn, user)

    assert view |> element("#instagram-connection") |> render() =~ "@m3hungry"

    view |> element("#instagram-connection button", "Disconnect") |> render_click()

    # No Facebook connection in this fixture, so the row falls back to the hint.
    assert has_element?(view, "#instagram-needs-facebook")
    assert Accounts.get_user!(user.id).instagram_token == %{}
  end
end
