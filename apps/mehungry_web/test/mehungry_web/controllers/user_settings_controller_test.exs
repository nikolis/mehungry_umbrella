defmodule MehungryWeb.UserSettingsControllerTest do
  use MehungryWeb.ConnCase, async: true

  alias Mehungry.Accounts
  import Mehungry.AccountsFixtures

  setup :register_and_log_in_user

  describe "GET /users/settings" do
    test "renders settings page", %{conn: conn} do
      conn = get(conn, Routes.user_settings_path(conn, :edit))
      response = html_response(conn, 200)
      assert response =~ "id=\"update_password\""
    end

    test "redirects if user is not logged in" do
      conn = build_conn()
      conn = get(conn, Routes.user_settings_path(conn, :edit))
      assert redirected_to(conn) == Routes.user_session_path(conn, :new)
    end
  end

  describe "PUT /users/settings (change password form)" do
    test "updates the user password and resets tokens", %{conn: conn, user: user} do
      new_password_conn =
        put(conn, Routes.user_settings_path(conn, :update), %{
          "action" => "update_password",
          "current_password" => valid_user_password(),
          "user" => %{
            "password" => "new valid password",
            "password_confirmation" => "new valid password"
          }
        })

      assert redirected_to(new_password_conn) == Routes.user_settings_path(conn, :edit)
      assert get_session(new_password_conn, :user_token) != get_session(conn, :user_token)
      assert new_password_conn.assigns.flash["info"] =~ "Password updated successfully"
      assert Accounts.get_user_by_email_and_password(user.email, "new valid password")
    end

    test "does not update password on invalid data", %{conn: conn} do
      old_password_conn =
        put(conn, Routes.user_settings_path(conn, :update), %{
          "action" => "update_password",
          "current_password" => "invalid",
          "user" => %{
            "password" => "too short",
            "password_confirmation" => "does not match"
          }
        })

      response = html_response(old_password_conn, 200)
      assert response =~ "id=\"update_password\""
      assert response =~ "should be at least 12 character(s)"
      assert response =~ "does not match password"
      assert response =~ "is not valid"

      assert get_session(old_password_conn, :user_token) == get_session(conn, :user_token)
    end
  end

  describe "PUT /users/settings (change email form)" do
    @tag :capture_log
    test "updates the user email", %{conn: conn, user: user} do
      conn =
        put(conn, Routes.user_settings_path(conn, :update), %{
          "action" => "update_email",
          "current_password" => valid_user_password(),
          "user" => %{"email" => unique_user_email()}
        })

      assert redirected_to(conn) == Routes.user_settings_path(conn, :edit)
      assert conn.assigns.flash["info"] =~ "A link to confirm your email"
      assert Accounts.get_user_by_email(user.email)
    end

    test "does not update email on invalid data", %{conn: conn} do
      conn =
        put(conn, Routes.user_settings_path(conn, :update), %{
          "action" => "update_email",
          "current_password" => "invalid",
          "user" => %{"email" => "with spaces"}
        })

      response = html_response(conn, 200)
      assert response =~ "id=\"update_password\""
      assert response =~ "must have the @ sign and no spaces"
      assert response =~ "is not valid"
    end
  end

  describe "GET /users/settings/confirm_email/:token" do
    setup %{user: user} do
      email = unique_user_email()

      token =
        extract_user_token(fn url ->
          Accounts.deliver_update_email_instructions(%{user | email: email}, user.email, url)
        end)

      %{token: token, email: email}
    end

    test "updates the user email once", %{conn: conn, user: user, token: token, email: email} do
      conn = get(conn, Routes.user_settings_path(conn, :confirm_email, token))
      assert redirected_to(conn) == Routes.user_settings_path(conn, :edit)
      assert conn.assigns.flash["info"] =~ "Email changed successfully"
      refute Accounts.get_user_by_email(user.email)
      assert Accounts.get_user_by_email(email)

      conn = get(conn, Routes.user_settings_path(conn, :confirm_email, token))
      assert redirected_to(conn) == Routes.user_settings_path(conn, :edit)
      assert conn.assigns.flash["error"] =~ "Email change link is invalid or it has expired"
    end

    test "does not update email with invalid token", %{conn: conn, user: user} do
      conn = get(conn, Routes.user_settings_path(conn, :confirm_email, "oops"))
      assert redirected_to(conn) == Routes.user_settings_path(conn, :edit)
      assert conn.assigns.flash["error"] =~ "Email change link is invalid or it has expired"
      assert Accounts.get_user_by_email(user.email)
    end

    test "redirects if user is not logged in", %{token: token} do
      conn = build_conn()
      conn = get(conn, Routes.user_settings_path(conn, :confirm_email, token))
      assert redirected_to(conn) == Routes.user_session_path(conn, :new)
    end
  end

  # Security worklist S1-03: deletion used to be a plain GET, so any other site
  # could erase a logged-in visitor's account with a link or an <img>.
  describe "account deletion" do
    test "GET /users/delete no longer deletes, it leads to the form", %{conn: conn, user: user} do
      conn = get(conn, ~p"/users/delete")

      assert redirected_to(conn) == Routes.user_settings_path(conn, :edit) <> "#delete-account"
      assert Accounts.get_user!(user.id)
    end

    test "the settings page shows the delete form", %{conn: conn} do
      response = conn |> get(Routes.user_settings_path(conn, :edit)) |> html_response(200)
      assert response =~ ~s(id="delete_account_form")
    end

    test "DELETE without a CSRF token is refused", %{conn: conn, user: user} do
      conn = Plug.Conn.put_private(conn, :plug_skip_csrf_protection, false)

      assert_raise Plug.CSRFProtection.InvalidCSRFTokenError, fn ->
        delete(conn, ~p"/users/delete", %{"confirmation" => valid_user_password()})
      end

      assert Accounts.get_user!(user.id)
    end

    test "DELETE with a wrong password keeps the account", %{conn: conn, user: user} do
      conn = delete(conn, ~p"/users/delete", %{"confirmation" => "not my password"})

      assert html_response(conn, 422) =~ "Your account was not deleted"
      assert Accounts.get_user!(user.id)
    end

    test "DELETE with the password deletes the account and logs out", %{conn: conn, user: user} do
      conn = delete(conn, ~p"/users/delete", %{"confirmation" => valid_user_password()})

      assert redirected_to(conn) == "/"
      refute get_session(conn, :user_token)
      refute Mehungry.Repo.get(Accounts.User, user.id)
    end

    test "a Google or Facebook account confirms with its email", %{conn: conn} do
      {:ok, oauth_user} =
        Accounts.register_3rd_party_user(%{email: unique_user_email(), name: "Oauth User"})

      conn = log_in_user(conn, oauth_user)

      wrong = delete(conn, ~p"/users/delete", %{"confirmation" => "someone@else.com"})
      assert html_response(wrong, 422) =~ "Your account was not deleted"
      assert Mehungry.Repo.get(Accounts.User, oauth_user.id)

      right =
        delete(conn, ~p"/users/delete", %{
          "confirmation" => " " <> String.upcase(oauth_user.email) <> " "
        })

      assert redirected_to(right) == "/"
      refute Mehungry.Repo.get(Accounts.User, oauth_user.id)
    end
  end

  describe "logging out" do
    test "GET /users/log_out is gone; DELETE logs out", %{conn: conn} do
      get_conn = get(conn, "/users/log_out")
      assert get_conn.status == 404
      assert get_session(get_conn, :user_token)

      conn = delete(conn, ~p"/users/log_out")
      assert redirected_to(conn) == "/"
      refute get_session(conn, :user_token)
    end
  end

  describe "a Google or Facebook account (no password)" do
    setup %{conn: conn} do
      {:ok, user} =
        Accounts.register_3rd_party_user(%{
          email: unique_user_email(),
          name: "Oauth User"
        })

      %{conn: log_in_user(conn, user), oauth_user: user}
    end

    test "sees a note instead of the email and password forms", %{conn: conn} do
      response = conn |> get(Routes.user_settings_path(conn, :edit)) |> html_response(200)

      assert response =~ "id=\"oauth-account\""
      refute response =~ "id=\"update_email\""
      refute response =~ "id=\"update_password\""
    end

    test "can't update email or password", %{conn: conn, oauth_user: user} do
      conn =
        put(conn, Routes.user_settings_path(conn, :update), %{
          "action" => "update_email",
          "current_password" => "",
          "user" => %{"email" => unique_user_email()}
        })

      assert redirected_to(conn) == Routes.user_settings_path(conn, :edit)
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Google or Facebook"
      assert Accounts.get_user!(user.id).email == user.email
    end
  end
end
