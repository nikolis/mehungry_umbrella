defmodule MehungryWeb.UserClaimController do
  @moduledoc """
  Lets a new registrant claim a login-less account a professional created for
  them. The claim token proves possession of the shareable link; on success the
  account gains real credentials and keeps all of its existing data.
  """
  use MehungryWeb, :controller

  alias Mehungry.{Accounts, Professionals}
  alias MehungryWeb.UserAuth

  def edit(conn, %{"token" => token} = params) do
    case Accounts.get_managed_user_by_claim_token(token) do
      nil ->
        conn
        |> put_flash(:error, gettext("This claim link is invalid or has expired."))
        |> redirect(to: Routes.user_registration_path(conn, :new))

      user ->
        conn = put_claim_locale(conn, user, params)
        # Render an empty email field — the placeholder address on the managed
        # account is synthetic and must not be shown or submitted.
        changeset = Accounts.change_user_claim(%{user | email: nil})
        render_claim(conn, changeset, token, user)
    end
  end

  # The page speaks the client's language (worklist 7-F): `?lang=` when they
  # switch, else the language of the nutritionist who set the account up — a
  # client of a Greek practice gets Greek even in an English browser.
  defp put_claim_locale(conn, user, params) do
    locale =
      case {params["lang"], user.managed_by_professional_id} do
        {lang, _} when lang in ["en", "el"] -> lang
        {_, nil} -> conn.assigns[:locale] || "en"
        {_, pid} -> Accounts.get_user_language(pid)
      end

    Gettext.put_locale(MehungryWeb.Gettext, locale)

    conn
    |> assign(:locale, locale)
    |> put_session("locale", locale)
  end

  # Names the nutritionist, never the account's placeholder username.
  defp render_claim(conn, changeset, token, user) do
    render(conn, "edit.html",
      changeset: changeset,
      token: token,
      nutritionist_name:
        user.managed_by_professional_id &&
          Professionals.professional_display_name(user.managed_by_professional_id),
      locale: conn.assigns[:locale] || "en",
      page_title: gettext("Claim your account")
    )
  end

  @doc """
  Stashes the claim token in the session and kicks off the provider OAuth flow,
  so the callback can claim this managed account instead of creating a new user.
  """
  def oauth_request(conn, %{"token" => token, "provider" => provider})
      when provider in ["google", "facebook"] do
    case Accounts.get_managed_user_by_claim_token(token) do
      nil ->
        conn
        |> put_flash(:error, gettext("This claim link is invalid or has expired."))
        |> redirect(to: Routes.user_registration_path(conn, :new))

      _user ->
        conn
        |> put_session("claim_token", token)
        |> redirect(to: Routes.auth_path(conn, :request, provider))
    end
  end

  def update(conn, %{"token" => token, "user" => user_params}) do
    case Accounts.claim_managed_account(token, user_params) do
      {:ok, user} ->
        conn
        |> put_flash(:info, gettext("Welcome! Your account is ready."))
        |> UserAuth.put_questionnaire_return(user)
        |> UserAuth.log_in_user(user, user_params)

      {:error, %Ecto.Changeset{} = changeset} ->
        user = changeset.data

        conn
        |> put_claim_locale(user, %{"lang" => get_session(conn, "locale")})
        |> render_claim(changeset, token, user)

      :error ->
        conn
        |> put_flash(:error, gettext("This claim link is invalid or has expired."))
        |> redirect(to: Routes.user_registration_path(conn, :new))
    end
  end
end
