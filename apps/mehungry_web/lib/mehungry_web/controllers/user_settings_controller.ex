defmodule MehungryWeb.UserSettingsController do
  @moduledoc """
  The "Account" page (`/users/settings`): change email and password. Linked from
  the nutritionist workspace sidebar ("Account") and the consumer profile.

  The email and password forms are only for accounts with a password. A user
  who signs in with Google or Facebook has none
  (`OAuth.register_3rd_party_user/1` never sets one): their email and sign-in
  are managed by that provider, so the page shows a note instead of the forms
  and an update is refused. Two-step login (D-9,
  `MehungryWeb.UserTwoFactorSettingsController`) and account deletion are on
  the page for every account.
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
        |> UserAuth.log_in_user(user, %{}, two_factor_verified: true)

      {:error, changeset} ->
        render(conn, "edit.html", password_changeset: changeset)
    end
  end

  def update(conn, _params), do: redirect(conn, to: Routes.user_settings_path(conn, :edit))

  @doc """
  The old `GET /users/delete` link. Deleting on a GET let any other site erase
  a visitor's account with a link or an image (security worklist S1-03), so it
  now only leads to the confirmation form on this page.
  """
  def delete_account_page(conn, _params) do
    redirect(conn, to: Routes.user_settings_path(conn, :edit) <> "#delete-account")
  end

  @doc """
  `DELETE /users/delete`: erases the account once the person has confirmed it —
  their password, or their email when they sign in with Google or Facebook
  (they have no password). The CSRF token is checked by the `:browser` pipeline.
  """
  def delete_account(conn, params) do
    user = conn.assigns.current_user

    if deletion_confirmed?(user, Map.get(params, "confirmation")) do
      conn
      |> put_flash(:info, gettext("Your account has been deleted."))
      |> UserAuth.delete_user()
    else
      error =
        if conn.assigns.has_password,
          do: gettext("That password is not correct. Your account was not deleted."),
          else: gettext("That email does not match. Your account was not deleted.")

      conn
      |> put_status(:unprocessable_entity)
      |> render("edit.html", delete_error: error)
    end
  end

  defp deletion_confirmed?(%{hashed_password: hashed} = user, confirmation)
       when is_binary(hashed) and is_binary(confirmation) do
    Accounts.User.valid_password?(user, confirmation)
  end

  defp deletion_confirmed?(%{hashed_password: nil} = user, confirmation)
       when is_binary(confirmation) and confirmation != "" do
    String.downcase(String.trim(confirmation)) == String.downcase(user.email)
  end

  defp deletion_confirmed?(_user, _confirmation), do: false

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

  defp confirmed_two_factor(user) do
    case Accounts.get_two_factor(user) do
      %{confirmed_at: %DateTime{}} = totp -> totp
      _ -> nil
    end
  end

  defp assign_two_factor(conn, totp) do
    conn
    |> assign(:two_factor, totp)
    |> assign(:recovery_codes_left, Accounts.recovery_codes_left(totp))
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
    |> assign(:delete_error, nil)
    |> assign_two_factor(confirmed_two_factor(user))
  end
end
