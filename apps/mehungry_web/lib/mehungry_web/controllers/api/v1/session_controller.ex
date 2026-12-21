defmodule MehungryWeb.Api.V1.SessionController do
  @moduledoc """
  Token auth for the mobile client (spec §3): register, login, OAuth exchange,
  and logout. Bearer tokens are minted via `MehungryWeb.Api.Auth` (reusing the
  existing `"session"` token context).
  """
  use MehungryWeb, :controller

  alias Mehungry.Accounts
  alias Mehungry.RateLimit
  alias MehungryWeb.Api.Auth
  alias MehungryWeb.Api.OAuthVerifier
  alias MehungryWeb.Api.V1.UserJSON

  action_fallback MehungryWeb.Api.V1.FallbackController

  @register_limit 5
  @register_window_ms 600_000

  def register(conn, params) do
    with :ok <- throttle(conn, "api_register"),
         {:ok, user} <- Accounts.register_user(registration_attrs(params)) do
      maybe_set_alias(user, params["alias"])
      token = Auth.mint(user)

      conn
      |> put_status(:created)
      |> json(UserJSON.auth(token, user, %{requires_confirmation: is_nil(user.confirmed_at)}))
    end
  end

  # `alias` lives on the profile (auto-created by register_user), not the User.
  defp maybe_set_alias(_user, blank) when blank in [nil, ""], do: :ok

  defp maybe_set_alias(user, alias_name) do
    case Accounts.get_user_profile_by_user_id(user.id) do
      nil -> :ok
      profile -> Accounts.update_user_profile(profile, %{"alias" => alias_name})
    end
  end

  def login(conn, %{"email" => email, "password" => password}) do
    case Accounts.get_user_by_email_and_password(email, password) do
      nil -> {:error, :unauthorized}
      user -> sign_in(conn, user)
    end
  end

  def login(conn, _params), do: send_error(conn, :bad_request)

  def oauth(conn, %{"provider" => provider} = params) do
    with {:ok, profile} <- OAuthVerifier.verify_provider(provider, params),
         {:ok, user} <- Accounts.find_or_create_from_profile(profile) do
      sign_in(conn, user)
    else
      {:error, %Ecto.Changeset{} = cs} ->
        conn |> MehungryWeb.Api.V1.FallbackController.call({:error, cs})

      {:error, _reason} ->
        send_error(conn, :unauthorized)
    end
  end

  @two_factor_salt "api two factor"
  @two_factor_max_age 600

  @doc """
  `POST /api/v1/auth/two_factor` (D-9): the second step of a login or OAuth
  exchange that answered `401 two_factor_required`. Takes that response's
  `two_factor_token` (10 minutes) and a code from the authenticator app or a
  recovery code; checks it with the same `Accounts.verify_two_factor/2` as the
  web login and only then mints the bearer token.
  """
  def two_factor(conn, %{"two_factor_token" => signed, "code" => code})
      when is_binary(signed) and is_binary(code) do
    with {:ok, user_id} <-
           Phoenix.Token.verify(MehungryWeb.Endpoint, @two_factor_salt, signed,
             max_age: @two_factor_max_age
           ),
         %Accounts.User{} = user <- Accounts.get_user(user_id) do
      if Accounts.two_factor_enabled?(user) do
        case Accounts.verify_two_factor(user, code) do
          ok when ok in [:ok, {:ok, :recovery_code}] -> mint(conn, user)
          {:error, :rate_limited} -> {:error, :rate_limited}
          {:error, _} -> two_factor_error(conn, "invalid_two_factor_code")
        end
      else
        mint(conn, user)
      end
    else
      _ -> two_factor_error(conn, "two_factor_expired")
    end
  end

  def two_factor(conn, _params), do: send_error(conn, :bad_request)

  # Every way in ends here: with two-step login on, no token is minted until
  # the code is given to `two_factor/2`.
  defp sign_in(conn, user) do
    if Accounts.two_factor_enabled?(user) do
      conn
      |> put_status(:unauthorized)
      |> json(%{
        errors: %{
          detail:
            gettext(
              "Two-step login is on for this account. Enter the code from your authenticator app."
            ),
          code: "two_factor_required",
          two_factor_token: Phoenix.Token.sign(MehungryWeb.Endpoint, @two_factor_salt, user.id)
        }
      })
    else
      mint(conn, user)
    end
  end

  defp mint(conn, user), do: json(conn, UserJSON.auth(Auth.mint(user), user))

  defp two_factor_error(conn, "invalid_two_factor_code" = code) do
    conn
    |> put_status(:unauthorized)
    |> json(%{
      errors: %{detail: gettext("That code is not right. Please try again."), code: code}
    })
  end

  defp two_factor_error(conn, "two_factor_expired" = code) do
    conn
    |> put_status(:unauthorized)
    |> json(%{
      errors: %{detail: gettext("Your login session expired. Please log in again."), code: code}
    })
  end

  def delete(conn, _params) do
    conn |> MehungryWeb.Api.AuthPlug.bearer_token() |> Auth.revoke()
    send_resp(conn, :no_content, "")
  end

  defp registration_attrs(params) do
    %{
      "email" => params["email"],
      "password" => params["password"],
      "alias" => params["alias"]
    }
  end

  defp throttle(conn, prefix) do
    key = prefix <> ":" <> client_ip(conn)

    case RateLimit.hit(key, @register_limit, @register_window_ms) do
      :ok -> :ok
      {:error, :rate_limited} -> {:error, :rate_limited}
    end
  end

  defp client_ip(conn) do
    case Plug.Conn.get_req_header(conn, "x-forwarded-for") do
      [value | _] -> value |> String.split(",") |> List.first() |> String.trim()
      [] -> conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end

  defp send_error(conn, :bad_request),
    do: conn |> put_status(:bad_request) |> json(%{errors: %{detail: "Bad request"}})

  defp send_error(conn, :unauthorized),
    do: conn |> put_status(:unauthorized) |> json(%{errors: %{detail: "unauthorized"}})
end
