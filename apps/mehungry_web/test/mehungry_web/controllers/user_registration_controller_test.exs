defmodule MehungryWeb.UserRegistrationControllerTest do
  use MehungryWeb.ConnCase, async: true

  import Mehungry.AccountsFixtures

  alias Mehungry.Accounts

  describe "GET /users/register" do
    test "renders registration page", %{conn: conn} do
      conn = get(conn, Routes.user_registration_path(conn, :new))
      response = html_response(conn, 200)
      assert response =~ "Register"
      assert response =~ "Log in"
      # The password-reset link does not belong on the registration form.
      refute response =~ "Forgot your password?"
      refute response =~ "start Pro for your practice"
      assert is_nil(get_session(conn, :user_return_to))
    end

    test "links the Terms and Privacy Policy", %{conn: conn} do
      html = conn |> get(Routes.user_registration_path(conn, :new)) |> html_response(200)

      assert html =~ ~s(href="/terms")
      assert html =~ ~s(href="/privacy_policy")
    end

    test "leaves room to scroll the last link clear of the cookie banner", %{conn: conn} do
      html = conn |> get(Routes.user_registration_path(conn, :new)) |> html_response(200)

      assert html =~ ~s(id="cookie-consent-banner")
      assert html =~ ~s(id="cookie-consent-spacer")
    end

    test "?plan=pro says the free month needs a card before checkout", %{conn: conn} do
      html = conn |> get("/users/register?plan=pro") |> html_response(200)

      assert html =~ "a card is needed, and nothing is charged for 30 days"
    end

    test "?plan=pro remembers the nutritionist intent for after sign-in", %{conn: conn} do
      conn = get(conn, Routes.user_registration_path(conn, :new), %{"plan" => "pro"})
      response = html_response(conn, 200)

      assert response =~ "start Pro for your practice"
      assert get_session(conn, :user_return_to) =~ ~r{^/(en|el)/upgrade\?plan=pro$}
    end

    test "a sign-in after ?plan=pro lands on the Pro plan of the upgrade page", %{conn: conn} do
      user = user_fixture()
      # Sign-in requires a confirmed email.
      {:ok, _} = Mehungry.Repo.transaction(Accounts.confirm_user_multi(user))

      conn =
        conn
        |> get(Routes.user_registration_path(conn, :new), %{"plan" => "pro"})
        |> recycle()
        |> post(Routes.user_session_path(conn, :create), %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) =~ ~r{^/(en|el)/upgrade\?plan=pro$}
    end
  end

  describe "Pro intent across browsers" do
    @tag :capture_log
    test "registering after ?plan=pro stores the plan on the user", %{conn: conn} do
      email = unique_user_email()

      conn
      |> get(Routes.user_registration_path(conn, :new), %{"plan" => "pro"})
      |> recycle()
      |> from_own_ip("203.0.113.71")
      |> post(Routes.user_registration_path(conn, :create), %{
        "user" => valid_user_attributes(email: email)
      })

      assert Accounts.get_user_by_email(email).signup_plan == "pro"
    end

    @tag :capture_log
    test "a plain registration stores no plan", %{conn: conn} do
      email = unique_user_email()

      conn
      |> from_own_ip("203.0.113.72")
      |> post(Routes.user_registration_path(conn, :create), %{
        "user" => valid_user_attributes(email: email)
      })

      assert is_nil(Accounts.get_user_by_email(email).signup_plan)
    end

    test "the first sign-in in a browser with no session lands on the Pro plan, once" do
      user = confirmed_user_with_plan()
      login = %{"user" => %{"email" => user.email, "password" => valid_user_password()}}

      # A fresh conn: the confirmation email was opened in another browser.
      conn = post(build_conn(), Routes.user_session_path(build_conn(), :create), login)
      assert redirected_to(conn) =~ ~r{^/(en|el)/upgrade\?plan=pro$}
      assert is_nil(Accounts.get_user!(user.id).signup_plan)

      conn = post(build_conn(), Routes.user_session_path(build_conn(), :create), login)
      assert redirected_to(conn) == "/"
    end

    test "someone already on the nutritionist tier is not sent to the upgrade page" do
      user = confirmed_user_with_plan()
      {:ok, _} = Mehungry.Subscriptions.grant_nutritionist(user.id)

      conn =
        post(build_conn(), Routes.user_session_path(build_conn(), :create), %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == "/"
      assert is_nil(Accounts.get_user!(user.id).signup_plan)
    end

    # Sign-up POSTs are throttled per IP (5 per 10 min, `RegistrationThrottle`)
    # and every test shares 127.0.0.1, so these use their own addresses rather
    # than eat into the budget the other registration tests rely on.
    defp from_own_ip(conn, ip), do: put_req_header(conn, "x-forwarded-for", ip)

    defp confirmed_user_with_plan do
      user = user_fixture()
      {:ok, _} = Mehungry.Repo.transaction(Accounts.confirm_user_multi(user))
      {:ok, user} = Accounts.set_signup_plan(user, "pro")
      user
    end
  end

  describe "POST /users/register" do
    @tag :capture_log
    test "creates account and redirects to login for email confirmation", %{conn: conn} do
      email = unique_user_email()

      conn =
        post(conn, Routes.user_registration_path(conn, :create), %{
          "user" => valid_user_attributes(email: email)
        })

      # The account is created but the user is NOT logged in — they must confirm
      # their email first.
      assert Accounts.get_user_by_email(email)
      refute get_session(conn, :user_token)
      assert redirected_to(conn) == Routes.user_session_path(conn, :new)

      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "check your email"
    end

    test "render errors for invalid data", %{conn: conn} do
      conn =
        post(conn, Routes.user_registration_path(conn, :create), %{
          "user" => %{"email" => "with spaces", "password" => "too short"}
        })

      response = html_response(conn, 200)
      assert response =~ "Register"
      assert response =~ "must have the @ sign and no spaces"
      assert response =~ "should be at least 12 character"
    end
  end
end
