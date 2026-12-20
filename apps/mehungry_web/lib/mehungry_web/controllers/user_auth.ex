defmodule MehungryWeb.UserAuth do
  @moduledoc false

  import Plug.Conn
  import Phoenix.Controller

  alias Mehungry.Accounts
  alias MehungryWeb.Router.Helpers, as: Routes

  # Make the remember me cookie valid for 60 days.
  # If you want bump or reduce this value, also change
  # the token expiry itself in UserToken.
  @max_age 60 * 60 * 24 * 60
  @remember_me_cookie "_mehungry_web_user_remember_me"
  @remember_me_options [sign: true, max_age: @max_age, same_site: "Lax"]

  @doc """
  Logs the user in.

  It renews the session ID and clears the whole session
  to avoid fixation attacks. See the renew_session
  function to customize this behaviour.

  It also sets a `:live_socket_id` key in the session,
  so LiveView sessions are identified and automatically
  disconnected on log out. The line can be safely removed
  if you are not using LiveView.
  """
  def log_in_user(conn, user, params \\ %{}) do
    token = Accounts.generate_user_session_token(user)
    user_return_to = get_session(conn, :user_return_to)
    # Always consumed, even when the session already names a destination, so
    # the plan redirect happens on the first sign-in only.
    signup_plan_path = signup_plan_path(conn, user)

    conn
    |> renew_session()
    |> put_session(:user_token, token)
    |> put_session(:live_socket_id, "users_sessions:#{Base.url_encode64(token)}")
    |> maybe_write_remember_me_cookie(token, params)
    |> redirect(to: user_return_to || signup_plan_path || signed_in_path(conn))
  end

  @doc """
  After a managed account is claimed: when the nutritionist sent their
  questionnaire with the invitation to join (D-6), make it the place
  `log_in_user/3` lands on. That page asks for the health-data consent before
  any question. Otherwise the conn is returned unchanged.
  """
  def put_questionnaire_return(conn, user) do
    with %{professional_id: professional_id} <-
           Mehungry.Professionals.get_assignment_for_client(user.id),
         true <- Mehungry.Professionals.questionnaire_after_connect?(professional_id, user.id) do
      put_session(
        conn,
        :user_return_to,
        "/#{MehungryWeb.Locale.detect(conn)}/nutritionist-onboarding/#{professional_id}"
      )
    else
      _ -> conn
    end
  end

  # A nutritionist who registered via `/register?plan=pro` goes to the Pro plan
  # on their first sign-in. The plan is read from the user, not the session, so
  # it still works when the confirmation email was opened in another browser.
  defp signup_plan_path(conn, user) do
    with "pro" <- Accounts.consume_signup_plan(user),
         false <- Mehungry.Subscriptions.nutritionist?(user.id) do
      "/#{MehungryWeb.Locale.detect(conn)}/upgrade?plan=pro"
    else
      _ -> nil
    end
  end

  defp maybe_write_remember_me_cookie(conn, token, %{"remember_me" => "true"}) do
    put_resp_cookie(conn, @remember_me_cookie, token, @remember_me_options)
  end

  defp maybe_write_remember_me_cookie(conn, _token, _params) do
    conn
  end

  # This function renews the session ID and erases the whole
  # session to avoid fixation attacks. If there is any data
  # in the session you may want to preserve after log in/log out,
  # you must explicitly fetch the session data before clearing
  # and then immediately set it after clearing, for example:
  #
  #     defp renew_session(conn) do
  #       preferred_locale = get_session(conn, :preferred_locale)
  #
  #       conn
  #       |> configure_session(renew: true)
  #       |> clear_session()
  #       |> put_session(:preferred_locale, preferred_locale)
  #     end
  #
  defp renew_session(conn) do
    conn
    |> configure_session(renew: true)
    |> clear_session()
  end

  @doc """
  Deletes user.

  It clears all session data for safety and deltes user. See renew_session.
  """
  def delete_user(conn) do
    user_token = get_session(conn, :user_token)
    user = Accounts.get_user_by_session_token(user_token)
    Accounts.delete_user(user)
    user_token && Accounts.delete_session_token(user_token)

    if live_socket_id = get_session(conn, :live_socket_id) do
      MehungryWeb.Endpoint.broadcast(live_socket_id, "disconnect", %{})
    end

    conn
    |> renew_session()
    |> delete_resp_cookie(@remember_me_cookie)
    |> redirect(to: "/")
  end

  @doc """
  Logs the user out.

  It clears all session data for safety. See renew_session.
  """
  def log_out_user(conn) do
    user_token = get_session(conn, :user_token)
    user_token && Accounts.delete_session_token(user_token)

    if live_socket_id = get_session(conn, :live_socket_id) do
      MehungryWeb.Endpoint.broadcast(live_socket_id, "disconnect", %{})
    end

    conn
    |> renew_session()
    |> delete_resp_cookie(@remember_me_cookie)
    |> redirect(to: "/")
  end

  @doc """
  Authenticates the user by looking into the session
  and remember me token.
  """
  def fetch_current_user(conn, _opts) do
    {user_token, conn} = ensure_user_token(conn)
    user = user_token && Accounts.get_user_by_session_token(user_token)

    conn = assign(conn, :current_user, user)
    conn
  end

  defp ensure_user_token(conn) do
    if user_token = get_session(conn, :user_token) do
      {user_token, conn}
    else
      conn = fetch_cookies(conn, signed: [@remember_me_cookie])

      if user_token = conn.cookies[@remember_me_cookie] do
        {user_token, put_session(conn, :user_token, user_token)}
      else
        {nil, conn}
      end
    end
  end

  @doc """
  Used for routes that require the user to not be authenticated.
  """
  def redirect_if_user_is_authenticated(conn, _opts) do
    if conn.assigns[:current_user] do
      conn
      |> redirect(to: signed_in_path(conn))
      |> halt()
    else
      conn
    end
  end

  def maybe_require_authenticated_user(conn, _opts) do
    if conn.assigns[:current_user] do
      conn
    else
      conn
    end
  end

  @doc """
  Used for routes that require the user to be authenticated AND email-confirmed.

  Password signups are unconfirmed until they click the emailed link; OAuth
  signups are auto-confirmed. Enforcing confirmation here (not only at the login
  form) blunts scripted/alias signups that never verify an inbox.
  """
  def require_authenticated_user(conn, _opts) do
    case conn.assigns[:current_user] do
      %{confirmed_at: confirmed_at} when not is_nil(confirmed_at) ->
        conn

      %{} ->
        conn
        |> put_flash(:error, "Please confirm your email address to continue.")
        |> redirect(to: Routes.user_session_path(conn, :new))
        |> halt()

      _ ->
        conn
        |> put_flash(:error, "You must log in to access this page.")
        |> maybe_store_return_to()
        |> redirect(to: Routes.user_session_path(conn, :new))
        |> halt()
    end
  end

  @doc """
  Remembers `path` as where to land after signing in — only a local path
  (`/…`, not `//host` or a full URL), so a crafted link can't redirect off-site.
  Used by the login and registration pages' `?return_to=` (e.g. a visitor who
  picked a time on a nutritionist's page and must sign in to request it).
  """
  def remember_return_to(conn, path) when is_binary(path) do
    if local_path?(path), do: put_session(conn, :user_return_to, path), else: conn
  end

  def remember_return_to(conn, _path), do: conn

  defp local_path?(path) do
    String.starts_with?(path, "/") and not String.starts_with?(path, "//") and
      not String.contains?(path, ["\\", "\n", "\r"]) and is_nil(URI.parse(path).host)
  end

  defp maybe_store_return_to(%{method: "GET"} = conn) do
    put_session(conn, :user_return_to, current_path(conn))
  end

  defp maybe_store_return_to(conn), do: conn

  defp signed_in_path(_conn), do: "/"
end
