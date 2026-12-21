defmodule MehungryWeb.UserTwoFactorSettingsControllerTest do
  @moduledoc """
  Outside review D-9: turning two-step login on and off from the Account page,
  for password and Google/Facebook accounts alike.
  """
  use MehungryWeb.ConnCase, async: true

  import Mehungry.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Mehungry.Accounts

  setup :register_and_log_in_user

  defp setup_secret(user) do
    {:ok, totp} = Accounts.begin_two_factor_setup(user)
    totp.secret
  end

  defp code(secret), do: NimbleTOTP.verification_code(secret)

  describe "the Account page" do
    test "offers to turn it on", %{conn: conn} do
      html = conn |> get(~p"/users/settings") |> html_response(200)
      assert html =~ ~s(id="two-factor")
      assert html =~ "Recommended if you keep client health records."
      assert html =~ ~s(href="/users/settings/two_factor")
    end

    test "says since when it is on and how many recovery codes are left", %{
      conn: conn,
      user: user
    } do
      secret = setup_secret(user)
      {:ok, [first | _]} = Accounts.confirm_two_factor(user, code(secret))
      {:ok, :recovery_code} = Accounts.verify_two_factor(user, first)

      html = conn |> get(~p"/users/settings") |> html_response(200)
      assert html =~ "On since"
      assert html =~ "9 recovery codes left"
      assert html =~ ~s(id="two_factor_disable")
    end
  end

  describe "turning it on" do
    test "shows the QR code and the key", %{conn: conn} do
      conn = get(conn, ~p"/users/settings/two_factor")
      html = html_response(conn, 200)

      assert html =~ ~s(id="two-factor-qr")
      assert html =~ "<svg"
      assert html =~ ~s(id="two-factor-key")
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "a Google or Facebook account can turn it on too", %{conn: conn} do
      {:ok, oauth_user} =
        Accounts.register_3rd_party_user(%{email: unique_user_email(), name: "Oauth User"})

      html = conn |> log_in_user(oauth_user) |> get(~p"/users/settings") |> html_response(200)
      assert html =~ ~s(id="two-factor-turn-on")

      html =
        build_conn()
        |> log_in_user(oauth_user)
        |> get(~p"/users/settings/two_factor")
        |> html_response(200)

      assert html =~ ~s(id="two-factor-qr")
    end

    test "a wrong code keeps it off and shows the same key", %{conn: conn, user: user} do
      secret = setup_secret(user)
      conn = post(conn, ~p"/users/settings/two_factor", %{"code" => "000000"})

      assert html_response(conn, 422) =~ "That code is not right"
      refute Accounts.two_factor_enabled?(user)
      assert Accounts.get_two_factor(user).secret == secret
    end

    test "a right code turns it on and shows the recovery codes once", %{
      conn: conn,
      user: user
    } do
      secret = setup_secret(user)
      on = post(conn, ~p"/users/settings/two_factor", %{"code" => code(secret)})

      html = html_response(on, 200)
      assert Accounts.two_factor_enabled?(user)
      assert get_resp_header(on, "cache-control") == ["no-store"]

      codes =
        html
        |> Floki.parse_document!()
        |> Floki.find("#recovery-codes li")
        |> Enum.map(&String.trim(Floki.text(&1)))

      assert length(codes) == 10
      assert Enum.all?(codes, &(&1 =~ ~r/^[a-z2-7]{5}-[a-z2-7]{5}$/))

      # Not shown again: the setup page now leads back to the Account page.
      again = get(conn, ~p"/users/settings/two_factor")
      assert redirected_to(again) == "/users/settings#two-factor"
      settings = conn |> get(~p"/users/settings") |> html_response(200)
      refute settings =~ hd(codes)
    end
  end

  describe "with two-step login on" do
    setup %{user: user} do
      secret = setup_secret(user)
      {:ok, codes} = Accounts.confirm_two_factor(user, code(secret))
      %{secret: secret, codes: codes}
    end

    test "needs a code", %{conn: conn, user: user, codes: [recovery | _]} do
      wrong = delete(conn, ~p"/users/settings/two_factor", %{"code" => "nope"})
      assert redirected_to(wrong) == "/users/settings#two-factor"
      assert Phoenix.Flash.get(wrong.assigns.flash, :error) =~ "still on"
      assert Accounts.two_factor_enabled?(user)

      right = delete(conn, ~p"/users/settings/two_factor", %{"code" => recovery})
      assert Phoenix.Flash.get(right.assigns.flash, :info) =~ "off"
      refute Accounts.two_factor_enabled?(user)
    end

    test "changing the password keeps the person signed in", %{conn: conn} do
      conn =
        put(conn, ~p"/users/settings", %{
          "action" => "update_password",
          "current_password" => valid_user_password(),
          "user" => %{
            "password" => "new valid password",
            "password_confirmation" => "new valid password"
          }
        })

      assert redirected_to(conn) == "/users/settings"
      assert get_session(conn, :user_token)
      refute get_session(conn, :two_factor_pending)
    end
  end

  test "someone not logged in is sent to log in" do
    for {method, path} <- [get: "/users/settings/two_factor", post: "/users/settings/two_factor"] do
      conn = dispatch(build_conn(), MehungryWeb.Endpoint, method, path, %{})
      assert redirected_to(conn) in ["/login", "/users/log_in"]
    end

    conn = delete(build_conn(), "/users/settings/two_factor", %{"code" => "123456"})
    assert redirected_to(conn) in ["/login", "/users/log_in"]
  end

  test "the workspace sidebar links the Account page for a Google nutritionist" do
    {:ok, oauth_user} =
      Accounts.register_3rd_party_user(%{email: unique_user_email(), name: "Oauth Pro"})

    {:ok, _} = Mehungry.Subscriptions.grant_nutritionist(oauth_user.id)

    {:ok, view, _html} = build_conn() |> log_in_user(oauth_user) |> live("/nutritionist")
    assert has_element?(view, "#nav-account", "Account")
  end
end
