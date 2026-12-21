defmodule MehungryWeb.UserTwoFactorSettingsController do
  @moduledoc """
  Turning two-step login on and off (`/users/settings/two_factor`, outside
  review D-9). Every action works on the signed-in user only — there are no ids
  in these routes. Open to every account (password, Google or Facebook).

  * `GET` — the QR code and the key to type by hand, plus a code box.
  * `POST` — confirms with a code; on success shows the ten recovery codes
    once (rendered, never redirected to, and sent with `no-store`).
  * `DELETE` — turns it off; needs a code or a recovery code.
  """
  use MehungryWeb, :controller

  alias Mehungry.Accounts

  @settings_anchor "/users/settings#two-factor"

  def new(conn, _params) do
    user = conn.assigns.current_user

    case Accounts.begin_two_factor_setup(user) do
      {:ok, totp} ->
        render_setup(conn, user, totp, nil)

      {:error, :already_enabled} ->
        conn
        |> put_flash(:info, gettext("Two-step login is already on."))
        |> redirect(to: @settings_anchor)
    end
  end

  def create(conn, params) do
    user = conn.assigns.current_user

    case Accounts.confirm_two_factor(user, params["code"] || "") do
      {:ok, codes} ->
        conn
        |> put_resp_header("cache-control", "no-store")
        |> render("recovery_codes.html", codes: codes)

      {:error, :already_enabled} ->
        redirect(conn, to: @settings_anchor)

      {:error, :rate_limited} ->
        conn
        |> put_flash(:error, gettext("Too many attempts. Try again in 10 minutes."))
        |> redirect(to: @settings_anchor)

      {:error, _} ->
        case Accounts.begin_two_factor_setup(user) do
          {:ok, totp} ->
            conn
            |> put_status(:unprocessable_entity)
            |> render_setup(
              user,
              totp,
              gettext("That code is not right. Check the time on your phone and try again.")
            )

          _ ->
            redirect(conn, to: @settings_anchor)
        end
    end
  end

  def delete(conn, params) do
    case Accounts.disable_two_factor(conn.assigns.current_user, params["code"] || "") do
      :ok ->
        conn
        |> put_flash(:info, gettext("Two-step login is off."))
        |> redirect(to: @settings_anchor)

      {:error, :rate_limited} ->
        conn
        |> put_flash(:error, gettext("Too many attempts. Try again in 10 minutes."))
        |> redirect(to: @settings_anchor)

      {:error, _} ->
        conn
        |> put_flash(
          :error,
          gettext("That code is not right. Two-step login is still on.")
        )
        |> redirect(to: @settings_anchor)
    end
  end

  defp render_setup(conn, user, totp, error) do
    uri = Accounts.two_factor_otpauth_uri(user, totp)

    conn
    |> put_resp_header("cache-control", "no-store")
    |> render("new.html",
      page_title: gettext("Two-step login"),
      qr_svg: uri |> EQRCode.encode() |> EQRCode.svg(viewbox: true),
      manual_key: Accounts.two_factor_manual_key(totp),
      error_message: error
    )
  end
end
