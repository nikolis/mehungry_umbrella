defmodule MehungryWeb.UserTwoFactorController do
  @moduledoc """
  The second step of a browser login (`/users/two_factor`, outside review D-9).

  `MehungryWeb.UserAuth.log_in_user/4` sends an account with two-step login
  here with only a `:two_factor_pending` marker in the session (no session
  token yet). A right code from the authenticator app, or an unused recovery
  code, finishes the login through `UserAuth.complete_log_in/4`. The marker
  lasts 10 minutes; code attempts are limited by
  `Mehungry.Accounts.verify_two_factor/2`.
  """
  use MehungryWeb, :controller

  alias Mehungry.Accounts
  alias MehungryWeb.UserAuth

  def new(conn, _params) do
    case UserAuth.two_factor_pending(conn) do
      nil -> expired(conn)
      _pending -> render(conn, "new.html", error_message: nil)
    end
  end

  def create(conn, params) do
    with %{"user_id" => user_id} = pending <- UserAuth.two_factor_pending(conn),
         %Accounts.User{} = user <- Accounts.get_user(user_id) do
      if Accounts.two_factor_enabled?(user) do
        verify(conn, user, pending, params["code"])
      else
        finish(conn, user, pending)
      end
    else
      _ -> expired(conn)
    end
  end

  def delete(conn, _params) do
    conn
    |> UserAuth.clear_two_factor_pending()
    |> redirect(to: "/users/log_in")
  end

  defp verify(conn, user, pending, code) do
    case Accounts.verify_two_factor(user, code || "") do
      :ok ->
        finish(conn, user, pending)

      {:ok, :recovery_code} ->
        left = Accounts.recovery_codes_left(Accounts.get_two_factor(user))

        conn
        |> put_flash(
          :info,
          ngettext(
            "You used a recovery code. %{count} recovery code is left.",
            "You used a recovery code. %{count} recovery codes are left.",
            left
          )
        )
        |> finish(user, pending)

      {:error, :rate_limited} ->
        conn
        |> UserAuth.clear_two_factor_pending()
        |> put_flash(:error, gettext("Too many attempts. Try again in 10 minutes."))
        |> redirect(to: "/users/log_in")

      {:error, _} ->
        conn
        |> put_status(:unprocessable_entity)
        |> render("new.html",
          error_message: gettext("That code is not right. Please try again.")
        )
    end
  end

  defp finish(conn, user, pending) do
    UserAuth.complete_log_in(
      conn,
      user,
      %{"remember_me" => pending["remember_me"]},
      pending["return_to"]
    )
  end

  defp expired(conn) do
    conn
    |> UserAuth.clear_two_factor_pending()
    |> put_flash(:error, gettext("Your login session expired. Please log in again."))
    |> redirect(to: "/users/log_in")
  end
end
