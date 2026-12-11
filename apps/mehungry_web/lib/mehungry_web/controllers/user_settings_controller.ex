defmodule MehungryWeb.UserSettingsController do
  @moduledoc """
  The "Account" page (`/users/settings`): change email and password. Linked from
  the nutritionist workspace sidebar ("Account") and the consumer profile.

  Only for accounts with a password. A user who signs in with Google or
  Facebook has none (`OAuth.register_3rd_party_user/1` never sets one): their
  email and sign-in are managed by that provider, so the page shows a note
  instead of the forms, an update is refused, and the workspace sidebar hides
  the "Account" link.
  """
  use MehungryWeb, :controller

  alias Mehungry.Accounts
  alias MehungryWeb.UserAuth

  plug :assign_page
  plug :require_password_account when action in [:update]

  def edit(conn, _params) do
    render(conn, "edit.html")
  end

  def update(conn, %{"action" => "update_email"} = params) do
    %{"current_password" => password, "user" => user_params} = params
    user = conn.assigns.current_user

    case Accounts.apply_user_email(user, password, user_params) do
      {:ok, applied_user} ->
        Accounts.deliver_update_email_instructions(
          applied_user,
          user.email,
          &Routes.user_settings_url(conn, :confirm_email, &1)
        )

        conn
        |> put_flash(
          :info,
          gettext("A link to confirm your email change has been sent to the new address.")
        )
        |> redirect(to: Routes.user_settings_path(conn, :edit))

      {:error, changeset} ->
        render(conn, "edit.html", email_changeset: changeset)
    end
  end

  def update(conn, %{"action" => "update_password"} = params) do
    %{"current_password" => password, "user" => user_params} = params
    user = conn.assigns.current_user

    case Accounts.update_user_password(user, password, user_params) do
      {:ok, user} ->
        conn
        |> put_flash(:info, gettext("Password updated successfully."))
        |> put_session(:user_return_to, Routes.user_settings_path(conn, :edit))
        |> UserAuth.log_in_user(user)

      {:error, changeset} ->
        render(conn, "edit.html", password_changeset: changeset)
    end
  end

  def update(conn, _params), do: redirect(conn, to: Routes.user_settings_path(conn, :edit))

  def confirm_email(conn, %{"token" => token}) do
    case Accounts.update_user_email(conn.assigns.current_user, token) do
      :ok ->
        conn
        |> put_flash(:info, gettext("Email changed successfully."))
        |> redirect(to: Routes.user_settings_path(conn, :edit))

      :error ->
        conn
        |> put_flash(:error, gettext("Email change link is invalid or it has expired."))
        |> redirect(to: Routes.user_settings_path(conn, :edit))
    end
  end

  defp require_password_account(conn, _opts) do
    if conn.assigns.has_password do
      conn
    else
      conn
      |> put_flash(:error, gettext("Your email and sign-in are managed by Google or Facebook."))
      |> redirect(to: Routes.user_settings_path(conn, :edit))
      |> halt()
    end
  end

  defp assign_page(conn, _opts) do
    user = conn.assigns.current_user

    {back_path, back_label} =
      if Mehungry.Subscriptions.nutritionist?(user.id),
        do: {"/nutritionist", gettext("Back to your workspace")},
        else: {"/profile", gettext("Back to your profile")}

    conn
    |> assign(:page_title, gettext("Account"))
    |> assign(:has_password, is_binary(user.hashed_password))
    |> assign(:back_path, back_path)
    |> assign(:back_label, back_label)
    |> assign(:email_changeset, Accounts.change_user_email(user))
    |> assign(:password_changeset, Accounts.change_user_password(user))
  end
end
