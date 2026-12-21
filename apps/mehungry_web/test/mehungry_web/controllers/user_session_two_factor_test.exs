defmodule MehungryWeb.UserSessionTwoFactorTest do
  @moduledoc """
  Outside review D-9: with two-step login on, a browser login issues no
  session until the code from the authenticator app (or a recovery code) is
  given on `/users/two_factor`. Without it, login is unchanged.
  """
  use MehungryWeb.ConnCase

  import Ecto.Query
  import Mehungry.AccountsFixtures

  alias Mehungry.Accounts
  alias Mehungry.Accounts.UserTotp
  alias Mehungry.Repo
  alias MehungryWeb.AuthController

  @remember_me_cookie "_mehungry_web_user_remember_me"

  defp confirmed_user do
    user_fixture()
    |> Ecto.Changeset.change(
      confirmed_at: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
    )
    |> Repo.update!()
  end

  # Turns two-step login on, then forgets the setup's step so the current code
  # works again for the login under test. Returns {secret, recovery codes}.
  defp enable_two_factor(user) do
    {:ok, totp} = Accounts.begin_two_factor_setup(user)
    {:ok, codes} = Accounts.confirm_two_factor(user, NimbleTOTP.verification_code(totp.secret))
    Repo.update_all(from(t in UserTotp, where: t.id == ^totp.id), set: [last_used_at: nil])
    {totp.secret, codes}
  end

  defp code(secret), do: NimbleTOTP.verification_code(secret)

  defp password_login(conn, user, extra \\ %{}) do
    post(conn, "/users/log_in", %{
      "user" => Map.merge(%{"email" => user.email, "password" => valid_user_password()}, extra)
    })
  end

  describe "password login with two-step login on" do
    setup do
      user = confirmed_user()
      {secret, codes} = enable_two_factor(user)
      %{user: user, secret: secret, codes: codes}
    end

    test "asks for the code and issues no session yet", %{conn: conn, user: user} do
      conn = password_login(conn, user, %{"remember_me" => "true"})

      assert redirected_to(conn) == "/users/two_factor"
      refute get_session(conn, :user_token)
      refute get_session(conn, :live_socket_id)
      assert %{"user_id" => id} = get_session(conn, :two_factor_pending)
      assert id == user.id

      refute match?(
               %{value: v} when is_binary(v) and v != "",
               conn.resp_cookies[@remember_me_cookie]
             )

      page = get(conn, "/users/two_factor")
      assert html_response(page, 200) =~ ~s(autocomplete="one-time-code")

      # Nothing behind a login opens while the code is pending.
      assert redirected_to(get(conn, "/users/settings")) in ["/login", "/users/log_in"]
      assert redirected_to(get(conn, "/extension/connect")) == "/login"
      refute get(conn, "/nutritionist").status == 200
    end

    test "the right code logs in, honours return_to and remember me", %{
      conn: conn,
      user: user,
      secret: secret
    } do
      conn = get(conn, "/users/log_in", %{"return_to" => "/nutritionists/maria"})
      conn = password_login(conn, user, %{"remember_me" => "true"})
      conn = post(conn, "/users/two_factor", %{"code" => code(secret)})

      assert redirected_to(conn) == "/nutritionists/maria"
      assert token = get_session(conn, :user_token)
      assert Accounts.get_user_by_session_token(token).id == user.id
      refute get_session(conn, :two_factor_pending)
      assert %{value: cookie} = conn.resp_cookies[@remember_me_cookie]
      assert cookie != ""
    end

    test "a recovery code logs in and says how many are left", %{
      conn: conn,
      user: user,
      codes: [recovery | _]
    } do
      conn = password_login(conn, user)
      conn = post(conn, "/users/two_factor", %{"code" => recovery})

      assert redirected_to(conn) == "/"
      assert get_session(conn, :user_token)
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "9 recovery codes are left"
      refute conn.resp_cookies[@remember_me_cookie]
    end

    test "a wrong code shows an error and keeps the step", %{conn: conn, user: user} do
      conn = password_login(conn, user)
      conn = post(conn, "/users/two_factor", %{"code" => "000000"})

      assert html_response(conn, 422) =~ "That code is not right"
      refute get_session(conn, :user_token)
      assert get_session(conn, :two_factor_pending)
    end

    test "too many attempts send the person back to log in", %{conn: conn, user: user} do
      conn = password_login(conn, user)
      # The setup's confirm spent one of the five attempts.
      conn =
        Enum.reduce(1..4, conn, fn _, c -> post(c, "/users/two_factor", %{"code" => "1"}) end)

      conn = post(conn, "/users/two_factor", %{"code" => "1"})

      assert redirected_to(conn) == "/users/log_in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Too many attempts"
      refute get_session(conn, :two_factor_pending)
      refute get_session(conn, :user_token)
    end

    test "an expired step sends the person back to log in", %{
      conn: conn,
      user: user,
      secret: secret
    } do
      conn = password_login(conn, user)
      pending = get_session(conn, :two_factor_pending)

      _ = conn

      conn =
        build_conn()
        |> init_test_session(%{two_factor_pending: %{pending | "at" => pending["at"] - 601}})
        |> post("/users/two_factor", %{"code" => code(secret)})

      assert redirected_to(conn) == "/users/log_in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "expired"
      refute get_session(conn, :user_token)
    end

    test "cancel clears the step", %{conn: conn, user: user, secret: secret} do
      conn = password_login(conn, user)
      conn = delete(conn, "/users/two_factor")

      assert redirected_to(conn) == "/users/log_in"
      refute get_session(conn, :two_factor_pending)

      conn = post(conn, "/users/two_factor", %{"code" => code(secret)})
      assert redirected_to(conn) == "/users/log_in"
      refute get_session(conn, :user_token)
    end

    test "a leftover remember-me cookie is cleared while the code is pending", %{
      conn: conn,
      user: user
    } do
      other = confirmed_user()
      leftover = Accounts.generate_user_session_token(other)

      conn =
        conn
        |> put_req_cookie(@remember_me_cookie, leftover)
        |> password_login(user)

      assert %{max_age: 0} = conn.resp_cookies[@remember_me_cookie]
    end
  end

  test "with no pending step the page sends the person to log in", %{conn: conn} do
    assert redirected_to(get(conn, "/users/two_factor")) == "/users/log_in"

    assert redirected_to(post(conn, "/users/two_factor", %{"code" => "123456"})) ==
             "/users/log_in"
  end

  test "without two-step login, login is unchanged", %{conn: conn} do
    user = confirmed_user()
    conn = password_login(conn, user)

    assert redirected_to(conn) == "/"
    assert get_session(conn, :user_token)
    refute get_session(conn, :two_factor_pending)
  end

  describe "Google and Facebook with two-step login on" do
    defp oauth_callback(conn, auth) do
      conn
      |> init_test_session(%{})
      |> fetch_flash()
      |> assign(:ueberauth_auth, auth)
      |> AuthController.callback(%{})
    end

    test "Google: pending, then the code logs in", %{conn: conn} do
      user = confirmed_user()
      {secret, _} = enable_two_factor(user)

      auth = %Ueberauth.Auth{
        provider: :google,
        strategy: Ueberauth.Strategy.Google,
        uid: "google-uid-#{System.unique_integer([:positive])}",
        info: %Ueberauth.Auth.Info{email: user.email, name: "Test Person"}
      }

      conn = oauth_callback(conn, auth)
      assert redirected_to(conn) == "/users/two_factor"
      refute get_session(conn, :user_token)

      # The callback was called directly, so carry its session by hand.
      conn =
        build_conn()
        |> init_test_session(%{two_factor_pending: get_session(conn, :two_factor_pending)})
        |> post("/users/two_factor", %{"code" => code(secret)})

      assert get_session(conn, :user_token)
    end

    test "Facebook: pending, then the code logs in", %{conn: conn} do
      user = confirmed_user()
      {secret, _} = enable_two_factor(user)

      auth = %Ueberauth.Auth{
        provider: :facebook,
        strategy: Ueberauth.Strategy.Facebook,
        uid: "fb-uid-#{System.unique_integer([:positive])}",
        info: %Ueberauth.Auth.Info{email: user.email, name: "Test Person"},
        extra: %Ueberauth.Auth.Extra{
          raw_info: %{token: %{access_token: "fb-token"}, user: %{"id" => "fb-1"}}
        }
      }

      conn = oauth_callback(conn, auth)
      assert redirected_to(conn) == "/users/two_factor"
      refute get_session(conn, :user_token)

      # The callback was called directly, so carry its session by hand.
      conn =
        build_conn()
        |> init_test_session(%{two_factor_pending: get_session(conn, :two_factor_pending)})
        |> post("/users/two_factor", %{"code" => code(secret)})

      assert get_session(conn, :user_token)
    end
  end
end
