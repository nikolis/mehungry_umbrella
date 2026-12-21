defmodule MehungryWeb.Api.V1.TwoFactorLoginTest do
  @moduledoc """
  Outside review D-9 on the mobile API: with two-step login on, login and the
  OAuth exchange answer `401 two_factor_required` with a short-lived
  `two_factor_token` and mint nothing; `POST /api/v1/auth/two_factor` takes the
  code and only then returns the bearer token.
  """
  use MehungryWeb.ConnCase

  import Ecto.Query

  alias Mehungry.Accounts
  alias Mehungry.Accounts.{UserToken, UserTotp}
  alias Mehungry.AccountsFixtures
  alias Mehungry.Repo

  defmodule FakeVerifier do
    def verify(_provider, %{"email" => email}), do: {:ok, %{email: email, name: "Fake"}}
  end

  setup do
    user = AccountsFixtures.user_fixture()
    {:ok, totp} = Accounts.begin_two_factor_setup(user)
    {:ok, codes} = Accounts.confirm_two_factor(user, NimbleTOTP.verification_code(totp.secret))
    # Forget the setup's step so the current code works for the login.
    Repo.update_all(from(t in UserTotp, where: t.id == ^totp.id), set: [last_used_at: nil])
    %{user: user, secret: totp.secret, codes: codes}
  end

  defp tokens(user),
    do: Repo.aggregate(from(t in UserToken, where: t.user_id == ^user.id), :count)

  defp login(conn, user) do
    post(conn, ~p"/api/v1/auth/login", %{
      "email" => user.email,
      "password" => AccountsFixtures.valid_user_password()
    })
  end

  test "login asks for the code and mints no token", %{conn: conn, user: user} do
    before = tokens(user)

    assert %{
             "errors" => %{
               "code" => "two_factor_required",
               "two_factor_token" => t,
               "detail" => d
             }
           } =
             json_response(login(conn, user), 401)

    assert is_binary(t)
    assert d =~ "authenticator app"
    assert tokens(user) == before
  end

  test "the Greek app gets the message in Greek", %{conn: conn, user: user} do
    conn = conn |> put_req_header("accept-language", "el") |> login(user)
    assert %{"errors" => %{"detail" => d}} = json_response(conn, 401)
    assert d =~ "Η σύνδεση δύο βημάτων"
  end

  test "the OAuth exchange asks for the code too", %{conn: conn, user: user} do
    Application.put_env(:mehungry_web, :oauth_token_verifier, FakeVerifier)
    on_exit(fn -> Application.delete_env(:mehungry_web, :oauth_token_verifier) end)
    before = tokens(user)

    conn = post(conn, ~p"/api/v1/auth/oauth/google", %{"email" => user.email})
    assert %{"errors" => %{"code" => "two_factor_required"}} = json_response(conn, 401)
    assert tokens(user) == before
  end

  describe "POST /api/v1/auth/two_factor" do
    defp pending_token(conn, user) do
      %{"errors" => %{"two_factor_token" => t}} = json_response(login(conn, user), 401)
      t
    end

    test "the right code returns the bearer token", %{conn: conn, user: user, secret: secret} do
      t = pending_token(conn, user)

      conn =
        post(build_conn(), ~p"/api/v1/auth/two_factor", %{
          "two_factor_token" => t,
          "code" => NimbleTOTP.verification_code(secret)
        })

      assert %{"data" => %{"token" => token, "user" => %{"email" => email}}} =
               json_response(conn, 200)

      assert is_binary(token)
      assert email == user.email
    end

    test "a recovery code works", %{conn: conn, user: user, codes: [recovery | _]} do
      t = pending_token(conn, user)

      conn =
        post(build_conn(), ~p"/api/v1/auth/two_factor", %{
          "two_factor_token" => t,
          "code" => recovery
        })

      assert %{"data" => %{"token" => _}} = json_response(conn, 200)
    end

    test "a wrong code is 401 invalid_two_factor_code", %{conn: conn, user: user} do
      t = pending_token(conn, user)

      conn =
        post(build_conn(), ~p"/api/v1/auth/two_factor", %{
          "two_factor_token" => t,
          "code" => "000000"
        })

      assert %{"errors" => %{"code" => "invalid_two_factor_code"}} = json_response(conn, 401)
    end

    test "a tampered or expired token is 401 two_factor_expired", %{user: user, secret: secret} do
      expired = Phoenix.Token.sign(MehungryWeb.Endpoint, "api two factor", user.id, signed_at: 0)

      for t <- ["tampered", expired] do
        conn =
          post(build_conn(), ~p"/api/v1/auth/two_factor", %{
            "two_factor_token" => t,
            "code" => NimbleTOTP.verification_code(secret)
          })

        assert %{"errors" => %{"code" => "two_factor_expired"}} = json_response(conn, 401)
      end
    end

    test "too many attempts are 429", %{conn: conn, user: user} do
      t = pending_token(conn, user)

      # The setup's confirm spent one of the five attempts.
      for _ <- 1..4 do
        post(build_conn(), ~p"/api/v1/auth/two_factor", %{"two_factor_token" => t, "code" => "1"})
      end

      conn =
        post(build_conn(), ~p"/api/v1/auth/two_factor", %{"two_factor_token" => t, "code" => "1"})

      assert json_response(conn, 429)
    end
  end
end
